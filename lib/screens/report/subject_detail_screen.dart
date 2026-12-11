import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../database/attendance_dao.dart';
import '../../models/attendance_point.dart';
import '../../models/subject.dart';
import '../../services/app_refresh_bus.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../utils/calculation_utils.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/attendance_line_chart.dart';

class SubjectDetailScreen extends StatefulWidget {
  final Subject subject;

  /// Inclusive calendar range every figure and every history row on this page is
  /// confined to, or null for the whole of the subject's history.
  ///
  /// Only meaningful alongside [reportLabel]. Null with a label set is the
  /// report's own Semester mode, which counts every record the semester holds —
  /// see [SubjectReportArgs].
  final DateTimeRange? reportRange;

  /// Set when this page was opened from the Analytics & Reports breakdown, and
  /// names the period the report covers ('Semester 3', 'Mar 10 – Mar 20, 2020').
  ///
  /// This is what makes the page a *report* rather than the live view: the
  /// figures describe a closed period, so the "Safe to Skip" projection — which
  /// is a statement about lectures *after* that period — is not shown.
  final String? reportLabel;

  /// College type ('junior' or 'degree'). When null, inferred from subject's semester.
  final String? collegeType;

  /// Overall Junior term compliance status (true if overall >= 75%).
  /// When provided, immediately styles the progress bar for Junior College.
  /// If null and collegeType is junior, computed from DB stats during _loadHistory.
  final bool? juniorOverallSafe;

  /// Optional test overrides for fast widget testing without database setup.
  final int? overrideAttended;
  final int? overrideTotal;

  const SubjectDetailScreen({
    super.key,
    required this.subject,
    this.reportRange,
    this.reportLabel,
    this.collegeType,
    this.juniorOverallSafe,
    this.overrideAttended,
    this.overrideTotal,
  });

  @override
  State<SubjectDetailScreen> createState() => _SubjectDetailScreenState();
}

/// What Analytics & Reports hands to [SubjectDetailScreen] through the router's
/// `extra` when one of its subject-breakdown cards is opened.
///
/// A record rather than a class for the same reason [AttendanceUpsert] is one:
/// it is a call argument bundle with no behaviour of its own.
///
/// `range` is null for a Semester report and carries the picked span for a
/// Custom Dates one — mirroring exactly how the report itself counts each mode
/// (`getAttendanceStats` for the whole semester, `getAttendanceStatsForDateRange`
/// for a span), so the page's numbers can never disagree with the card that
/// opened it. `label` is how the report described that period.
typedef SubjectReportArgs = ({
  Subject subject,
  DateTimeRange? range,
  String label,
  String? collegeType,
  bool? juniorOverallSafe,
});

