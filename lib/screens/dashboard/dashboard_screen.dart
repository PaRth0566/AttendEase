import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:go_router/go_router.dart';

import '../../database/attendance_dao.dart';
import '../../database/subject_dao.dart';
import '../../database/timetable_dao.dart';
import '../../models/subject.dart';
import '../../services/attendance_report_sync_service.dart';
import '../../services/auto_refresh_service.dart';
import '../../services/haptics.dart';
import '../../services/sounds.dart';
import '../../services/portal/portal_credentials_store.dart';
import '../../services/portal/portal_scraper.dart'
    show fyjcSemester, periodName;
import '../../theme/app_breakpoints.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../../theme/container_transform.dart';
import '../../theme/glass_button.dart';
import '../../utils/calculation_utils.dart';
import '../root/tab_page_state.dart';
import '../../widgets/app_tour.dart';
import '../../widgets/beak_bubble.dart';
import '../../widgets/glass_tip.dart';
import '../../widgets/callout_box.dart';
import '../../widgets/dashboard_actions.dart';
import '../../widgets/glass_drops.dart';
import '../../widgets/glass_group.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/jelly.dart';
import '../../widgets/pressable.dart';
import '../../widgets/sync_conflict_dialog.dart';
import '../../widgets/timetable_questions.dart';
import '../web/web_account_navigation.dart';
import 'attendance_forecast_screen.dart';
import '../../theme/glass_surface.dart';

/// Whether the dashboard's progress sweeps — the overall ring and every subject
/// bar — have already played in this process.
///
/// They are a "here is where you stand" flourish, which only reads as one on a
/// cold launch. The shell rebuilds each tab's page on selection, so without
/// this every bar re-filled from zero each time the Dashboard tab came back,
/// and again after every data reload. A library-level flag (rather than State
/// fields) survives those State recreations and is shared by the ring and the
/// cards, which are separate widgets; it dies with the process, so the sweep
/// returns on the next launch after the app is killed.
///
/// Flipped by the ring's `onEnd` — it and the bars start on the same frame with
/// the same duration, so one owner covers both.
bool _sweepsPlayed = false;

/// See `DashboardScreenState._emptyKind`.
enum _EmptySemesterKind { past, notStarted }

class DashboardScreen extends StatefulWidget {
  final List<Subject>? overrideSubjects;
  final Map<int, Map<String, int>>? overrideStats;

  const DashboardScreen({super.key, this.overrideSubjects, this.overrideStats});

  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends TabPageState<DashboardScreen>
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  // Kept alive so the PageView composites an existing layer during a tab slide
  // instead of rebuilding this page mid-drag (§1.6).
  @override
  bool get wantKeepAlive => true;

  /// Owns the one open day popover for this screen. Shared by every [_DayCell]
  /// so opening one closes any other, and so a scroll can dismiss whatever is
  /// open. See [_DayPopoverController].
  final _DayPopoverController _dayPopover = _DayPopoverController();

  final SubjectDao _subjectDao = SubjectDao();
  final AttendanceDao _attendanceDao = AttendanceDao();

  List<Subject> _subjects = [];
  Map<int, Map<String, int>> _attendanceStats = {};

  double _currentOverall = 0.0;
  double _requiredTarget = 75.0;
  int _activeSemester = 1;
  String _collegeType = 'degree';
  String _term = 'FYJC';

  int _totalAttendedOverall = 0;
  int _totalLecturesOverall = 0;

  /// This week's day-by-day skip verdicts. Null when there is nothing
  /// meaningful to show: the web preview path, or no inferable schedule yet.
  WeekSkipPlan? _weekSkipPlan;

  /// Subject names, for naming the blocking subject on an unsafe day.
  Map<int, String> _subjectNames = const {};

  /// The calendar date [_weekSkipPlan] was built for. Every verdict in the
  /// strip is relative to "today", so a plan built yesterday is actively
  /// misleading — see [didChangeAppLifecycleState] and
  /// [_scheduleMidnightRefresh].
  DateTime? _planComputedFor;
  Timer? _midnightTimer;

  bool _loading = true;

  /// The "Updated …" line for the overall card, or null if never imported.
  String? _lastUpdatedLabel;

  /// How an empty semester relates to the current one, for its empty state:
  /// a past semester can be fetched from the portal, a later one hasn't
  /// started. Null when neither applies or the current semester is unknown.
  _EmptySemesterKind? _emptyKind;

  /// Whether the portal login is saved, so a past semester can be fetched.
  bool _portalConnected = false;

  bool _fetchingPast = false;

  /// Past semesters (below the current one) with no data yet — what "Fetch
  /// all missing semesters" downloads, on one portal sign-in.
  List<int> _missingPast = const [];

