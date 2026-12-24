import 'dart:async' show unawaited;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/attendance_dao.dart';
import '../../database/subject_dao.dart';
import '../../router/app_router.dart';
import '../../router/web_routes.dart';
import '../../services/attendance_preferences_service.dart';
import '../../services/auth_service.dart';
import '../../services/auto_refresh_service.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../services/review_service.dart';
import '../../services/scheduled_fetch_service.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_motion.dart';
import '../../theme/container_transform.dart';
import '../../theme/theme_provider.dart'; // ✅ NEW IMPORT
import '../../widgets/app_tour.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/backup_sync_card.dart';
import '../../widgets/pressable.dart';
import '../../widgets/smooth_theme_switch.dart';
import '../../widgets/sync_conflict_dialog.dart';
import '../../widgets/terms_notice.dart';
import '../dashboard/attendance_forecast_screen.dart';
import '../root/tab_page_state.dart';
import '../web/web_account_navigation.dart';
import 'design_lab_screen.dart'; // TEMPORARY, never commit
import '../../theme/app_theme.dart';
import '../../theme/glass_surface.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => ProfileScreenState();
}

class ProfileScreenState extends TabPageState<ProfileScreen>
    with AutomaticKeepAliveClientMixin {
  // Kept alive so a tab slide composites this page instead of rebuilding it
  // mid-drag (§1.6).
  @override
  bool get wantKeepAlive => true;

  final AttendanceDao _attendanceDao = AttendanceDao();
  final SubjectDao _subjectDao = SubjectDao();

  String name = '';
  String course = '';
  String year = '';
  String division = '';
  int semester = 1;
  String collegeType = 'degree';
  String term = 'FYJC';

  double overallAttendance = 0.0;

  /// Target %, for the hero card's status pill and the bar's target tick. Same
  /// pref the dashboard reads, so the two screens cannot disagree.
  double _requiredTarget = 75.0;
  double _subjectTarget = AttendancePreferencesService.defaultSubject;
  int _subjectCount = 0;

  /// When the nightly SAP fetch runs, or null while it is off.
  String? _nightlyAt;

  bool _loading = true;
  String _appVersion = '';

  /// Drives the chevron rotation while the semester picker sheet is open.
  bool _semesterPickerOpen = false;

  /// First letters of the first two words of [name], for the avatar. Falls back
  /// to a single letter for a mononym and '?' for an empty name.
  String get _initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts[1][0]).toUpperCase();
  }

  /// The design shows a year span (`Year 2026 – 2027`); [year] holds one value.
  /// Render the span only when it parses as a real calendar year — an ordinal
  /// like "3" or "TY" is shown as entered, never as `Year 3 – 4`.
  String get _yearLabel {
    final int? start = int.tryParse(year.trim());
    if (start != null && start >= 1900 && start <= 2200) {
      return 'Year $start – ${start + 1}';
    }
    return year.trim().isEmpty ? '' : 'Year ${year.trim()}';
  }

  @override
  void initState() {
    super.initState();
    _loadProfileData();
  }

  @override
  Future<void> reloadData() => _loadProfileData();

  Future<void> _loadProfileData() async {
    final prefs = await SharedPreferences.getInstance();
    semester = prefs.getInt('semester') ?? 1;
    collegeType = prefs.getString('college_type') ?? 'degree';
    term =
        prefs.getString('term') ??
        (semester == 12 || semester == 2 ? 'SYJC' : 'FYJC');
    // Junior College is always held to 75% overall, as on the dashboard.
    _requiredTarget = collegeType == 'junior'
        ? 75.0
        : prefs.getDouble(AttendancePreferencesService.overallKey) ??
              AttendancePreferencesService.defaultOverall;
    _subjectTarget =
        prefs.getDouble(AttendancePreferencesService.subjectKey) ??
        AttendancePreferencesService.defaultSubject;

    final subjectsForSem = await _subjectDao.getSubjectsBySemester(semester);
    final stats = await _attendanceDao.getAttendanceStats(semester);

    int attended = 0;
    int total = 0;

    for (final sub in subjectsForSem) {
      final s = stats[sub.id];
      if (s != null) {
        attended += s['attended']!;
        total += s['total']!;
      }
    }

    final nightly = kIsWeb ? null : await ScheduledFetchService.load();
    if (!mounted) return;

    setState(() {
      _subjectCount = subjectsForSem.length;
      _nightlyAt = nightly?.enabled ?? false
          ? nightly!.time.format(context)
          : null;
      name = prefs.getString('full_name') ?? 'AttendEase User';
      course = prefs.getString('course') ?? '';
      year = prefs.getString('year') ?? '';
      division = prefs.getString('division') ?? '';

      overallAttendance = total == 0 ? 0.0 : (attended / total) * 100;
      _loading = false;
    });

    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _appVersion = info.version;
        });
      }
    } catch (_) {}
  }

  Future<void> _switchSemester(int newSemester, [String? newTerm]) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('semester', newSemester);
    if (newTerm != null) {
      await prefs.setString('term', newTerm);
    } else if (collegeType == 'junior') {
      await prefs.setString(
        'term',
        (newSemester == 12 || newSemester == 2) ? 'SYJC' : 'FYJC',
      );
    }

    setState(() => _loading = true);
    await _loadProfileData();

    // Auto-sync after switching semester
    CloudSyncService().backupDataToCloud();

    if (!mounted) return;
    final message = collegeType == 'junior'
        ? 'Switched to $term'
        : 'Switched to Semester $newSemester';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// The hero card's semester switcher — a bottom sheet rather than an anchored
  /// dropdown, which would paint its own material over the bordered card.
  Future<void> _showSemesterPicker() async {
    setState(() => _semesterPickerOpen = true);
    final theme = Theme.of(context);
    final isJunior = collegeType == 'junior';

    if (isJunior) {
      final String? picked = await showAppModalSheet<String>(
        context: context,
        builder: (ctx) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(
                      color: theme.dividerColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Text(
                  'Active Term',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppDimens.space12),
                ...['FYJC', 'SYJC'].map((t) {
                  final bool isCurrent = t == term;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.school_rounded,
                      color: isCurrent
                          ? theme.colorScheme.primary
                          : theme.textTheme.bodyMedium?.color,
                    ),
                    title: Text(
                      t,
                      style: TextStyle(
                        fontWeight: isCurrent
                            ? FontWeight.bold
                            : FontWeight.w500,
                        color: isCurrent ? theme.colorScheme.primary : null,
                      ),
                    ),
                    trailing: isCurrent
                        ? Icon(
                            Icons.check_rounded,
                            color: theme.colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(ctx).pop(t),
                  );
                }),
              ],
            ),
          );
        },
      );
      if (mounted) setState(() => _semesterPickerOpen = false);
      if (picked != null && picked != term) {
        await _switchSemester(picked == 'SYJC' ? 12 : 11, picked);
      }
      return;
    }

    // Which semester SAP calls current, so the list can say so: the semester
    // numbering follows the portal, which isn't always what students expect.
    final int? portalCurrent = await const AutoRefreshService()
        .currentSemester();
    if (!mounted) return;

    final int? picked = await showAppModalSheet<int>(
      context: context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 20),
                  decoration: BoxDecoration(
                    color: theme.dividerColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                'Active Semester',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: AppDimens.space12),
              ...List.generate(8, (i) {
                final int sem = i + 1;
                final bool isCurrent = sem == semester;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.school_rounded,
                    color: isCurrent
                        ? theme.colorScheme.primary
                        : theme.textTheme.bodyMedium?.color,
                  ),
                  title: Text(
                    'Semester $sem',
                    style: TextStyle(
                      fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                      color: isCurrent ? theme.colorScheme.primary : null,
                    ),
                  ),
                  subtitle: sem == portalCurrent
                      ? Text(
                          'Current semester, from SAP',
                          style: theme.textTheme.bodySmall,
                        )
                      : null,
                  trailing: isCurrent
                      ? Icon(
                          Icons.check_rounded,
                          color: theme.colorScheme.primary,
                        )
                      : null,
                  onTap: () => Navigator.of(ctx).pop(sem),
                );
              }),
            ],
          ),
        );
      },
    );
    if (mounted) setState(() => _semesterPickerOpen = false);
    if (picked != null && picked != semester) await _switchSemester(picked);
  }

  /// Pull-to-refresh: bidirectional cloud sync then reload
  Future<void> _syncAndReload() async {
    Haptics.impact();
    await syncAndResolve(context);
    if (!mounted) return;
    await _loadProfileData();
  }

  /// Opens Play's review page for AttendEase, deep-linked to the ratings
  /// section where "Write feedback" lives. The same page opens on every tap,
  /// whether or not the user has already reviewed — see ReviewService for why
  /// the in-app sheet is deliberately not used here. On web it opens the web
  /// listing in a new tab. If nothing can be opened (e.g. the app is not yet
  /// public on Play), tell the user rather than leaving them on Play's "URL not
  /// found" page.
  Future<void> _rateApp() async {
    final opened = await ReviewService.instance.openReviewComposer();
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          "AttendEase isn't publicly listed on Google Play yet — "
          'rating will open once it is published.',
        ),
      ),
    );
  }

  /// Asks whether to log out anyway after the cloud backup failed. Logging out
  /// wipes local data, so without a cloud copy the data is unrecoverable —
  /// this is the last point at which the user can back out.
  Future<bool?> _confirmLogoutWithoutBackup(BuildContext ctx) {
    return showAppDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Backup Failed'),
        content: const Text(
          'Your data could not be backed up to the cloud, and logging out '
          'erases it from this device.\n\n'
          'Stay logged in and try syncing again, or log out and lose any '
          'changes since your last successful backup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Stay Logged In'),
          ),
          ElevatedButton(
            // The label's colour rides on the button's own foregroundColor
            // rather than a raw TextStyle on the Text, so no call site here
            // constructs a TextStyle from scratch — the pattern that resets
            // fontFamily to null wherever the receiving widget replaces its
            // style instead of merging.
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Log Out Anyway'),
          ),
        ],
      ),
    );
  }

  /// Guests have no cloud document, so their data only ever exists on this
  /// device. Logging out deletes it outright — say so plainly.
  Future<bool?> _confirmGuestLogout(BuildContext ctx) {
    return showAppDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Delete Guest Data?'),
        content: const Text(
          'Guest sessions are not backed up to the cloud. Logging out will '
          'permanently delete everything from this device — your attendance '
          'data, settings and saved SAP portal ID and password.\n\n'
          'To keep it, cancel and link a Google account in Account Settings '
          'first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Haptics.heavy();
              Navigator.pop(dialogCtx, true);
            },
            child: const Text('Log Out & Delete'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleLogout() async {
    final rootContext = context;
    final confirmed = await showAppDialog<bool>(
      context: rootContext,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Log Out?'),
        content: const Text(
          'Your data will be securely backed up to the cloud before logging out.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Haptics.heavy();
              Navigator.pop(dialogCtx, true);
            },
            child: const Text('Log Out'),
          ),
        ],
      ),
    );

    if (confirmed != true || !rootContext.mounted) return;

    // Back up before sign-out because AuthService wipes local user data. Every
    // progress route is owned and closed through the same root navigator; the
    // profile itself lives under a nested shell navigator on web.
    final user = FirebaseAuth.instance.currentUser;
    final isGuest = user?.isAnonymous ?? false;

    var allowUnsyncedForecast = false;
    if (!isGuest) {
      final rootNavigator = AppRouter.rootNavigatorKey.currentState;
      showAppDialog<void>(
        context: rootContext,
        barrierDismissible: false,
        builder: (_) =>
            const Center(child: CircularProgressIndicator(color: Colors.white)),
      );

      bool backedUp = false;
      try {
        backedUp = await CloudSyncService()
            .backupDataToCloud(waitForCurrent: true)
            .timeout(const Duration(seconds: 20));
      } catch (e) {
        debugPrint('Logout backup failed: $e');
      } finally {
        if (rootNavigator?.mounted ?? false) rootNavigator!.pop();
      }

      if (!backedUp) {
        if (!rootContext.mounted) return;
        final proceed = await _confirmLogoutWithoutBackup(rootContext);
        if (proceed != true) return;
        allowUnsyncedForecast = true;
      }
    } else {
      if (!rootContext.mounted) return;
      final proceed = await _confirmGuestLogout(rootContext);
      if (proceed != true || !rootContext.mounted) return;
    }

    final rootNavigator = AppRouter.rootNavigatorKey.currentState;
    if (rootNavigator == null || !rootNavigator.mounted) return;
    showAppDialog<void>(
      context: rootNavigator.context,
      barrierDismissible: false,
      builder: (_) =>
          const Center(child: CircularProgressIndicator(color: Colors.white)),
    );

    Object? logoutError;
    try {
      final signOut = AuthService().signOut(
        allowUnsyncedForecast: allowUnsyncedForecast,
      );
      await (kIsWeb ? signOut : signOut.timeout(const Duration(seconds: 20)));
    } catch (e) {
      logoutError = e;
      debugPrint('Logout failed: $e');
    } finally {
      if (rootNavigator.mounted) rootNavigator.pop();
    }

    // A timeout does not cancel Firebase's future, so check the authoritative
    // auth state before reporting a failure or deciding where to navigate.
    if (FirebaseAuth.instance.currentUser == null) {
      if (rootContext.mounted) {
        rootContext.go(kIsWeb ? WebRoutes.start : '/login');
      }
      return;
    }

    if (logoutError != null && rootContext.mounted) {
      Haptics.error();
      ScaffoldMessenger.of(rootContext).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not log out. Check your connection and try again.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // required by AutomaticKeepAliveClientMixin
    final theme = Theme.of(context);
    final isJunior = collegeType == 'junior';
    final gutter = AppBreakpoints.isMobile(context) ? 16.0 : 32.0;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        flexibleSpace: const GlassTopBar(),
        title: const Text('Profile'),
        actions: const [if (kIsWeb) WebsiteButton()],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: RefreshIndicator(
                  edgeOffset: GlassTopBar.inset(context),
                  onRefresh: _syncAndReload,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      GlassTopBar.inset(context) + AppDimens.headerContentGap,
                      gutter,
                      // Clears the floating glass nav bar (Scaffold reports its
                      // height as bottom padding under extendBody).
                      16 + MediaQuery.paddingOf(context).bottom,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppDimens.space24,
                      children: [
                        _heroCard(),
                        // TEMPORARY, never commit.
                        _ProfileSection(
                          title: 'For testing',
                          children: [
                            _ProfileRow(
                              icon: Icons.palette_outlined,
                              title: 'Design test',
                              subtitle: 'Try the new buttons and tooltips',
                              onTap: () =>
                                  openFromCard(context, const DesignLabScreen()),
                            ),
                          ],
                        ),
                        _ProfileSection(
                          title: 'Get your attendance',
                          children: [
                            if (!kIsWeb)
                              AppTour.step(
                                context,
                                key: AppTour.profAttendance,
                                targetRadius: AppDimens.radiusMd,
                                title: 'Auto-Refresh from SAP',
                                description:
                                    'Connect your SVKM account to refresh '
                                    'attendance automatically. Turn on Nightly '
                                    'fetch to set a time for updates.',
                                autoScroll: true,
                                child: _ProfileRow(
                                  icon: Icons.update_rounded,
                                  title: 'Auto-Refresh from SAP',
                                  subtitle: _nightlyAt == null
                                      ? 'Get your attendance fetched for you'
                                      : 'Every night at $_nightlyAt',
                                  onTap: () =>
                                      context.go('/app/profile/auto-refresh'),
                                ),
                              ),
                            AppTour.step(
                              context,
                              key: AppTour.profSync,
                              targetRadius: AppDimens.radiusMd,
                              title: 'Import a report',
                              description:
                                  'Import a fresh attendance PDF to update all '
                                  'your subjects at once.',
                              autoScroll: true,
                              child: _ProfileRow(
                                icon: Icons.upload_file_rounded,
                                title: 'Import a report',
                                subtitle: 'Add the PDF you saved from SAP',
                                onTap: () =>
                                    context.go('/app/profile/refresh-pdf'),
                              ),
                            ),
                          ],
                        ),
                        _ProfileSection(
                          title: 'Plan and review',
                          children: [
                            if (!kIsWeb)
                              _ProfileRow(
                                icon: Icons.show_chart_rounded,
                                title: attendanceForecastLabel,
                                subtitle:
                                    'How many lectures you can still miss',
                                onTap: () => context.push(
                                  AttendanceForecastScreen.location,
                                ),
                              ),
                            // The browser tour highlights reports in the slot
                            // the app uses for SAP.
                            if (kIsWeb)
                              AppTour.step(
                                context,
                                key: AppTour.profAttendance,
                                targetRadius: AppDimens.radiusMd,
                                title: 'Reports',
                                description:
                                    'Generate an attendance report for any date '
                                    'range and see per-subject breakdowns.',
                                autoScroll: true,
                                child: _reportsRow(),
                              )
                            else
                              _reportsRow(),
                          ],
                        ),
                        _ProfileSection(
                          title: isJunior
                              ? 'Your $term setup'
                              : 'Your semester',
                          children: [
                            // Junior College always uses 75% overall.
                            if (!isJunior)
                              _ProfileRow(
                                icon: Icons.flag_rounded,
                                title: 'Attendance targets',
                                subtitle:
                                    '${_requiredTarget.toStringAsFixed(0)}% overall, '
                                    '${_subjectTarget.toStringAsFixed(0)}% in each subject',
                                onTap: () =>
                                    context.go('/app/profile/criteria'),
                              ),
                            _ProfileRow(
                              icon: Icons.menu_book_rounded,
                              title: 'Subjects',
                              subtitle: switch (_subjectCount) {
                                0 => 'Add the subjects you study',
                                1 => '1 subject. Add, rename or remove',
                                final count =>
                                  '$count subjects. Add, rename or remove',
                              },
                              onTap: () => context.go('/app/profile/subjects'),
                            ),
                            _ProfileRow(
                              icon: Icons.calendar_view_week_rounded,
                              title: 'Weekly timetable',
                              subtitle: 'Which lectures you have each day',
                              onTap: () => context.go('/app/profile/timetable'),
                            ),
                            _ProfileRow(
                              icon: Icons.badge_outlined,
                              title: 'Your details and dates',
                              subtitle: isJunior
                                  ? 'Name, course and term dates'
                                  : 'Name, course and semester dates',
                              onTap: () => context.go('/app/profile/basic'),
                            ),
                          ],
                        ),
                        _ProfileSection(
                          title: 'Account and backup',
                          children: [
                            BackupSyncCard(onSyncComplete: _loadProfileData),
                            AppTour.step(
                              context,
                              key: AppTour.profAccount,
                              targetRadius: AppDimens.radiusMd,
                              title: 'Account Settings',
                              description:
                                  'Link a Google account, change your password, '
                                  'and manage other account details here.',
                              autoScroll: true,
                              child: _ProfileRow(
                                icon: Icons.manage_accounts_rounded,
                                title: 'Account Settings',
                                subtitle: 'Sign-in, password, delete account',
                                onTap: () => context.go('/app/profile/account'),
                              ),
                            ),
                          ],
                        ),
                        _ProfileSection(
                          title: 'App settings',
                          children: [
                            _themeToggleTile(),
                            // Browsers mostly cannot vibrate, so only the app
                            // asks.
                            if (!kIsWeb) _hapticsToggleTile(),
                          ],
                        ),
                        _ProfileSection(
                          title: 'Help',
                          children: [
                            AppTour.step(
                              context,
                              key: AppTour.profTour,
                              targetRadius: AppDimens.radiusMd,
                              above: true,
                              title: 'Replay this tour anytime',
                              description:
                                  'Tap here whenever you want to walk through '
                                  'the app again.',
                              autoScroll: true,
                              child: _ProfileRow(
                                icon: Icons.explore_outlined,
                                title: 'Take a quick tour',
                                subtitle: 'See what each part of the app does',
                                opensPage: false,
                                onTap: () => AppTour.instance.requestStart(),
                              ),
                            ),
                            _ProfileRow(
                              icon: Icons.help_outline_rounded,
                              title: 'Questions and answers',
                              onTap: () => context.go('/app/profile/faq'),
                            ),
                            _ProfileRow(
                              icon: Icons.bug_report_outlined,
                              title: 'Report a Bug',
                              onTap: () =>
                                  context.go('/app/profile/bug-report'),
                            ),
                            // No "Check for updates" row: Google Play updates in
                            // the background and the app checks on launch (see
                            // PlayUpdateService in main.dart).
                            _ProfileRow(
                              icon: Icons.star_outline_rounded,
                              title: 'Rate AttendEase',
                              opensPage: false,
                              onTap: _rateApp,
                            ),
                          ],
                        ),
                        _ProfileSection(
                          children: [
                            _ProfileRow(
                              icon: Icons.logout_rounded,
                              title: 'Log out',
                              opensPage: false,
                              danger: true,
                              onTap: _handleLogout,
                            ),
                          ],
                        ),
                        Column(
                          spacing: AppDimens.space8,
                          children: [
                            // By using the app you accept the Terms; the words
                            // open the web Terms page in the browser.
                            const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: AppDimens.space16,
                              ),
                              child: TermsNotice(),
                            ),
                            if (_appVersion.isNotEmpty)
                              Text(
                                'Version $_appVersion',
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _reportsRow() => _ProfileRow(
    icon: Icons.bar_chart_rounded,
    title: 'Reports',
    subtitle: 'Your attendance for any dates, as a PDF',
    onTap: () => context.go('/app/profile/report'),
  );

  /// Who you are and which semester is on show, then how it is going.
  Widget _heroCard() {
    final theme = Theme.of(context);
    final c = context.appColors;
    final bool isAbove = overallAttendance >= _requiredTarget - 1e-9;
    final Color statusColor = isAbove ? c.success : c.danger;
    final Color secondary =
        theme.textTheme.bodyMedium?.color ?? theme.colorScheme.onSurface;
    final detail = theme.textTheme.bodySmall?.copyWith(
      color: secondary,
      fontSize: 13,
      height: 1.35,
    );
    // No room for the name and the semester side by side.
    final narrow = MediaQuery.sizeOf(context).width < 360;

    return Container(
      decoration: Glass.card(context, radius: AppDimens.radiusXl),
      child: Column(
        children: [
          // ── Identity and semester ────────────────────────────
          Padding(
            padding: const EdgeInsets.all(AppDimens.space16),
            child: Row(
              // Top-aligned: a long name or course wraps, and centring would
              // push the avatar and chip to the middle of a tall block.
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: secondary.withAlpha(28),
                    shape: BoxShape.circle,
                    border: Border.all(color: theme.dividerColor),
                  ),
                  child: Text(
                    _initials,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: secondary,
                    ),
                  ),
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: AppDimens.space4,
                    children: [
                      Row(
                        spacing: AppDimens.space8,
                        children: [
                          // Three lines: a full name is the one thing this
                          // card must never cut off.
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                height: 1.25,
                              ),
                            ),
                          ),
                          if (!narrow) _semesterChip(theme),
                        ],
                      ),
                      if (course.isNotEmpty)
                        Text(
                          course,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: detail,
                        ),
                      if (_yearLabel.isNotEmpty)
                        Row(
                          spacing: AppDimens.space6,
                          children: [
                            Icon(
                              Icons.calendar_today_rounded,
                              size: 13,
                              color: secondary,
                            ),
                            Flexible(child: Text(_yearLabel, style: detail)),
                          ],
                        ),
                      if (narrow)
                        Padding(
                          padding: const EdgeInsets.only(top: AppDimens.space4),
                          child: _semesterChip(theme),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Divider(height: 1, thickness: 1, color: theme.dividerColor),

          // ── Attendance | target ──────────────────────────────
          // Two halves around a fixed-height rule: _targetBar measures its
          // width, so this can't use IntrinsicHeight.
          Padding(
            padding: const EdgeInsets.all(AppDimens.space16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Overall Attendance', style: detail),
                      ),
                      const SizedBox(height: AppDimens.space4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${overallAttendance.toStringAsFixed(1)}%',
                          style: theme.textTheme.displaySmall?.copyWith(
                            color: statusColor,
                            height: 1.15,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 1,
                  height: 52,
                  margin: const EdgeInsets.symmetric(
                    horizontal: AppDimens.space16,
                  ),
                  color: theme.dividerColor,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Target: ${_requiredTarget.toStringAsFixed(0)}%',
                        style: detail,
                      ),
                      const SizedBox(height: AppDimens.space4),
                      Row(
                        spacing: AppDimens.space4,
                        children: [
                          Icon(
                            isAbove
                                ? Icons.trending_up_rounded
                                : Icons.trending_down_rounded,
                            size: 16,
                            color: statusColor,
                          ),
                          Flexible(
                            child: Text(
                              isAbove ? 'Above Target' : 'Below Target',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: detail?.copyWith(
                                color: statusColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppDimens.space6),
                      _targetBar(theme, statusColor),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Outlined chip: grad-cap + `Sem N` + chevron, all in primary. Opens the
  /// semester picker; the chevron rotates 180° while it is open.
  Widget _semesterChip(ThemeData theme) {
    final primary = theme.colorScheme.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppDimens.radiusPill),
        onTap: _showSemesterPicker,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: Glass.tinted(primary, radius: AppDimens.radiusPill),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.school_rounded, size: 16, color: primary),
              const SizedBox(width: 6),
              Text(
                collegeType == 'junior' ? term : 'Sem $semester',
                style: TextStyle(
                  color: primary,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: _semesterPickerOpen ? 0.5 : 0.0,
                duration: AppMotion.standard,
                curve: AppMotion.morph,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Horizontal progress bar with a vertical tick at the target.
  Widget _targetBar(ThemeData theme, Color statusColor) {
    final double value = (overallAttendance / 100).clamp(0.0, 1.0);
    final double target = (_requiredTarget / 100).clamp(0.0, 1.0);
    return ExcludeSemantics(
      child: SizedBox(
        height: 12,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final double w = constraints.maxWidth;
            Widget bar(double width, Color color) => Positioned(
              left: 0,
              top: 2,
              bottom: 2,
              width: width,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            );
            return Stack(
              children: [
                bar(w, theme.dividerColor),
                bar(w * value, statusColor),
                Positioned(
                  left: (w * target).clamp(0.0, w - 2),
                  top: 0,
                  bottom: 0,
                  width: 2,
                  child: ColoredBox(color: theme.colorScheme.onSurface),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _themeToggleTile() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return _ProfileRow(
      icon: isDark ? Icons.dark_mode_rounded : Icons.wb_sunny_rounded,
      title: 'Dark mode',
      trailing: SmoothThemeSwitch(
        value: isDark,
        onChanged: (bool value) {
          themeProvider.setThemeMode(value ? ThemeMode.dark : ThemeMode.light);
          SystemChrome.setSystemUIOverlayStyle(
            value
                ? SystemUiOverlayStyle.light.copyWith(
                    statusBarColor: Colors.transparent,
                    systemNavigationBarColor: Colors.black,
                  )
                : SystemUiOverlayStyle.dark.copyWith(
                    statusBarColor: Colors.transparent,
                    systemNavigationBarColor: Colors.white,
                  ),
          );
          setState(() {});
        },
      ),
    );
  }

  /// Turns every vibration in the app on or off. See [Haptics].
  Widget _hapticsToggleTile() {
    final on = Haptics.enabled;
    final row = _ProfileRow(
      icon: on ? Icons.vibration_rounded : Icons.mobile_off_rounded,
      title: 'Vibration',
      subtitle: 'A small buzz when you tap things',
      trailing: SmoothThemeSwitch(
        value: on,
        crossfadeTheme: false,
        onChanged: (value) {
          unawaited(Haptics.setEnabled(value));
          setState(() {});
        },
      ),
    );
    return Column(
      children: [
        row,
        AnimatedSize(
          duration: AppMotion.duration(context, AppMotion.standard),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: on
              ? _StrengthPicker(
                  value: Haptics.strength,
                  onChanged: (value) {
                    unawaited(Haptics.setStrength(value));
                    setState(() {});
                  },
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// Rows that belong together, in one card under a plain heading.
class _ProfileSection extends StatelessWidget {
  const _ProfileSection({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title case final title?)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, AppDimens.space8),
            child: Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
          ),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (index, child) in children.indexed) ...[
                // Starts where the text does, so the icons read as one column.
                if (index > 0) const Divider(height: 1, indent: 56),
                child,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One thing you can do, and what it is for.
class _ProfileRow extends StatelessWidget {
  const _ProfileRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.opensPage = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// Replaces the arrow, for rows that switch something in place.
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;

  /// Whether the tap opens a page that should grow out of this row.
  final bool opensPage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = danger ? context.appColors.onDangerContainer : null;
    final row = ListTile(
      minTileHeight: 60,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space16,
        vertical: AppDimens.space2,
      ),
      horizontalTitleGap: AppDimens.space16,
      minLeadingWidth: 24,
      leading: Icon(icon, color: ink ?? theme.colorScheme.primary),
      title: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(color: ink, fontSize: 15),
      ),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, style: theme.textTheme.bodySmall),
      trailing:
          trailing ??
          (danger
              ? null
              : Icon(
                  Icons.chevron_right_rounded,
                  color: theme.textTheme.bodySmall?.color,
                )),
    );
    if (onTap == null) return MergeSemantics(child: row);
    final tappable = Pressable(
      onTap: onTap,
      borderRadius: AppDimens.brMd,
      child: row,
    );
    if (!opensPage) return tappable;
    return ContainerTransformAnchor(
      // Carries the card's colour with it: the row alone is see-through, and
      // would close over the page background, then snap to the card's.
      child: Material(color: theme.cardTheme.color, child: tappable),
    );
  }
}

/// How firm the app's vibrations are. Each choice plays itself when tapped.
class _StrengthPicker extends StatelessWidget {
  const _StrengthPicker({required this.value, required this.onChanged});

  final HapticStrength value;
  final ValueChanged<HapticStrength> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // Lines up with the text of the row above.
      padding: const EdgeInsets.fromLTRB(56, 0, 16, 14),
      child: Row(
        spacing: AppDimens.space6,
        children: [
          for (final (strength, label) in const [
            (HapticStrength.light, 'Light'),
            (HapticStrength.normal, 'Normal'),
            (HapticStrength.strong, 'Strong'),
          ])
            Expanded(
              child: Semantics(
                button: true,
                selected: strength == value,
                child: Material(
                  color: strength == value
                      ? AppTheme.primaryBlue
                      : Glass.sunken(theme.brightness),
                  clipBehavior: Clip.antiAlias,
                  shape: GlassBorder(
                    borderRadius: AppDimens.brMd,
                    brightness: theme.brightness,
                    rim: strength == value
                        ? GlassRim.accent
                        : GlassRim.surface,
                  ),
                  child: InkWell(
                    onTap: () => onChanged(strength),
                    child: SizedBox(
                      height: 44,
                      child: Center(
                        child: Text(
                          label,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: strength == value ? Colors.white : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