class _SubjectDetailScreenState extends State<SubjectDetailScreen>
    with SingleTickerProviderStateMixin {
  final AttendanceDao _attendanceDao = AttendanceDao();

  bool _isLoading = true;
  List<Map<String, dynamic>> _history = [];
  List<ProjPoint> _timeline = const [];
  DateTime? _timelineStart;
  DateTime? _timelineEnd;
  int _historyGeneration = 0;
  int _attended = 0;
  int _total = 0;
  bool _juniorOverallSafe = false;

  // Skip calculator state
  List<DateTime> _skippableDates = [];
  final Map<DateTime, int> _skippableCounts = {}; // date -> lectures that day
  int _maxSkips = 0;

  late AnimationController _animController;
  late Animation<double> _fadeAnim;

  /// True when the subject belongs to Junior College.
  bool get _isJunior {
    if (widget.collegeType != null) {
      return widget.collegeType == 'junior';
    }
    return widget.subject.semester == 11 || widget.subject.semester == 12;
  }

  /// True when the page was opened from Analytics & Reports, so it describes a
  /// closed period rather than the live standing. Drives two things: the figures
  /// are range-scoped, and the "Safe to Skip" projection is withheld.
  bool get _isReportScope => widget.reportLabel != null;

  bool get _showTimeline => !kIsWeb && !_isReportScope;

  /// The scoped range as `yyyy-MM-dd` bounds for the DAO, or null when the page
  /// covers the subject's whole history.
  ({String start, String end})? get _rangeKeys {
    final range = _isReportScope ? widget.reportRange : null;
    if (range == null) return null;
    final fmt = DateFormat('yyyy-MM-dd');
    return (start: fmt.format(range.start), end: fmt.format(range.end));
  }

  @override
  void initState() {
    super.initState();
    if (widget.juniorOverallSafe != null) {
      _juniorOverallSafe = widget.juniorOverallSafe!;
    }
    if (widget.overrideAttended != null && widget.overrideTotal != null) {
      _attended = widget.overrideAttended!;
      _total = widget.overrideTotal!;
      _isLoading = false;
    }
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeAnim = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
    );
    if (widget.overrideAttended == null) {
      AppRefreshBus.instance.addListener(_refresh);
      _refresh();
    }
  }

  @override
  void dispose() {
    AppRefreshBus.instance.removeListener(_refresh);
    _animController.dispose();
    super.dispose();
  }

  // Note: this commit deliberately does NOT wait for the container transform to
  // finish. Holding it until the morph settled was tried (2026-08-02) to keep
  // the whole-page rebuild out of the flight, and it caused a worse artefact:
  // with the destination showing nothing but a centred spinner for the entire
  // morph, the cross-fade had nothing to fade into, so the card clone — which
  // the transform holds fully opaque throughout — stayed visible all the way up,
  // stretched to full width with its LinearProgressIndicator across the top,
  // and then vanished when the content finally landed. A visible flicker in
  // place of a possible hitch is a bad trade.
  //
  // The real fix is to give this screen a first paint worth cross-fading into:
  // `widget.subject` already carries name/attended/total, so the header card can
  // render immediately and only the history list needs to wait on the DB.

  void _refresh() => unawaited(_loadHistory());

  Future<void> _loadHistory() async {
    if (widget.subject.id == null) return;
    final generation = ++_historyGeneration;

    final keys = _rangeKeys;
    final records = keys == null
        ? await _attendanceDao.getAttendanceHistoryForSubject(
            widget.subject.id!,
          )
        : await _attendanceDao.getAttendanceHistoryForSubjectInRange(
            widget.subject.id!,
            keys.start,
            keys.end,
          );

    int attendedCount = 0;
    int totalCount = 0;
    for (var record in records) {
      final status = record['status'];
      if (status == 'NU' || status == 'NC') continue;
      totalCount++;
      if (status == 'P') {
        attendedCount++;
      }
    }

    final timeline = _showTimeline
        ? runningAttendance(
            records.map((record) => (
              DateTime.tryParse((record['date'] as String).split('_').first),
              record['status'] as String,
            )),
          )
        : const <ProjPoint>[];
    final timelineBounds = timeline.length < 2
        ? null
        : await _attendanceDao.getAttendanceDateBoundsForSemester(
            widget.subject.semester,
            forTimeline: true,
          );

    bool? juniorSafe = widget.juniorOverallSafe;
    if (_isJunior && juniorSafe == null) {
      final stats = keys == null
          ? await _attendanceDao.getAttendanceStats(widget.subject.semester)
          : await _attendanceDao.getAttendanceStatsForDateRange(
              keys.start,
              keys.end,
              widget.subject.semester,
            );
      int totAtt = 0;
      int totLec = 0;
      for (final s in stats.values) {
        totAtt += s['attended'] ?? 0;
        totLec += s['total'] ?? 0;
      }
      final double overall = totLec == 0 ? 0.0 : (totAtt / totLec) * 100;
      juniorSafe = overall >= 75.0 - 1e-9;
    }

    if (!mounted || generation != _historyGeneration) return;
    if (!_isReportScope && !_isJunior) {
      _calculateSkippableDates(records, attendedCount, totalCount);
    }
    setState(() {
      _history = records;
      _timeline = timeline;
      _timelineStart = timelineBounds?.firstDate;
      _timelineEnd = timelineBounds?.lastDate;
      _total = totalCount;
      _attended = attendedCount;
      if (juniorSafe != null) {
        _juniorOverallSafe = juniorSafe;
      }
      _isLoading = false;
    });
    _animController.forward(from: 0);
  }

  /// Works out how many upcoming lectures of this subject can be skipped while
  /// staying at or above the required percentage, and — crucially — *which
  /// days* those are. Delegates to [computeSkipPlan], which derives the
  /// recurring weekday pattern from this subject's own attendance history, so
  /// it does not depend on a manually-configured or inferred global timetable.
  void _calculateSkippableDates(
    List<Map<String, dynamic>> records,
    int attended,
    int total,
  ) {
    final plan = computeSkipPlan(
      history: records,
      attended: attended,
      total: total,
      requiredPercent: widget.subject.requiredPercent,
      today: DateTime.now(),
    );
    _maxSkips = plan.maxSkips;
    _skippableDates = plan.dates;
    _skippableCounts
      ..clear()
      ..addAll(plan.countPerDate);
  }

  // ✅ NEW: Delete Record Logic
  Future<void> _deleteRecord(int timetableId, String date) async {
    await _attendanceDao.deleteAttendance(timetableId, date);
    CloudSyncService().backupDataToCloud(); // Auto-sync

    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Attendance record deleted')));
  }

  // Toggle using the persisted baseline so Subject History and Calendar have
  // identical edit behavior regardless of where a row was displayed.
  Future<void> _toggleStatus(
    int timetableId,
    String date,
    String currentStatus,
    String? originalStatus,
  ) async {
    Haptics.impact();
    String newStatus;
    if (currentStatus == 'NU') {
      newStatus = 'P';
    } else if (currentStatus == 'P') {
      newStatus = 'A';
    } else if (originalStatus == 'NU') {
      newStatus = 'NU';
    } else {
      newStatus = 'P';
    }

    await _attendanceDao.upsertAttendance(
      timetableId: timetableId,
      date: date,
      status: newStatus,
      source: 'manual',
    );

    CloudSyncService().backupDataToCloud();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final c = context.appColors;

    final percent = _total == 0 ? 0.0 : (_attended / _total) * 100;
    final isJunior = _isJunior;
    final isSafe = percent >= widget.subject.requiredPercent;
    final Color percentColor = isJunior
        ? (theme.textTheme.bodyLarge?.color ?? theme.colorScheme.primary)
        : (isSafe ? c.success : c.danger);
    final Color barColor = isJunior
        ? (_juniorOverallSafe
            ? const Color(0xFF49AD4F)
            : const Color(0xFFF14134))
        : (isSafe ? c.success : c.danger);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        // Room for a two-line subject name (see the title below) — the default
        // 56 clips the second line at a larger system font.
        toolbarHeight: 72,
        // Deliberately not a Hero. The container transform already carries this
        // title up from the tapped card: it lays the page out full-size and
        // clips it to a rect that grows from the tile, so the AppBar rides
        // along with everything else. A Hero on top of that animated the title
        // a second time, on the route's raw animation under Material's
        // front-loaded fastOutSlowIn rather than the transform's emphasized
        // easing — so it reached the top while the card was still expanding.
        title: Text(
          widget.subject.name,
          // Two lines so a full subject name is readable in the header rather
          // than clipped to "Computer Science Practical…" at a larger font.
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: theme.textTheme.bodyLarge?.color,
            fontWeight: FontWeight.bold,
            fontSize: 17,
            height: 1.2,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: theme.iconTheme,
      ),
      // Pushed screen: the AppBar covers the status bar, but the body still
      // needs bottom inset protection on gesture-nav devices.
      body: SafeArea(
        top: false,
        child: _isLoading
            ? Center(
                child: CircularProgressIndicator(
                  color: theme.colorScheme.primary,
                ),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 700),
                  child: CustomScrollView(
                    // The whole page is one scroll surface. The stats card, skip
                    // calculator and section header used to sit in a Column above
                    // an Expanded ListView, so they were pinned in place and only
                    // the history could scroll. As slivers they scroll with the
                    // list while the list itself stays lazily built.
                    slivers: [
                      // OVERALL STATS CARD
                      SliverToBoxAdapter(
                        child: FadeTransition(
                          opacity: _fadeAnim,
                          child: Padding(
                            // Same horizontal inset (20) as every other section on
                            // this page so all cards share one left/right edge.
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20.0,
                              vertical: 16.0,
                            ),
                            child: Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: theme.cardColor,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: theme.dividerColor),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    // A report states a subject's standing over
                                    // a period that has closed; "Current" would
                                    // claim it is where the subject stands now.
                                    _isReportScope
                                        ? 'Attendance in This Period'
                                        : 'Current Attendance',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? Colors.grey.shade400
                                          : Colors.grey.shade700,
                                    ),
                                  ),
                                  // Names the period every number below is
                                  // counted over, so a percentage that differs
                                  // from the dashboard's reads as scoped rather
                                  // than as a disagreement.
                                  if (_isReportScope) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary
                                            .withAlpha(20),
                                        borderRadius: BorderRadius.circular(
                                          AppDimens.radiusPill,
                                        ),
                                        border: Border.all(
                                          color: theme.colorScheme.primary
                                              .withAlpha(60),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.date_range_rounded,
                                            size: 14,
                                            color: theme.colorScheme.primary,
                                          ),
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: Text(
                                              widget.reportLabel!,
                                              maxLines: 2,
                                              textAlign: TextAlign.center,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                height: 1.25,
                                                color:
                                                    theme.colorScheme.primary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '${percent.toStringAsFixed(2)}%',
                                      style: TextStyle(
                                        fontSize: 48,
                                        fontWeight: FontWeight.bold,
                                        color: percentColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '$_attended / $_total Lectures Attended',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: theme.textTheme.bodyLarge?.color,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  TweenAnimationBuilder<double>(
                                    tween: Tween(
                                      begin: 0,
                                      end: _total == 0 ? 0.0 : percent / 100,
                                    ),
                                    duration: const Duration(
                                      milliseconds: 1200,
                                    ),
                                    curve: Curves.easeOutCubic,
                                    builder: (context, value, _) =>
                                        LinearProgressIndicator(
                                          value: value,
                                          color: barColor,
                                          backgroundColor: theme.dividerColor,
                                          minHeight: 6,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                  ),
                                  if (!isJunior) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      'Required: ${widget.subject.requiredPercent}%',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color:
                                            theme.textTheme.bodyMedium?.color,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                      // SKIP CALCULATOR — live view only.
                      //
                      // A report answers "where did this subject stand over
                      // this period"; "you can skip N upcoming lectures" is a
                      // projection past that period's end, so it belongs to the
                      // dashboard's live view and not here. `_maxSkips` is left
                      // at 0 for a report scope, so the guard is belt and
                      // braces — but it is the guard that states the rule.
                      if (!isJunior && !_isReportScope && _maxSkips > 0)
                        SliverToBoxAdapter(
                          child: FadeTransition(
                            opacity: _fadeAnim,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20.0,
                              ),
                              child: Container(
                                padding: const EdgeInsets.all(16),
                                margin: const EdgeInsets.only(bottom: 12),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.green.withAlpha(20)
                                      : Colors.green.shade50,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.green.withAlpha(60)
                                        : Colors.green.shade200,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.event_available_rounded,
                                          size: 20,
                                          color: isDark
                                              ? Colors.green.shade300
                                              : Colors.green.shade700,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Safe to Skip',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.bold,
                                              color: isDark
                                                  ? Colors.green.shade300
                                                  : Colors.green.shade800,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? Colors.green.withAlpha(40)
                                                : Colors.green.shade100,
                                            borderRadius: BorderRadius.circular(
                                              20,
                                            ),
                                          ),
                                          child: Text(
                                            '$_maxSkips lecture${_maxSkips > 1 ? 's' : ''}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: isDark
                                                  ? Colors.green.shade200
                                                  : Colors.green.shade800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (_skippableDates.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        'Upcoming lectures you can miss and still stay above ${widget.subject.requiredPercent.toStringAsFixed(0)}%:',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          height: 1.4,
                                          color: isDark
                                              ? Colors.green.shade400
                                              : Colors.green.shade700,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: _skippableDates.map((date) {
                                          final count =
                                              _skippableCounts[date] ?? 1;
                                          return Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: theme.cardColor,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: theme.dividerColor,
                                              ),
                                            ),
                                            child: Text(
                                              count > 1
                                                  ? '${DateFormat('EEE, MMM d').format(date)}  ·  ${count}x'
                                                  : DateFormat(
                                                      'EEE, MMM d',
                                                    ).format(date),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: theme
                                                    .textTheme
                                                    .bodyLarge
                                                    ?.color,
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                    ] else ...[
                                      const SizedBox(height: 8),
                                      Text(
                                        'You are $_maxSkips lecture${_maxSkips > 1 ? 's' : ''} ahead of target. Specific dates will appear once this subject has a regular weekly pattern in your report.',
                                        maxLines: 4,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          height: 1.4,
                                          color: isDark
                                              ? Colors.green.shade400
                                              : Colors.green.shade700,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                      if (_showTimeline)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: Card(
                              child: Padding(
                                padding: const EdgeInsets.all(AppDimens.space16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Attendance Over Time',
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    const SizedBox(height: AppDimens.space8),
                                    if (_timeline.length < 2)
                                      Text(
                                        'Record lectures on two days to see the trend.',
                                        style: theme.textTheme.bodySmall,
                                      )
                                    else ...[
                                      Text(
                                        attendanceChartGestureHint,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                      const SizedBox(height: AppDimens.space8),
                                      SizedBox(
                                        height: 140,
                                        child: AttendanceLineChart(
                                          animateHistory: true,
                                          subjectName: widget.subject.name,
                                          history: _timeline,
                                          from: _timelineStart,
                                          to: _timelineEnd,
                                          target: isJunior
                                              ? 75
                                              : widget.subject.requiredPercent,
                                          targetLabel: isJunior
                                              ? 'Overall target'
                                              : 'Target',
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                      // TIMELINE HEADER & UX HINT
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20.0,
                            vertical: 8.0,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Text(
                                  'Attendance History',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: theme.textTheme.bodyLarge?.color,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // ✅ Awesome UX Hint for the user
                              Flexible(
                                child: Text(
                                  'Tap to edit • Swipe to delete',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: theme.textTheme.bodyMedium?.color,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // TIMELINE LIST
                      if (_history.isEmpty)
                        SliverFillRemaining(
                          // Centres the empty message in the space left below the
                          // cards, the way the old Expanded did.
                          hasScrollBody: false,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              child: Text(
                                // "yet" is wrong for a closed period — nothing
                                // more is going to arrive in it.
                                _isReportScope
                                    ? 'No lectures recorded in this period.'
                                    : 'No attendance recorded yet.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: theme.textTheme.bodyMedium?.color,
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          sliver: SliverList.builder(
                            itemCount: _history.length,
                            itemBuilder: (context, index) {
                              final record = _history[index];
                              final dateStr = record['date'];
                              final status = record['status'];
                              final timetableId = record['timetable_entry_id'];

                              String strippedDateStr = dateStr.contains('_')
                                  ? dateStr.split('_')[0]
                                  : dateStr;
                              DateTime? parsedDate = DateTime.tryParse(
                                strippedDateStr,
                              );
                              String formattedDate = dateStr;
                              if (parsedDate != null) {
                                formattedDate = DateFormat(
                                  'EEEE, MMM d, yyyy',
                                ).format(parsedDate);
                              }

                              final isPresent = status == 'P';
                              final isNU = status == 'NU';
                              final isNotConducted = status == 'NC';
                              final isManual =
                                  (record['source'] as String?) == 'manual';
                              final Color colorBg;
                              final Color colorIcon;
                              if (isNU || isNotConducted) {
                                colorBg = isDark
                                    ? Colors.orange.shade400.withAlpha(48)
                                    : Colors.orange.withAlpha(48);
                                colorIcon = isDark
                                    ? Colors.orange.shade300
                                    : Colors.orange.shade700;
                              } else if (isPresent) {
                                colorBg = isDark
                                    ? Colors.green.shade400.withAlpha(64)
                                    : Colors.green.withAlpha(64);
                                colorIcon = isDark
                                    ? Colors.green.shade300
                                    : Colors.green.shade700;
                              } else {
                                colorBg = isDark
                                    ? Colors.red.shade400.withAlpha(64)
                                    : Colors.red.withAlpha(64);
                                colorIcon = isDark
                                    ? Colors.red.shade300
                                    : Colors.red.shade700;
                              }

                              // ✅ NEW: Wrapped Card in Dismissible for Swipe-to-Delete
                              return Dismissible(
                                key: Key('${timetableId}_$dateStr'),
                                direction: DismissDirection
                                    .endToStart, // Swipe Left only
                                background: Container(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.only(right: 20),
                                  decoration: BoxDecoration(
                                    color: Colors.red.shade600,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: Colors.white,
                                    size: 28,
                                  ),
                                ),
                                confirmDismiss: (direction) async {
                                  return await showAppDialog(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      title: Text(
                                        'Delete Record?',
                                        style: TextStyle(
                                          color:
                                              theme.textTheme.bodyLarge?.color,
                                        ),
                                      ),
                                      content: Text(
                                        'Are you sure you want to delete this attendance record?',
                                        style: TextStyle(
                                          color:
                                              theme.textTheme.bodyMedium?.color,
                                        ),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, false),
                                          child: const Text('Cancel'),
                                        ),
                                        TextButton(
                                          onPressed: () {
                                            Haptics.heavy();
                                            Navigator.pop(ctx, true);
                                          },
                                          child: const Text(
                                            'Delete',
                                            style: TextStyle(
                                              color: Colors.red,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                                onDismissed: (direction) {
                                  _deleteRecord(timetableId, dateStr);
                                },
                                child: Card(
                                  color: theme.cardColor,
                                  elevation: 0,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  clipBehavior: Clip.antiAlias,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(color: theme.dividerColor),
                                  ),
                                  // ✅ NEW: Wrapped ListTile in InkWell for Tap-to-Edit
                                  child: InkWell(
                                    onTap: isNotConducted
                                        ? null
                                        : () => _toggleStatus(
                                            timetableId,
                                            dateStr,
                                            status,
                                            record['original_status']
                                                as String?,
                                          ),
                                    child: ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 4,
                                          ),
                                      leading: Container(
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(
                                          color: colorBg,
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          isNU || isNotConducted
                                              ? Icons.help_outline_rounded
                                              : (isPresent
                                                    ? Icons.check_rounded
                                                    : Icons.close_rounded),
                                          color: colorIcon,
                                          size: 20,
                                        ),
                                      ),
                                      title: Text(
                                        formattedDate,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color:
                                              theme.textTheme.bodyLarge?.color,
                                        ),
                                      ),
                                      subtitle: isNotConducted
                                          ? Text(
                                              'Planned lecture was not conducted.',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: Colors.orange.shade400,
                                              ),
                                            )
                                          : isNU
                                          ? Text(
                                              'Status not updated in PDF. Tap to set.',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: Colors.orange.shade400,
                                              ),
                                            )
                                          : isManual
                                          ? Text(
                                              'Manually marked',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: theme
                                                    .textTheme
                                                    .bodyMedium
                                                    ?.color
                                                    ?.withAlpha(160),
                                              ),
                                            )
                                          : null,
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (isManual)
                                            Container(
                                              margin: const EdgeInsets.only(
                                                right: 6,
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: theme.dividerColor
                                                    .withAlpha(80),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                'Manual',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color: theme
                                                      .textTheme
                                                      .bodyMedium
                                                      ?.color
                                                      ?.withAlpha(160),
                                                ),
                                              ),
                                            ),
                                          Flexible(
                                            child: Text(
                                              isNotConducted
                                                  ? 'Not Conducted'
                                                  : isNU
                                                  ? 'Not Updated'
                                                  : (isPresent
                                                        ? 'Present'
                                                        : 'Absent'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                color: colorIcon,
                                                fontSize: 14,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Icon(
                                            Icons.swap_horiz_rounded,
                                            size: 16,
                                            color: theme.dividerColor,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