  /// "Fetching Semester 2 (2 of 5)…" while a fetch runs.
  String? _fetchProgress;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadDashboardData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _midnightTimer?.cancel();
    _dayPopover.dispose();
    super.dispose();
  }

  /// The app coming back from the background is the common way the week strip
  /// goes stale: `RootScreen`'s resume handler only reloads pages when a cloud
  /// restore actually changed something, so a phone left in a pocket overnight
  /// would still render yesterday as "today".
  ///
  /// Date-compare only, so a resume on the same day costs nothing.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_planComputedFor != null && today.isAfter(_planComputedFor!)) {
      _loadDashboardData();
    }
  }

  /// Reloads at the next local midnight, for an app left open across the date
  /// boundary. Re-armed by each load.
  ///
  /// A `Timer` measures elapsed time rather than wall-clock, so a manual clock
  /// change or DST shift can fire it early; the `_planComputedFor` guard above
  /// is the backstop, and a reload that finds the same date is harmless.
  void _scheduleMidnightRefresh() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    // Dart normalises day overflow, so month/year rollover needs no special
    // casing.
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    _midnightTimer = Timer(
      // A couple of seconds of slack so we land clearly inside the new day.
      nextMidnight.difference(now) + const Duration(seconds: 2),
      () {
        if (mounted) _loadDashboardData();
      },
    );
  }

  @override
  Future<void> reloadData() => _loadDashboardData();

  Future<void> _loadDashboardData() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    try {
      final prefs = await SharedPreferences.getInstance();
      _activeSemester = prefs.getInt('semester') ?? 1;
      _collegeType = prefs.getString('college_type') ?? 'degree';
      _term =
          prefs.getString('term') ??
          (_activeSemester == 12 || _activeSemester == 2 ? 'SYJC' : 'FYJC');
      _requiredTarget = _collegeType == 'junior'
          ? 75.0
          : (prefs.getDouble('overall_required_attendance') ?? 75.0);

      final updatedAt = await AttendanceReportSyncService.lastUpdatedAt();
      _lastUpdatedLabel = updatedAt == null
          ? null
          : 'Updated ${DateFormat('d MMM, h:mm a').format(updatedAt)}';

      if (widget.overrideSubjects != null && widget.overrideStats != null) {
        _subjects = widget.overrideSubjects!;
        _attendanceStats = widget.overrideStats!;
      } else {
        _subjects = await _subjectDao.getSubjectsBySemester(_activeSemester);
        _attendanceStats = await _attendanceDao.getAttendanceStats(
          _activeSemester,
        );
      }

      _emptyKind = null;
      if (_subjects.isEmpty && widget.overrideSubjects == null && !kIsWeb) {
        _emptyKind = await _classifyEmptySemester();
        _portalConnected =
            _emptyKind == _EmptySemesterKind.past &&
            await const PortalCredentialsStore().has();
      }

      _totalAttendedOverall = 0;
      _totalLecturesOverall = 0;

      for (final subject in _subjects) {
        final stat =
            _attendanceStats[subject.id] ?? {'attended': 0, 'total': 0};
        _totalAttendedOverall += stat['attended']!;
        _totalLecturesOverall += stat['total']!;
      }

      _currentOverall = _totalLecturesOverall == 0
          ? 0
          : (_totalAttendedOverall / _totalLecturesOverall) * 100;

      // Which days of this week can be fully skipped while staying on target.
      // Skipped when using override stats (web preview) — no timetable there.
      if (widget.overrideSubjects == null) {
        try {
          final history = await _attendanceDao.getAttendanceHistoryForSemester(
            _activeSemester,
          );
          _subjectNames = {
            for (final s in _subjects)
              if (s.id != null) s.id!: s.name,
          };
          // The same timetable the forecast counts with, so the two agree.
          final weekly = await TimetableDao().getWeeklyTimetable(
            _activeSemester,
          );
          _weekSkipPlan = computeWeekSkipPlan(
            weeklySchedule: weekly.isEmpty ? null : weekly,
            subjectStats: _attendanceStats,
            subjectRequired: {
              for (final s in _subjects)
                if (s.id != null) s.id!: s.requiredPercent,
            },
            subjectHistory: history,
            overallRequired: _requiredTarget,
            today: today,
            isJunior: _collegeType == 'junior',
          );
        } catch (e) {
          debugPrint('Week skip-plan calc error: $e');
          _weekSkipPlan = null;
        }
      } else {
        _weekSkipPlan = null;
      }

      _subjects.sort((a, b) {
        final statA = _attendanceStats[a.id] ?? {'attended': 0, 'total': 0};
        final statB = _attendanceStats[b.id] ?? {'attended': 0, 'total': 0};
        final double percentA = statA['total'] == 0
            ? 0.0
            : (statA['attended']! / statA['total']!) * 100;
        final double percentB = statB['total'] == 0
            ? 0.0
            : (statB['attended']! / statB['total']!) * 100;
        int comparison = percentA.compareTo(percentB);
        if (comparison == 0) return a.name.compareTo(b.name);
        return comparison;
      });
    } catch (e) {
      debugPrint('Dashboard load error: $e');
    } finally {
      // Every strip verdict is relative to this date; record it and re-arm the
      // rollover watch. Both happen even on the error path, so a failed load
      // doesn't leave the app without a refresh trigger. Not once the page has
      // closed, though: nothing would be left to cancel the timer.
      _planComputedFor = today;
      if (mounted) {
        _scheduleMidnightRefresh();
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _syncAndReload() async {
    Haptics.impact();
    await syncAndResolve(context);
    if (!mounted) return;
    await _loadDashboardData();
  }

  /// Past or future, relative to the current semester. The portal's word for
  /// "current" is preferred; without it, the highest semester holding data
  /// stands in — good enough to call a lower one past, but not to call a
  /// higher one unstarted (that student may simply not have imported it).
  Future<_EmptySemesterKind?> _classifyEmptySemester() async {
    _missingPast = const [];
    final fromPortal = await const AutoRefreshService().currentSemester();
    if (_collegeType == 'junior') {
      // Only two terms, so only the portal's word tells which one is current;
      // without it (or with a degree login's) there is nothing to say.
      if (fromPortal == null || fromPortal < fyjcSemester) return null;
      if (_activeSemester < fromPortal) {
        _missingPast = [_activeSemester];
        return _EmptySemesterKind.past;
      }
      return _activeSemester > fromPortal
          ? _EmptySemesterKind.notStarted
          : null;
    }
    final withData = {
      for (final s in await _subjectDao.getAllSubjects())
        if (s.semester <= 10) s.semester,
    };
    final int? current =
        fromPortal ??
        (withData.isEmpty ? null : withData.reduce((a, b) => a > b ? a : b));
    if (current == null) return null;
    if (_activeSemester < current) {
      _missingPast = [
        for (var s = 1; s < current; s++)
          if (!withData.contains(s)) s,
      ];
      return _EmptySemesterKind.past;
    }
    if (_activeSemester > current && fromPortal != null) {
      return _EmptySemesterKind.notStarted;
    }
    return null;
  }

  /// Downloads [semesters] on one portal sign-in. The import refreshes every
  /// tab through AppRefreshBus, this one included, so no reload here.
  Future<void> _fetchPastSemesters(List<int> semesters) async {
    if (_fetchingPast) return;
    setState(() {
      _fetchingPast = true;
      _fetchProgress = 'Signing in to SAP…';
    });
    final result = await const AutoRefreshService().fetchPastSemesters(
      semesters,
      onProgress: (i, semester) {
        if (!mounted) return;
        setState(() {
          _fetchProgress = semesters.length == 1
              ? 'Fetching ${periodName(semester)}…'
              : 'Fetching ${periodName(semester)} (${i + 1} of ${semesters.length})…';
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _fetchingPast = false;
      _fetchProgress = null;
    });
    if (result.isSuccess) Haptics.success();
    if (result.isError) Haptics.error();
    if (!result.isSuccess && !result.isError) Sounds.notify();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(result.message),
          duration: Duration(seconds: result.isSuccess ? 3 : 6),
        ),
      );
  }

  Widget _emptySemesterState() {
    final semesterLabel = _collegeType == 'junior' ? 'term' : 'semester';
    final String message;
    Widget? action;
    switch (_emptyKind) {
      case _EmptySemesterKind.past when _portalConnected:
        message =
            'Fetch ${periodName(_activeSemester)} from the SVKM portal, or upload '
            'its PDF report.';
        final others = _missingPast.length > 1;
        action = _fetchingPast
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                  const SizedBox(height: AppDimens.space8),
                  Text(
                    _fetchProgress ?? 'Fetching…',
                    textAlign: TextAlign.center,
                  ),
                ],
              )
            : GlassGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _fetchPastSemesters([_activeSemester]),
                      icon: const Icon(Icons.cloud_download_outlined),
                      label: Text(
                        'Fetch ${periodName(_activeSemester)} from SAP',
                      ),
                    ),
                    if (others) ...[
                      const SizedBox(height: AppDimens.space10),
                      OutlinedButton.icon(
                        onPressed: () => _fetchPastSemesters(_missingPast),
                        icon: const Icon(Icons.library_add_outlined),
                        label: Text(
                          'Fetch all ${_missingPast.length} missing semesters',
                        ),
                      ),
                    ],
                  ],
                ),
              );
      case _EmptySemesterKind.past:
        message =
            'Upload this $semesterLabel\'s PDF report, or connect your SVKM account '
            'in Profile → Auto-Refresh from SAP to fetch it.';
      case _EmptySemesterKind.notStarted:
        message = '${periodName(_activeSemester)} hasn\'t started yet.';
      case null:
        message = 'Upload a PDF report or add subjects to get started.';
    }
    return EmptyState(
      icon: Icons.inbox_outlined,
      title: 'No records for this $semesterLabel',
      message: message,
      action: action,
      compact: true,
    );
  }

  Map<String, dynamic> _getPredictiveInsight(
    int attended,
    int total,
    double requiredPercent,
  ) {
    if (total == 0) {
      return {'text': 'No classes recorded yet.', 'isSafe': true, 'skips': 0};
    }
    if (meetsTarget(calculatePercentage(attended, total), requiredPercent)) {
      final skips = lecturesToSpare(attended, total, requiredPercent);
      if (skips <= 0) {
        return {
          'text': 'On track, but you cannot skip the next lecture.',
          'isSafe': true,
          'skips': 0,
        };
      }
      return {
        'text':
            'You can safely skip the next $skips lecture${skips > 1 ? 's' : ''}.',
        'isSafe': true,
        'skips': skips,
      };
    } else {
      // Once a lecture has been missed, attending more lectures only approaches
      // 100%; it can never make the ratio exactly 100% again. Apart from being
      // clearer to the user, this avoids dividing by zero below.
      if (requiredPercent >= 100) {
        return {
          'text': 'A 100% target cannot be recovered after a missed lecture.',
          'isSafe': false,
        };
      }
      final attends = lecturesToAttend(attended, total, requiredPercent);
      return {
        'text':
            'Attend the next $attends lecture${attends > 1 ? 's' : ''} to reach ${targetLabel(requiredPercent)}%.',
        'isSafe': false,
        'attends': attends,
      };
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // required by AutomaticKeepAliveClientMixin
    final theme = Theme.of(context);
    final c = context.appColors;

    if (_loading) {
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          title: const Text('Dashboard'),
          actions: const [if (kIsWeb) WebsiteButton()],
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final bool isJunior = _collegeType == 'junior';
    final double overallTarget = isJunior ? 75.0 : _requiredTarget;
    final bool isSafe = isJunior
        ? _currentOverall >= 75.0 - 1e-9
        : meetsTarget(_currentOverall, _requiredTarget);
    final Color statusColor = isSafe ? c.success : c.danger;
    final showForecast =
        !kIsWeb && _subjects.isNotEmpty && widget.overrideSubjects == null;
    final overallInsight = _getPredictiveInsight(
      _totalAttendedOverall,
      _totalLecturesOverall,
      overallTarget,
    );

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        flexibleSpace: const GlassTopBar(),
        title: Text('Dashboard', style: theme.textTheme.headlineSmall),
        // Left to right: fetch straight from SAP (on-device), open the SAP
        // portal in a browser, or upload a PDF. All refresh every tab through
        // [AppRefreshBus], so `_loadDashboardData` here is not what updates the
        // screen — this page is reloaded along with the others.
        actions: [
          GlassDrops(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!kIsWeb)
                  AppTour.step(
                    context,
                    key: AppTour.dashFetch,
                    targetRadius: 20,
                    targetInsets: AutoFetchAction.padding,
                    title: 'Fetch from SAP',
                    description:
                        'Pull your latest attendance straight from the SVKM portal — '
                        'no manual download needed.',
                    child: const AutoFetchAction(),
                  ),
                AppTour.step(
                  context,
                  key: AppTour.dashPortal,
                  targetRadius: 20,
                  targetInsets: SapPortalAction.padding,
                  title: 'Open the SAP portal',
                  description:
                      'Opens the attendance portal in your browser, if you’d '
                      'rather download the report yourself.',
                  child: const SapPortalAction(),
                ),
                const SyncReportAction(),
              ],
            ),
          ),
          if (kIsWeb) WebsiteButton(compact: AppBreakpoints.isMobile(context)),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: RefreshIndicator(
            edgeOffset: GlassTopBar.inset(context),
            onRefresh: _syncAndReload,
            // Any scroll drops the open day popover: it is anchored to a fixed
            // screen position via an Overlay, so once the strip moves the
            // bubble would otherwise float detached from its tile.
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollUpdateNotification) {
                  _dayPopover.close();
                }
                return false;
              },
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  MediaQuery.of(context).size.width > 600
                      ? AppDimens.space32
                      : AppDimens.space16,
                  GlassTopBar.inset(context) + AppDimens.headerContentGap,
                  MediaQuery.of(context).size.width > 600
                      ? AppDimens.space32
                      : AppDimens.space16,
                  // The Scaffold reports the floating glass nav bar's height as
                  // bottom padding (it uses extendBody), so the last card can be
                  // scrolled clear of it instead of sitting under the glass.
                  AppDimens.space16 + MediaQuery.paddingOf(context).bottom,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!kIsWeb && widget.overrideSubjects == null)
                      const TimetableQuestionsCard(
                        padding: EdgeInsets.only(bottom: AppDimens.space12),
                      ),
                    // ── Overall attendance card ──────────────────────────
                    // First step of the app-wide tour (see AppTour).
                    AppTour.step(
                      context,
                      key: AppTour.dashOverall,
                      targetRadius:
                          AppDimens.radiusLg, // the Card theme's corners
                      title: 'Your attendance at a glance',
                      description:
                          'Your overall percentage and how far you are from the '
                          'target. The “Updated” line shows when it last refreshed.',
                      child: Card(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            AppDimens.space16,
                            AppDimens.space16,
                            AppDimens.space16,
                            showForecast ? AppDimens.space4 : AppDimens.space16,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text.rich(
                                          TextSpan(
                                            children: [
                                              TextSpan(
                                                text: 'Overall Attendance ',
                                                style:
                                                    theme.textTheme.bodyMedium,
                                              ),
                                              TextSpan(
                                                text: _collegeType == 'junior'
                                                    ? '($_term)'
                                                    : '(Sem $_activeSemester)',
                                                style: theme
                                                    .textTheme
                                                    .bodyMedium
                                                    ?.copyWith(
                                                      color:
                                                          AppTheme.primaryBlue,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ],
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(
                                          height: AppDimens.space4,
                                        ),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            '${_currentOverall.toStringAsFixed(1)}%',
                                            style: theme.textTheme.displaySmall
                                                ?.copyWith(
                                                  color: theme
                                                      .textTheme
                                                      .bodyLarge
                                                      ?.color,
                                                  // The one number the card exists
                                                  // to show, sized to dominate it
                                                  // as in the reference.
                                                  fontSize: 30,
                                                  height: 1.1,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(
                                          height: AppDimens.space2,
                                        ),
                                        Text(
                                          'Target: ${overallTarget.toStringAsFixed(1)}%',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: statusColor,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (_lastUpdatedLabel != null) ...[
                                          const SizedBox(
                                            height: AppDimens.space4,
                                          ),
                                          Text(
                                            _lastUpdatedLabel!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  fontSize: 11,
                                                  color: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.color
                                                      ?.withValues(alpha: 0.6),
                                                ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: AppDimens.space16),
                                  Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      SizedBox(
                                        height: 68,
                                        width: 68,
                                        child: TweenAnimationBuilder<double>(
                                          // Sweep from 0 only on the first app-open;
                                          // afterwards jump straight to the value so
                                          // it doesn't re-animate on every tab return.
                                          tween: Tween(
                                            begin: _sweepsPlayed
                                                ? _currentOverall / 100
                                                : 0,
                                            end: _currentOverall / 100,
                                          ),
                                          duration: _sweepsPlayed
                                              ? Duration.zero
                                              : AppMotion.duration(
                                                  context,
                                                  AppMotion.slow,
                                                ),
                                          curve: AppMotion.enter,
                                          onEnd: () => _sweepsPlayed = true,
                                          builder: (context, value, _) =>
                                              CircularProgressIndicator(
                                                value: value,
                                                backgroundColor:
                                                    theme.dividerColor,
                                                color: statusColor,
                                                strokeWidth: 9,
                                              ),
                                        ),
                                      ),
                                      Icon(
                                        isSafe
                                            ? Icons.check_rounded
                                            : Icons.close_rounded,
                                        color: statusColor,
                                        size: 26,
                                        weight: 900,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              if (_totalLecturesOverall > 0) ...[
                                const SizedBox(height: AppDimens.space12),
                                _InsightFooter(
                                  isSafe: overallInsight['isSafe'] as bool,
                                  text: overallInsight['text'] as String,
                                  // The lecture count is the number you act on, so
                                  // it carries the status colour while the sentence
                                  // around it stays body text.
                                  highlight: (overallInsight['isSafe'] as bool)
                                      ? overallInsight['skips'] as int?
                                      : overallInsight['attends'] as int?,
                                ),
                              ],
                              if (_weekSkipPlan != null) ...[
                                const SizedBox(height: AppDimens.space16),
                                Divider(height: 1, color: theme.dividerColor),
                                const SizedBox(height: AppDimens.space12),
                                _SkippableDaysSection(
                                  plan: _weekSkipPlan!,
                                  subjectNames: _subjectNames,
                                  popover: _dayPopover,
                                ),
                              ],
                              if (showForecast) ...[
                                const SizedBox(height: AppDimens.space12),
                                Divider(height: 1, color: theme.dividerColor),
                                ContainerTransformAnchor(
                                  borderRadius: AppDimens.radiusSm,
                                  // The card's own colour, so the button looks
                                  // the same while it flies.
                                  child: Material(
                                    color: theme.cardTheme.color,
                                    child: TextButton(
                                      onPressed: () => context.push(
                                        AttendanceForecastScreen.location,
                                      ),
                                      style: TextButton.styleFrom(
                                        foregroundColor:
                                            theme.colorScheme.onSurface,
                                        minimumSize: const Size(0, 48),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: AppDimens.space8,
                                        ),
                                        shape: const RoundedRectangleBorder(
                                          borderRadius: AppDimens.brSm,
                                        ),
                                      ),
                                      child: Row(
                                        spacing: AppDimens.space12,
                                        children: [
                                          Icon(
                                            Icons.show_chart_rounded,
                                            color: theme.colorScheme.primary,
                                          ),
                                          Expanded(
                                            child: Text(
                                              attendanceForecastLabel,
                                              style: theme.textTheme.titleSmall,
                                            ),
                                          ),
                                          const Icon(
                                            Icons.chevron_right_rounded,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: AppDimens.space24),
                    Text('Your Subjects', style: theme.textTheme.titleLarge),
                    const SizedBox(height: AppDimens.space12),

                    // ── Subject list ─────────────────────────────────────
                    if (_subjects.isEmpty)
                      SizedBox(
                        width: double.infinity,
                        child: _emptySemesterState(),
                      )
                    else
                      for (int i = 0; i < _subjects.length; i++) ...[
                        if (i > 0) const SizedBox(height: AppDimens.space12),
                        _buildSubjectCard(
                          _subjects[i],
                          juniorOverallSafe: isSafe,
                        ),
                      ],

                    const SizedBox(height: AppDimens.space16),
                    CalloutBox(
                      kind: CalloutKind.info,
                      icon: Icons.info_outline_rounded,
                      title: 'Attendance Disclaimer',
                      message:
                          'This app tracks attendance based on your SAP PDF report. '
                          'Always verify with your official college records. '
                          'AttendEase is not responsible for any discrepancies.',
                    ),
                    const SizedBox(height: AppDimens.space24),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSubjectCard(Subject subject, {bool juniorOverallSafe = false}) {
    final stat = _attendanceStats[subject.id] ?? {'attended': 0, 'total': 0};
    final double percent = stat['total'] == 0
        ? 0.0
        : ((stat['attended']! / stat['total']!) * 100);
    return _SubjectCard(
      subject: subject,
      percent: percent,
      attended: stat['attended']!,
      total: stat['total']!,
      insight: _getPredictiveInsight(
        stat['attended']!,
        stat['total']!,
        subject.requiredPercent,
      ),
      isJunior: _collegeType == 'junior',
      juniorOverallSafe: juniorOverallSafe,
    );
  }
}

// ── Private widgets ──────────────────────────────────────────────────────────

/// The headline verdict under the percentage: "You can safely skip the next
/// **15** lectures."
///
/// An outlined box on the card's own background rather than a filled banner.
/// The status colour arrives through the border, a barely-there fill, and the
/// one number that matters — a fully tinted block at this size competes with
/// the ring for the eye.
class _InsightFooter extends StatelessWidget {
  const _InsightFooter({
    required this.isSafe,
    required this.text,
    this.highlight,
  });
  final bool isSafe;
  final String text;

  /// The lecture count inside [text] to pick out in the status colour. Null (or
  /// a value not present in the string) renders the sentence uniformly, so a
  /// wording change can never produce a mangled highlight.
  final int? highlight;

  /// Splits [text] around the first standalone occurrence of [highlight] so the
  /// number can carry its own style.
  ///
  /// Word-boundary matched: without it, "skip the next 1 lecture" would light
  /// up the `1` inside a nearby "15", and "reach 75%" would match a target of 7.
  List<InlineSpan> _spans(Color accent, Color base) {
    final n = highlight;
    if (n == null || n <= 0) return [TextSpan(text: text)];
    final match = RegExp(
      r'(?<!\d)' + n.toString() + r'(?!\d)',
    ).firstMatch(text);
    if (match == null) return [TextSpan(text: text)];
    return [
      TextSpan(text: text.substring(0, match.start)),
      TextSpan(
        text: match.group(0),
        // A bare TextStyle is correct here, unlike the widget-level `style:`
        // call sites §2.4 of  replaced. A child TextSpan
        // *merges* into its parent span (inherit defaults to true), so this is
        // a colour+weight delta on the root span's style and the font family
        // comes through from it. Nothing to derive from the theme.
        style: TextStyle(color: accent, fontWeight: FontWeight.w800),
      ),
      TextSpan(text: text.substring(match.end)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final color = isSafe ? c.success : c.danger;
    final baseColor = theme.textTheme.bodyLarge?.color ?? color;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space12,
        vertical: AppDimens.space10,
      ),
      decoration: Glass.tinted(
        color.withValues(alpha: 0.6),
        fill: color.withValues(alpha: 0.08),
        radius: AppDimens.radiusMd,
      ),
      child: Text.rich(
        TextSpan(children: _spans(color, baseColor)),
        style: TextStyle(
          color: baseColor.withValues(alpha: 0.7),
          fontSize: 14,
          fontWeight: FontWeight.w600,
          height: 1.25,
        ),
      ),
    );
  }
}

/// A Mon→Sun strip marking each day of the current week as skippable or not,
/// shown under the overall attendance card.
///
/// A fixed 7-column `Row` of `Expanded` children rather than a `Wrap` or grid:
/// a week is exactly seven items and must stay on one line, or the Mon→Sun
/// mental map — the whole point of the strip — breaks. Nothing has a fixed
/// width, so the columns self-scale down to very narrow screens with no
/// breakpoint logic.
class _SkippableDaysSection extends StatelessWidget {
  const _SkippableDaysSection({
    required this.plan,
    required this.subjectNames,
    required this.popover,
  });

  final WeekSkipPlan plan;

  /// Maps subjectId -> course name, for popovers that name a specific subject.
  final Map<int, String> subjectNames;

  /// The shared controller that ensures only one day popover is open at a time.
  final _DayPopoverController popover;

  /// Weekday names, Mon → Sun. Hardcoded rather than formatted from each date
  /// so the strip's column order is fixed by construction: the plan's `days` is
  /// contractually Mon→Sun, and a locale whose `EEE` starts the week elsewhere
  /// must not silently relabel these columns.
  static const _labels = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

  /// The verdict explanation shown in the day's popover. Pure string builder —
  /// the presentation (an anchored [GlassPopover]) lives in [_DayCell].
  String _message(WeekSkipDay day) {
    final when = DateFormat('EEE').format(day.date);
    switch (day.verdict) {
      case SkipVerdict.unsafe:
        final subject = day.blockingSubjectId == null
            ? null
            : subjectNames[day.blockingSubjectId];
        return subject == null
            ? 'Skipping $when drops your overall attendance below target.'
            : 'Skipping $when drops $subject below target.';
      case SkipVerdict.skippable:
        final n = day.lectureCount;
        return '$when is free — $n lecture${n == 1 ? '' : 's'} off, '
            'if you attend the rest of the week.';
      case SkipVerdict.noClasses:
        return 'No classes on $when.';
      case SkipVerdict.settled:
        return "$when's attendance is already marked — nothing left to skip.";
      case SkipVerdict.past:
        return '$when has already passed.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // Blue like the semester badge: this is a section heading, and the
            // verdicts it introduces are what carry green and red.
            const Icon(
              Icons.event_available_rounded,
              size: 20,
              color: AppTheme.primaryBlue,
            ),
            const SizedBox(width: AppDimens.space8),
            Expanded(
              child: Text(
                plan.isNextWeek
                    ? 'Days you can skip · next week'
                    : 'Days you can skip · this week',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppDimens.space12),
        GlassGroup(
          child: Row(
            spacing: AppDimens.space8,
            children: [
              for (var i = 0; i < plan.days.length; i++)
                Expanded(
                  child: _DayCell(
                    day: plan.days[i],
                    label: _labels[i],
                    isToday: plan.days[i].date == today,
                    blockingSubject:
                        subjectNames[plan.days[i].blockingSubjectId],
                    message: _message(plan.days[i]),
                    popover: popover,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppDimens.space4),
        // Verdict icons in their own Row — separated from the tiles Row so
        // the AspectRatio squares never cause a cross-axis overflow on
        // narrow screens.
        Row(
          spacing: AppDimens.space8,
          children: [
            for (var i = 0; i < plan.days.length; i++)
              Expanded(
                child: Icon(
                  switch (plan.days[i].verdict) {
                    SkipVerdict.skippable => Icons.check_circle_outline_rounded,
                    SkipVerdict.unsafe ||
                    SkipVerdict.past => Icons.cancel_outlined,
                    // Marked-and-done reads as a completed day, not as an
                    // out-of-session dash.
                    SkipVerdict.settled => Icons.task_alt_rounded,
                    SkipVerdict.noClasses =>
                      Icons.remove_circle_outline_rounded,
                  },
                  size: 14,
                  color: plan.days[i].verdict == SkipVerdict.skippable
                      ? c.success
                      : (theme.textTheme.bodyLarge?.color ?? c.success)
                            .withValues(alpha: _iconAlpha(plan.days[i])),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppDimens.space12),
        // The glyphs are the only thing distinguishing the three verdicts for a
        // colourblind reader, so they need naming somewhere. One line with `|`
        // dividers, exactly as in the reference; FittedBox scales the whole row
        // down on narrow screens rather than wrapping or truncating the key.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _LegendItem(
                glyph: Icons.check_circle_outline_rounded,
                label: 'You can skip',
                color: c.success,
              ),
              _legendDivider(theme),
              _LegendItem(
                glyph: Icons.cancel_outlined,
                label: 'Attend to stay on track',
                color: theme.textTheme.bodySmall?.color ?? c.danger,
              ),
              _legendDivider(theme),
              _LegendItem(
                glyph: Icons.task_alt_rounded,
                label: 'Already marked',
                color: theme.textTheme.bodySmall?.color ?? c.danger,
              ),
              _legendDivider(theme),
              _LegendItem(
                glyph: Icons.remove_circle_outline_rounded,
                label: 'Not in session',
                color: theme.textTheme.bodySmall?.color ?? c.danger,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _legendDivider(ThemeData theme) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppDimens.space10),
    child: Text(
      '|',
      // bodyMedium is already 14, so this is the same glyph at the same
      // size — derived from the theme rather than hand-built. See
      //
      style: theme.textTheme.bodyMedium?.copyWith(color: theme.dividerColor),
    ),
  );

  /// Alpha for a verdict icon in the separated icons row. Mirrors the logic
  /// that was previously inline in [_DayCell.build].
  double _iconAlpha(WeekSkipDay day) {
    final double contentAlpha = switch (day.verdict) {
      SkipVerdict.past => 0.35,
      SkipVerdict.noClasses => 0.5,
      // Settled sits between the two: a real day that happened, but with no
      // decision left, so it reads more present than an empty one.
      SkipVerdict.settled => 0.75,
      SkipVerdict.skippable || SkipVerdict.unsafe => 1.0,
    };
    return contentAlpha * 0.7;
  }
}

/// One "glyph — meaning" pair in the week strip's key.
class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.glyph,
    required this.label,
    required this.color,
  });

  final IconData glyph;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(glyph, size: 15, color: color),
        const SizedBox(width: AppDimens.space6),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// Ensures at most one day popover is open across the whole week strip, and
/// gives the dashboard a single handle to dismiss it (used on scroll).
///
/// Each [_DayCell] owns its own [OverlayEntry]; this only tracks *which* cell
/// is open and how to close it. Opening a new one closes the previous through
/// its stored callback — this is what fixes the "tap twice to switch days" bug,
/// since the switch no longer depends on a dismiss-barrier tap being consumed
/// first.
class _DayPopoverController {
  /// Shared [TapRegion] group tying the day tiles and the open bubble together.
  /// A tap inside any of them is "inside the group" and does not dismiss; a tap
  /// anywhere else fires the bubble's `onTapOutside`. Using a group (rather than
  /// a full-screen tap barrier) is what lets a single tap on another day both
  /// dismiss the current bubble and reach that day's own tap handler — a barrier
  /// would win the gesture arena and swallow the first tap, forcing a second.
  final Object groupId = Object();

  /// The cell whose popover is currently open, used as an identity token so a
  /// stale [detach] from an already-replaced cell is ignored.
  Object? _openOwner;

  /// Closes the popover owned by [_openOwner].
  VoidCallback? _closeCurrent;

  /// Registers [owner] as the open popover, closing any previous one first.
  void open(Object owner, VoidCallback close) {
    if (!identical(_openOwner, owner)) _closeCurrent?.call();
    _openOwner = owner;
    _closeCurrent = close;
  }

  /// Clears the record if [owner] is the one currently open. Called by a cell
  /// as it tears its own overlay down, so the controller never points at a
  /// closed popover.
  void detach(Object owner) {
    if (identical(_openOwner, owner)) {
      _openOwner = null;
      _closeCurrent = null;
    }
  }

  /// Dismisses whatever is open. No-op when nothing is.
  void close() {
    _closeCurrent?.call();
  }

  void dispose() {
    _closeCurrent = null;
    _openOwner = null;
  }
}

/// One day of the week strip: a tile holding the weekday name over the date
/// number, with the verdict glyph below it.
///
/// Colours come from `theme.textTheme` and the status tokens, since the strip
/// now sits directly on the card background rather than on a green container.
class _DayCell extends StatefulWidget {
  const _DayCell({
    required this.day,
    required this.label,
    required this.isToday,
    required this.blockingSubject,
    required this.message,
    required this.popover,
  });

  final WeekSkipDay day;

  /// Three-letter weekday name — `MON`. Unambiguous on its own, unlike the
  /// single initials this replaced (T/T and S/S relied on column position).
  final String label;

  final bool isToday;
  final String? blockingSubject;

  /// The verdict explanation shown in the popover anchored to this day.
  final String message;

  /// Shared across all day cells so at most one popover is open, and so a
  /// scroll on the dashboard can dismiss it.
  final _DayPopoverController popover;

  @override
  State<_DayCell> createState() => _DayCellState();
}

class _DayCellState extends State<_DayCell> {
  /// Measures the square date tile so the popover anchors directly under it.
  final GlobalKey _tileKey = GlobalKey();

  /// The live popover, or null when closed. An [OverlayEntry] whose glass
  /// swells out of the date it hangs below.
  OverlayEntry? _popover;

  @override
  void didUpdateWidget(covariant _DayCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A week refresh can change this cell's verdict/message while its popover
    // is open; drop the stale bubble rather than leave wrong text floating.
    if (oldWidget.message != widget.message) _removePopover();
  }

  @override
  void dispose() {
    _removePopover();
    super.dispose();
  }

  /// Tears down this cell's overlay and clears itself from the shared
  /// controller if it is the one currently registered there. Safe to call when
  /// nothing is open. Passed to the controller as its close callback, so a
  /// scroll or another cell opening routes back through here.
  void _removePopover() {
    _popover?.remove();
    _popover = null;
    widget.popover.detach(this);
  }

  void _togglePopover() {
    Haptics.selection();
    if (_popover != null) {
      _removePopover();
      return;
    }
    final tileBox = _tileKey.currentContext?.findRenderObject() as RenderBox?;
    if (tileBox == null || !tileBox.hasSize) return;
    final overlay = Overlay.of(context);

    // Close whatever other cell is open first, and claim the slot. Doing this
    // through the shared controller — rather than relying on the dismiss
    // barrier's tap — is what lets a single tap on a new day both close the old
    // popover and open the new one, instead of needing two taps.
    widget.popover.open(this, _removePopover);

    final tilePos = tileBox.localToGlobal(Offset.zero);
    final tileSize = tileBox.size;
    final screen = MediaQuery.sizeOf(context);

    const edgePad = 8.0;
    // Wider for larger text. A tall capsule's round ends would cut into it.
    final bubbleWidth = math.max(
      0.0,
      math.min(264 * GlassTip.scaleOf(context), screen.width - edgePad * 2),
    );
    const gap = 6.0;

    final targetCenterX = tilePos.dx + tileSize.width / 2;
    final top = tilePos.dy + tileSize.height + gap;
    // Center the bubble under the tile, then clamp it on-screen. maxLeft can
    // fall below edgePad on a very narrow screen, so guard lo <= hi.
    final maxLeft = screen.width - edgePad - bubbleWidth;
    final left = maxLeft <= edgePad
        ? edgePad
        : (targetCenterX - bubbleWidth / 2).clamp(edgePad, maxLeft);
    // Keep it aimed at the tile after clamping.
    final beakCenterX = (targetCenterX - left).clamp(0.0, bubbleWidth);

    _popover = OverlayEntry(
      builder: (context) => Positioned(
        left: left,
        top: top,
        // Grouped with every day tile: a tap on empty space (outside the group)
        // dismisses; a tap on another tile stays inside the group, so that
        // tile's own handler runs on the first tap instead of being eaten by a
        // dismiss barrier.
        child: TapRegion(
          groupId: widget.popover.groupId,
          onTapOutside: (_) => _removePopover(),
          child: BeakBubble(
            width: bubbleWidth,
            beakCenterX: beakCenterX,
            message: widget.message,
          ),
        ),
      ),
    );
    overlay.insert(_popover!);
  }

  String _semanticLabel() {
    final day = widget.day;
    final date = DateFormat('EEEE d MMMM').format(day.date);
    switch (day.verdict) {
      case SkipVerdict.skippable:
        final n = day.lectureCount;
        return '$date, can be skipped, '
            '$n lecture${n == 1 ? '' : 's'}';
      case SkipVerdict.unsafe:
        return widget.blockingSubject == null
            ? '$date, not safe to skip, overall attendance would drop below target'
            : '$date, not safe to skip, ${widget.blockingSubject} would drop below target';
      case SkipVerdict.noClasses:
        return '$date, no classes';
      case SkipVerdict.settled:
        return '$date, attendance already marked, nothing left to skip';
      case SkipVerdict.past:
        return '$date, already passed';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final on = theme.textTheme.bodyLarge?.color ?? theme.colorScheme.onSurface;
    final day = widget.day;
    final label = widget.label;
    final isToday = widget.isToday;

    final bool isSkippable = day.verdict == SkipVerdict.skippable;
    final bool isPast = day.verdict == SkipVerdict.past;

    // `past` fades via the text/border alpha rather than an Opacity wrapper, so
    // the tile border keeps its own alpha budget independent of the text.
    final double contentAlpha = switch (day.verdict) {
      SkipVerdict.past => 0.35,
      SkipVerdict.noClasses => 0.5,
      SkipVerdict.settled => 0.75,
      SkipVerdict.skippable || SkipVerdict.unsafe => 1.0,
    };

    // Green glass for a day that can be skipped, red for one that cannot: pale
    // in the light theme and deep in the dark one. The rest stay plain.
    final Color? fill = switch (day.verdict) {
      SkipVerdict.skippable => context.appColors.successContainer,
      SkipVerdict.unsafe => context.appColors.dangerContainer,
      _ => null,
    };
    final GlassLook look = GlassButtons.look(
      theme.brightness,
      enabled: !isPast && day.verdict != SkipVerdict.noClasses,
    );
    final Color dateColor = isSkippable
        ? GlassButtons.good(theme.brightness)
        : on.withValues(alpha: contentAlpha);

    return Semantics(
      label: _semanticLabel(),
      button: true,
      // In the same group as the open bubble, so tapping this tile counts as
      // "inside" and never triggers the bubble's dismiss — the tap flows to the
      // GestureDetector below, which opens/switches on the first press.
      child: TapRegion(
        groupId: widget.popover.groupId,
        child: GestureDetector(
          onTap: _togglePopover,
          behavior: HitTestBehavior.opaque,
          // Excludes only the visual children — the initial and the date numeral,
          // which read as "W / 29" and say nothing. It must sit *inside* the
          // GestureDetector so the button stays activatable.
          child: ExcludeSemantics(
            // The tile: weekday name over date number, bordered box.
            // AspectRatio(1) makes it square from the Expanded width.
            // The weekday/date stack sits inside a FittedBox (below), which
            // measures it unbounded and scales it down to fit the square — so
            // the inner Column uses mainAxisSize.min and can never overflow the
            // tile even at max text scale on a narrow device.
            // _tileKey measures this tile so the popover anchors under it.
            child: AspectRatio(
              key: _tileKey,
              aspectRatio: 1,
              child: Jelly(
                glass: GlassPane(
                  radius: 10,
                  look: fill == null
                      ? look
                      : GlassLook(
                          fill: fill,
                          edge: look.edge,
                          edgeWidth: look.edgeWidth,
                          shadow: look.shadow,
                        ),
                ),
                child: Center(
                  // FittedBox scales the weekday-over-date stack down to fit the
                  // square on devices whose text scale (or a narrow width) would
                  // otherwise push the Column past the tile's height and trip a
                  // vertical overflow. Where it already fits, scaleDown is a no-op,
                  // so devices that render fine are untouched. Padding keeps a hair
                  // of breathing room from the border at any scale.
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 2,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                              color: isSkippable
                                  ? GlassButtons.good(theme.brightness)
                                  : on.withValues(alpha: isPast ? 0.35 : 0.55),
                            ),
                          ),
                          const SizedBox(height: AppDimens.space2),
                          Text(
                            '${day.date.day}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: isToday
                                  ? FontWeight.w900
                                  : FontWeight.w700,
                              color: dateColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({
    required this.subject,
    required this.percent,
    required this.attended,
    required this.total,
    required this.insight,
    this.isJunior = false,
    this.juniorOverallSafe = false,
  });

  final Subject subject;
  final double percent;
  final int attended;
  final int total;
  final Map<String, dynamic> insight;
  final bool isJunior;
  final bool juniorOverallSafe;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final bool isSafe = meetsTarget(percent, subject.requiredPercent);
    final double fraction = total == 0 ? 0.0 : percent / 100;
    // Nothing taught yet is not attendance of 0%, and no risk either.
    final bool held = total > 0;
    final Color? quiet = theme.textTheme.bodySmall?.color;

    // The progress bar deliberately runs a shade brighter than the
    // percentage/label text, so these stay as their own local values rather
    // than the single shared status token. For Junior College, subject
    // percentage is purely informational (no subject compliance threshold);
    // the bar color reflects the OVERALL Junior term attendance status.
    final Color barColor = isJunior
        ? (juniorOverallSafe
              ? const Color(0xFF49AD4F)
              : const Color(0xFFF14134))
        : (isSafe ? const Color(0xFF49AD4F) : const Color(0xFFF14134));
    final Color labelColor = isJunior
        ? (juniorOverallSafe
              ? const Color(0xFF358D3E)
              : const Color(0xFFF34032))
        : (isSafe ? const Color(0xFF358D3E) : const Color(0xFFF34032));
    // Message line pulls from the shared status-container tokens, which already
    // carry the per-mode green/red tints (light tint + dark text in light mode,
    // deep band + soft text in dark mode).
    final Color bg = isSafe ? c.successContainer : c.dangerContainer;
    final Color onBg = isSafe ? c.onSuccessContainer : c.onDangerContainer;

    return ContainerTransformAnchor(
      borderRadius: AppDimens.radiusMd,
      child: Pressable(
        borderRadius: AppDimens.brMd,
        onTap: () =>
            context.go('/app/dashboard/subject-detail', extra: subject),
        child: Card(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppDimens.space16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      // Top-aligned so a name that wraps to two lines keeps the
                      // percentage on its first line rather than floating it to
                      // the vertical middle of the block.
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // The matching end of this was a Hero flying to
                              // the detail screen's AppBar title. It fought
                              // the container transform, which already
                              // carries the card's contents into place.
                              //
                              // Flexible, not Expanded: Expanded makes the
                              // title claim the whole row whatever its length,
                              // which parked the chevron against the percentage
                              // instead of against the name it belongs to. Loose
                              // fit lets a short name take only its own width so
                              // the chevron follows it, and a long one still
                              // ellipsizes at the same limit.
                              // Two lines: the subject name is the card's
                              // subject, and one line ellipsized most real
                              // names ("Computer Science Practical VIII…") at a
                              // larger system font. The card grows instead.
                              Flexible(
                                child: Text(
                                  subject.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    height: 1.25,
                                  ),
                                ),
                              ),
                              const SizedBox(width: AppDimens.space4),
                              // Nudged down onto the first line's optical
                              // centre, since the row is now top-aligned for
                              // wrapping names.
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: theme.dividerColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppDimens.space8),
                        Text(
                          held ? '${percent.toStringAsFixed(1)}%' : '—',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: held ? labelColor : quiet,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppDimens.space12),
                    TweenAnimationBuilder<double>(
                      // Fills from empty only on a cold launch — see
                      // [_sweepsPlayed]. On a tab return or a reload the bar
                      // is already at its value on the first frame.
                      tween: Tween(
                        begin: _sweepsPlayed ? fraction : 0.0,
                        end: fraction,
                      ),
                      duration: _sweepsPlayed
                          ? Duration.zero
                          : AppMotion.duration(context, AppMotion.slow),
                      curve: AppMotion.enter,
                      builder: (context, value, _) => LinearProgressIndicator(
                        value: value,
                        color: barColor,
                        backgroundColor: theme.dividerColor,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                    ),
                    const SizedBox(height: AppDimens.space8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            held ? '$attended/$total lectures' : 'No lectures yet',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        if (!isJunior && held) ...[
                          const SizedBox(width: AppDimens.space8),
                          Text(
                            isSafe ? 'Safe' : 'Risk',
                            style: TextStyle(
                              color: labelColor,
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (total > 0 && !isJunior)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.space16,
                    vertical: AppDimens.space10,
                  ),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: const BorderRadius.only(
                      bottomLeft: AppDimens.rLg,
                      bottomRight: AppDimens.rLg,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isSafe
                            ? Icons.lightbulb_outline
                            : Icons.warning_amber_rounded,
                        size: 14,
                        color: onBg,
                      ),
                      const SizedBox(width: AppDimens.space6),
                      Expanded(
                        child: Text(
                          insight['text'] as String,
                          style: TextStyle(
                            color: onBg,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
