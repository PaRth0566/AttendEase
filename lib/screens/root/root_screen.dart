import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';

import '../../services/app_refresh_bus.dart';
import '../../services/attendance_report_sync_service.dart';
import '../../services/auto_refresh_service.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/scheduled_fetch_service.dart';
import '../../services/haptics.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_motion.dart';
import '../../theme/glass_nav_theme.dart';
import '../../widgets/animated_nav_icons.dart';
import '../../widgets/app_tour.dart';
import '../../widgets/battery_notices.dart';
import '../calendar/calender_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../profile/profile_screen.dart';
import 'tab_page_state.dart';

class RootScreen extends StatefulWidget {
  final StatefulNavigationShell? navigationShell;
  const RootScreen({super.key, this.navigationShell});

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> with WidgetsBindingObserver {
  int _currentIndex = 0;

  /// Owns the physics of the sliding strip.
  late final PageController _pageController;

  /// Continuous page position: 0.0 Dashboard … 2.0 Profile. Single source of
  /// truth for both the strip and the pill, so they cannot drift apart.
  ///
  /// A [ValueNotifier] rather than a plain field so [_onPageScroll] can push a
  /// new position every frame *without* a `setState`: only the
  /// [ValueListenableBuilder] around the nav bar listens, so the pill tracks the
  /// slide while the actively-scrolling PageView, the GlassPage and the Scaffold
  /// are all left alone. Seeded because `PageController.page` is only readable
  /// after first layout and the pill needs a value on the very first build.
  final ValueNotifier<double> _pagePosition = ValueNotifier<double>(0);

  /// Handles onto the three live tab pages, so a tab change can ask the page it
  /// reveals to refresh itself instead of replacing it. See [_buildBody].
  final GlobalKey<TabPageState> _dashboardKey = GlobalKey<TabPageState>();
  final GlobalKey<TabPageState> _calendarKey = GlobalKey<TabPageState>();
  final GlobalKey<TabPageState> _profileKey = GlobalKey<TabPageState>();

  /// Defers the revealed page's data reload until the selection pill has landed.
  ///
  /// The reload itself is off the UI thread, but the `setState` that lands its
  /// results is not: on the dashboard it rebuilds every subject card at once,
  /// which is easily a dropped frame. Holding it until the pill is parked keeps
  /// that cost out of the one window where a dropped frame is visible as a
  /// stutter in the slide.
  Timer? _reloadTimer;

  /// [GlassTabBar]'s pill travels on a 350 ms spring; this clears its tail.
  static const Duration _pillSettleDelay = Duration(milliseconds: 420);

  /// Incremented every time a tab becomes the arrived one, and again when the
  /// arrived tab is re-tapped. Handed to the nav icons, which play any epoch
  /// they have not yet played — the mechanism that survives the package tearing
  /// a filled icon down and rebuilding it mid-travel. 0 means "no navigation
  /// yet", so the cold-start tab stays quiet. See `animated_nav_icons.dart`.
  int _iconEpoch = 0;

  /// Which tab's icon is playing. Tracks [_currentIndex], and like it never
  /// takes the value of a page merely crossed on the way to somewhere else.
  ///
  /// `PageView.onPageChanged` fires for *every* page the strip crosses, so
  /// tapping Profile from Dashboard reports Calendar on the way. [_onPageSettled]
  /// drops those crossings, so neither this nor [_currentIndex] ever lands on a
  /// tab the user did not ask for — which is what "a different tab's icon
  /// animates, and I have to tap twice" was.
  int _iconIndex = 0;

  /// Stable identities for the six icon copies this bar renders.
  ///
  /// The bar swaps its whole render tree when `maskingQuality` flips from
  /// `.off` back to `.high` at the end of a trip, which rebuilds the icons
  /// under different parents. Without these keys that rebuild restarted the
  /// arrival animation it landed in the middle of, so a trip long enough to
  /// still be travelling — Dashboard→Profile most visibly — played its icon
  /// twice. See `NavIconKeys`.
  final NavIconKeys _iconKeys = NavIconKeys();

  /// Where a tap or a router change is heading, so [_onPageSettled] can tell
  /// the destination from the pages crossed to reach it. Null during a drag,
  /// where every settle is a real destination.
  int? _navTarget;

  // ── App-wide guided tour ────────────────────────────────────────────────
  // One controller drives the whole walkthrough; [AppTour] holds the per-step
  // keys and the themed wrapper. The tour runs in segments, one per tab, and
  // this screen switches tabs between them (showcaseview can only highlight
  // widgets that are mounted and on-screen).
  late final ShowcaseView _tour;
  int _tourSegment = -1; // -1 = idle, else index into AppTour.segments.
  int _tourFirstStep = 0;
  bool _tourRewinding = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.navigationShell?.currentIndex ?? 0;
    _iconIndex = _currentIndex;
    _pagePosition.value = _currentIndex.toDouble();
    _pageController = PageController(initialPage: _currentIndex);
    _pageController.addListener(_onPageScroll);
    WidgetsBinding.instance.addObserver(this);
    AppRefreshBus.instance.addListener(_reloadAllPages);
    _tour = ShowcaseView.register(
      enableAutoScroll: true, // Profile's targets sit below the fold.
      skipIfTargetNotPresent: true, // Never hard-fail on a missing target.
      // The tour bubble fades in on its own; the library's bob and scale-in
      // would also throw off the bubble's pointer, which is aimed from where
      // the bubble lands.
      disableMovingAnimation: true,
      disableScaleAnimation: true,
      // Profile's steps scroll their target into view; at the default 300 ms
      // that snapped. Matched to the spotlight's glide instead.
      scrollDuration: AppTour.glideDuration,
      // Tells the tour's spotlight which target to glide to.
      onStart: (_, key) => AppTour.instance.active.value = key,
      onFinish: () {
        AppTour.instance.active.value = null;
        _onTourSegmentFinished();
      },
      // Skip lives in the tour bubble; it dismisses, which ends the tour.
      onDismiss: (_) {
        AppTour.instance.active.value = null;
        if (!_tourRewinding) _finishTour(markSeen: true);
      },
    );
    AppTour.instance.addListener(_startTour);
    AppTour.instance.onBack = _backTour;
    // Past the launch frames and the dashboard's first-open progress sweeps
    // (600 ms), so building the other two tabs lands on a still screen.
    _prebuildTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && !_prebuildPages) setState(() => _prebuildPages = true);
    });
    // The router restores missing account data before this screen opens.
    if (kIsWeb) unawaited(_performSilentSync());
    // First-run: play the tour once after setup, on mobile. (Web users land in
    // a desktop viewport where the SAP steps don't apply; they can still replay
    // it from Profile.)
    if (!kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        // First open: the one-time battery pop-up comes before the tour, so
        // the two never sit on top of each other.
        await BatteryPrompt.maybeShow(context);
        if (mounted && !await AppTour.seen()) {
          _startTour();
        } else {
          await _tellNightlyTimeMoved();
        }
      });
      // Opening the app refreshes attendance from SAP when it has gone stale
      // (see AutoRefreshService.refreshIfStale — it decides whether to run).
      unawaited(const AutoRefreshService().refreshIfStale());
    }
  }

  /// Once, for a student whose nightly fetch was moved off the 9:00 PM everyone
  /// used to share.
  Future<void> _tellNightlyTimeMoved() async {
    final time = await ScheduledFetchService.takeMovedTime();
    if (time == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 10),
        content: Text(
          'Your nightly fetch now runs at ${time.format(context)}, so everyone '
          'doesn\'t load the SVKM portal at once. Change it in Profile → '
          'Auto-Refresh from SAP.',
        ),
      ),
    );
  }

  /// Re-reads every mounted tab's data.
  ///
  /// Fires when something outside these pages rewrites the database — the
  /// dashboard's one-tap report sync is the case that matters, since an import
  /// replaces a whole semester and so moves the ground under all three tabs at
  /// once. Pages the [PageView] has not built yet are simply null and read the
  /// new data in their own `initState` when they are.
  void _reloadAllPages() {
    if (!mounted) return;
    for (int i = 0; i < 3; i++) {
      _pageState(i)?.reloadData();
    }
  }

  /// Mirrors the controller's continuous position into [_pagePosition] every
  /// frame of a drag or a tap-driven `animateToPage`.
  ///
  /// Deliberately *not* a `setState`: writing the [ValueNotifier] rebuilds only
  /// the [ValueListenableBuilder] wrapping the nav bar, so the pill tracks the
  /// slide frame-for-frame while the PageView keeps scrolling undisturbed. The
  /// old `setState` here rebuilt the whole screen — the actively-scrolling
  /// PageView included — every frame, and reconstructing a scrollable mid-scroll
  /// fights its own physics. That was the stutter, on both the swipe and the tap.
  void _onPageScroll() {
    final double? page = _pageController.page;
    if (page == null) return;
    _pagePosition.value = page;
  }

  @override
  void didUpdateWidget(RootScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // GoRouter can change the branch from outside (deep link, back button).
    final int? shellIndex = widget.navigationShell?.currentIndex;
    if (shellIndex == null || shellIndex == _currentIndex) return;
    // Unchanged means this rebuild isn't about the branch: a slide in progress
    // has moved [_currentIndex] on and tells the shell when it ends.
    if (shellIndex == oldWidget.navigationShell?.currentIndex) return;
    _currentIndex = shellIndex;
    _navTarget = shellIndex;
    // Only chase the shell when the strip is not already heading there — during
    // a drag-settle _onPageSettled has already called goBranch, and animating
    // again here would restart the motion the user just finished.
    if (_pageController.hasClients &&
        _pageController.page?.round() != shellIndex) {
      _pageController.animateToPage(
        shellIndex,
        duration: AppMotion.emphasized,
        curve: AppMotion.morph,
      );
    }
  }

  // ── Tour orchestration ──────────────────────────────────────────────────

  /// Plays the whole tour: a welcome card, then every segment from the first.
  /// No-op if already running.
  Future<void> _startTour() async {
    if (_tourSegment != -1) return;
    _tourSegment = 0; // Claim the tour now, so a second request can't start one.
    if (_currentIndex != 0) _onTabSelected(0);
    // The dimmed layer stays up from the welcome card to the finish card, so
    // the cut-out can glide between steps instead of the dim flashing on/off.
    AppTour.openSpotlight(context);
    final start = await AppTour.showCard(
      context,
      eyebrow: 'Quick tour · 30 sec',
      title: 'Welcome to AttendEase',
      body: 'A quick look at where everything lives. Tap anywhere to move on.',
      primaryLabel: 'Start tour',
      counter: '${AppTour.order.length} steps',
    );
    if (!mounted || _tourSegment == -1) return;
    if (!start) {
      _finishTour(markSeen: true);
      return;
    }
    _runTourSegment();
  }

  /// Switches to this segment's tab, waits for its first target to actually
  /// mount (the destination page builds lazily, and the dashboard may still be
  /// loading), then highlights the segment's targets in order.
  Future<void> _runTourSegment({int startAt = 0}) async {
    final segment = _tourSegment;
    final seg = AppTour.segments[segment];
    if (_currentIndex != seg.tab) _onTabSelected(seg.tab);
    // Let the slide settle before measuring/highlighting.
    await Future<void>.delayed(_pillSettleDelay);
    if (!mounted || _tourSegment != segment) return;
    final ready = await _waitForTarget(seg.keys[startAt]);
    if (!mounted || _tourSegment != segment) return;
    if (ready) {
      _tourFirstStep = startAt;
      _tour.startShowCase(seg.keys.sublist(startAt));
    } else {
      // Target never showed (shouldn't happen) — don't stall the tour.
      _onTourSegmentFinished();
    }
  }

  void _backTour() {
    final active = _tour.getActiveShowcaseKey;
    if (_tourSegment == -1 || active == null) return;
    final segments = AppTour.segments;
    final index = segments[_tourSegment].keys.indexOf(active);
    if (index < _tourFirstStep) return;
    if (index > _tourFirstStep) {
      _tour.previous();
      return;
    }
    if (index == 0 && _tourSegment == 0) return;

    // Restart from the previous key when it is outside the current showcase run.
    final previousSegment = index == 0 ? _tourSegment - 1 : _tourSegment;
    final previousStep = index == 0
        ? segments[previousSegment].keys.length - 1
        : index - 1;
    _tourRewinding = true;
    try {
      _tour.dismiss();
    } finally {
      _tourRewinding = false;
    }
    _tourSegment = previousSegment;
    _runTourSegment(startAt: previousStep);
  }

  /// Called by the controller when a segment's showcase finishes; advances to
  /// the next tab, or ends the tour after the last one.
  void _onTourSegmentFinished() {
    if (_tourSegment == -1) return;
    _tourSegment++;
    if (_tourSegment >= AppTour.segments.length) {
      _finishTour(markSeen: true, keepSpotlight: true);
      _showTourComplete();
    } else {
      _runTourSegment();
    }
  }

  /// The closing card, once the last step is done (not after Skip).
  Future<void> _showTourComplete() async {
    // Let the hop back to the Dashboard settle first.
    await Future<void>.delayed(_pillSettleDelay);
    if (!mounted || _tourSegment != -1) {
      AppTour.closeSpotlight();
      return;
    }
    await AppTour.showCard(
      context,
      eyebrow: 'Tour complete',
      title: 'You’re all set',
      body: 'Replay it anytime from Profile → Take a tour.',
      primaryLabel: 'Got it',
      counter: '${AppTour.order.length} of ${AppTour.order.length}',
      showSkip: false,
    );
    // Unless a replay already started a new tour on the same layer.
    if (_tourSegment == -1) AppTour.closeSpotlight();
  }

  /// [keepSpotlight] leaves the dimmed layer up for the finish card, which
  /// closes it itself.
  void _finishTour({required bool markSeen, bool keepSpotlight = false}) {
    _tourSegment = -1;
    AppTour.instance.active.value = null;
    if (!keepSpotlight) AppTour.closeSpotlight();
    if (markSeen) AppTour.markSeen();
    if (mounted && _currentIndex != 0) _onTabSelected(0);
  }

  /// Polls (bounded) until [key]'s showcase target is mounted and rendered.
  Future<bool> _waitForTarget(
    GlobalKey key, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (mounted && _tourSegment != -1 && DateTime.now().isBefore(deadline)) {
      if (_tour.isTargetRendered(key)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    return mounted && _tour.isTargetRendered(key);
  }

  @override
  void dispose() {
    AppRefreshBus.instance.removeListener(_reloadAllPages);
    AppTour.instance.removeListener(_startTour);
    if (AppTour.instance.onBack == _backTour) AppTour.instance.onBack = null;
    _tour.unregister();
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    _pagePosition.dispose();
    _reloadTimer?.cancel();
    _prebuildTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _performSilentBackup();
    } else if (state == AppLifecycleState.resumed) {
      _performSilentSync();
      if (!kIsWeb) unawaited(_resumeRefresh());
    }
  }

  /// Back in the foreground: first pick up anything the nightly fetch imported
  /// while the app was in the background (it runs in its own isolate, so this
  /// one's cached settings and screens don't know yet), then refresh if stale.
  Future<void> _resumeRefresh() async {
    final before = await AttendanceReportSyncService.lastUpdatedAt();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final after = await AttendanceReportSyncService.lastUpdatedAt();
    if (after != null && after != before) AppRefreshBus.instance.refreshAll();
    await const AutoRefreshService().refreshIfStale();
  }

  Future<void> _performSilentBackup() async {
    await CloudSyncService().backupDataToCloud();
    debugPrint('☁️ Silent Auto-Backup Completed on App Close!');
  }

  Future<void> _performSilentSync() async {
    debugPrint('☁️ App Resumed: Checking for cloud updates...');
    final result = await CloudSyncService().syncBidirectional();
    if (result == 'restored') {
      debugPrint('☁️ Data updated from cloud! Refreshing UI...');
      // Every page, not just the visible one — they are all mounted now, and a
      // restore can have moved data under any of them.
      _reloadAllPages();
    }
  }

  /// The three tab pages, created once and handed back on every rebuild.
  ///
  /// Flutter skips a subtree whose widget is the identical instance. Creating
  /// them inline instead rebuilt all three whole screens on every rebuild of
  /// this one, including the one that ends each slide. Theme and data changes
  /// still reach them: they come through inherited widgets and [reloadData].
  late final List<Widget> _pages = [for (int i = 0; i < 3; i++) _buildPage(i)];

  /// Build the page for the given index.
  ///
  /// Keyed by [GlobalKey] rather than the old `ValueKey('dashboard_$n')`: the
  /// pages are no longer replaced to refresh them, they are asked to reload in
  /// place, and the key is the handle that asking goes through.
  Widget _buildPage(int index) {
    switch (index) {
      case 1:
        return CalendarScreen(key: _calendarKey);
      case 2:
        return ProfileScreen(key: _profileKey);
      default:
        return DashboardScreen(key: _dashboardKey);
    }
  }

  /// The live state of the page at [index], or null before its first build.
  TabPageState? _pageState(int index) => switch (index) {
    1 => _calendarKey.currentState,
    2 => _profileKey.currentState,
    _ => _dashboardKey.currentState,
  };

  /// All three tabs, alive at once, with only the selected one painting.
  ///
  /// The body used to be a single `_buildPage(_currentIndex)`, so every tab
  /// change tore one screen out of the tree and built the other from scratch —
  /// `initState`, its database read, and the `setState` that rebuilds the whole
  /// page when that read lands. All of that fell inside the 350 ms the
  /// selection pill spends travelling, and it ate the window whole: recording
  /// the bar frame by frame, a Dashboard→Profile switch painted the pill at its
  /// origin, once about 5% along, and then already parked at its destination.
  /// Three positions is not a slide, which is exactly why it read as a jump.
  ///
  /// An [IndexedStack] costs a repaint and nothing else, so the spring gets
  /// every frame. It also drops the skeleton flash that used to greet you on
  /// every return to a tab, since the page you come back to is the one you
  /// left. Freshness is preserved by [_onTabSelected] instead — it asks the
  /// revealed page to reload once the pill has landed.
  ///
  /// [TickerMode] is what stops the hidden pages from costing anything:
  /// [IndexedStack] keeps its children mounted but does not silence their
  /// tickers, so without it the dashboard's progress sweeps would keep
  /// animating — and driving layout — from behind the calendar.
  ///
  /// This is a [PageView] spelled out by hand — same [PageController], same
  /// page physics, same "report the rounded page" rule for [_onPageSettled] —
  /// for one thing [PageView] does not expose: the viewport's cache extent.
  /// [PageView] only builds a page once it scrolls into view, so the first
  /// trip to Calendar or Profile built that whole screen (20–30 ms of UI
  /// thread on a Galaxy A35) inside the first frames of the slide, which at
  /// 120 Hz is three or four dropped frames. [_prebuildPages] widens the cache
  /// to cover every tab once the app has settled, so each page is built while
  /// nothing on screen is moving, and every later slide only has to paint.
  Widget _buildBody() {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth != 0) return false;
        if (notification is ScrollEndNotification) _onSlideEnded();
        if (notification is! ScrollUpdateNotification) return false;
        final ScrollMetrics metrics = notification.metrics;
        if (metrics is! PageMetrics) return false;
        final int page = metrics.page!.round();
        if (page != _lastReportedPage) {
          _lastReportedPage = page;
          _onPageSettled(page);
        }
        return false;
      },
      child: CustomScrollView(
        controller: _pageController,
        scrollDirection: Axis.horizontal,
        // Snaps to whole pages, so a half-drag never leaves the strip parked
        // between two screens.
        physics: const PageScrollPhysics(parent: ClampingScrollPhysics()),
        // Two viewports either side reaches every tab from any tab.
        cacheExtent: _prebuildPages ? MediaQuery.sizeOf(context).width * 2 : 0,
        slivers: [
          SliverFillViewport(
            delegate: SliverChildBuilderDelegate(
              (context, i) => TickerMode(
                // Compare against the arrived index, not the live position:
                // during a drag both neighbours must keep painting, and only
                // the one you land on should resume its tickers.
                enabled: _arrivedIndex == i,
                child: _pages[i],
              ),
              childCount: 3,
            ),
          ),
        ],
      ),
    );
  }

  /// The last page reported to [_onPageSettled], as [PageView] tracks it.
  late int _lastReportedPage = _currentIndex;

  /// Whether the viewport caches every tab (see [_buildBody]). Off for the
  /// first frames so launch only pays for the tab it opens on.
  bool _prebuildPages = false;
  Timer? _prebuildTimer;

  /// The tab the strip last came to rest on. Trails [_currentIndex], which
  /// moves as a slide passes the half-way point.
  late int _arrivedIndex = _currentIndex;

  /// Fires when a slide passes the half-way point to a new page (drag or tap
  /// animation). Moves the bar's selection there and schedules the deferred
  /// reload; the heavier arrival work waits for [_onSlideEnded].
  ///
  /// `PageView.onPageChanged` fires for *every* page the strip crosses, so a far
  /// tap (Dashboard→Profile) reports the crossed Calendar page mid-flight. Doing
  /// the full arrival work for that crossing — a `setState` that rebuilds the
  /// PageView while `animateToPage` is still animating it, plus a GoRouter
  /// `goBranch` that swaps the shell's active branch — lands two heavy jobs in
  /// the middle of the slide and is exactly why a far tap stuttered while an
  /// adjacent one did not. A crossing is therefore skipped here entirely: the
  /// pill is already tracking the physical position through [_pagePosition], and
  /// the index + icons are synced once, on the way into [_navTarget].
  void _onPageSettled(int index) {
    if (index == _currentIndex) return;
    // Only the destination does arrival work. A page merely crossed on the way
    // to [_navTarget] gets nothing here — no rebuild, no branch switch — so the
    // slide runs uninterrupted. The pill still sweeps the full distance because
    // it follows the continuous [_pagePosition], not this discrete callback.
    final bool isCrossing = _navTarget != null && _navTarget != index;
    if (isCrossing) return;
    // No target means the strip was swiped here; a tap already had its haptic.
    if (_navTarget == null) Haptics.selection();
    // No setState: only the bar reads these, and the scroll update that led
    // here has already marked it to rebuild through [_pagePosition]. A setState
    // would rebuild the Scaffold and the PageView mid-slide for nothing.
    _currentIndex = index;
    _iconIndex = index;
    _iconEpoch++;
    _navTarget = null;
    _reloadTimer?.cancel();
    _reloadTimer = Timer(_pillSettleDelay, () {
      if (mounted) _pageState(index)?.reloadData();
    });
  }

  /// Fires once the strip is at rest. Hands the tickers to the page on screen
  /// and tells GoRouter, whose branch switch rebuilds this whole screen: at
  /// 120 Hz that cost several frames when it landed in the middle of the slide.
  void _onSlideEnded() {
    // Whatever the strip was heading for, it has stopped. A target left over
    // from a branch change outside this screen, or from a tap the user grabbed
    // mid-flight, would make the next swipe look like a page being crossed.
    _navTarget = null;
    final int? landed = _pageController.page?.round();
    if (landed != null) _onPageSettled(landed);
    if (_arrivedIndex == _currentIndex) return;
    setState(() => _arrivedIndex = _currentIndex);
    final StatefulNavigationShell? shell = widget.navigationShell;
    if (shell != null && shell.currentIndex != _currentIndex) {
      shell.goBranch(_currentIndex);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Brightness brightness = theme.brightness;
    // The bar's glass is translucent by design, and on web the glass shader is
    // dropped — so a light-theme web build seats the bar on an opaque white
    // capsule (see `opaqueWebBar` below). Over that capsule the shared
    // material's wide bevel band paints as a grey ring just inside the
    // capsule's edge, so the light-web build takes a hairline-rim variant of
    // the same material. App builds and the web dark theme keep the shared one.
    final bool opaqueWebBar = kIsWeb && brightness == Brightness.light;
    final glassSettings = opaqueWebBar
        ? GlassNavTheme.webLightSettings()
        : GlassNavTheme.settings(brightness);
    final Color unselectedContent = GlassNavTheme.unselectedContent(brightness);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        // 1. Try to pop any sub-screens pushed via Navigator.push (e.g., from Profile)
        final bool handledLocally = await Navigator.maybePop(context);
        if (handledLocally || !context.mounted) return;

        // 2. If no sub-screens, handle internal GoRouter history or home redirect
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/web/home');
        }
      },
      // [GlassNavTheme]'s material, carried on the package's documented page
      // root rather than a bare `AdaptiveLiquidGlassLayer`.
      //
      // The layer renders, but it is *only* the renderer — it carries no
      // `LiquidGlassScope`, so `GlassBackgroundSource` has no capture key to
      // find and colour absorption is off entirely. `GlassPage` supplies that
      // scope and forwards `settings` to the same layer underneath, so the
      // glass stays the tuned one below while the sampling path is wired.
      child: GlassPage(
        settings: glassSettings,
        child: Scaffold(
          // The glass has to have something to refract. With the default
          // (extendBody: false) the Scaffold reserves the bar's height and the
          // only thing behind it is the flat scaffold background, which makes
          // the effect invisible. Content now scrolls underneath instead.
          extendBody: true,
          // Tabs swap with no transition at all.
          //
          // A cross-fade here has to hold both screens laid out at once, and
          // mid-fade the two AppBars and both backgrounds composite over each
          // other — which is the part that reads as movement even after the
          // slide is gone. The pill is already animating during the same
          // window and is the better carrier of the change; the page under it
          // just needs to be there.
          body: _buildBody(),
          // The bar is [GlassNavTheme]'s — its proportions, its material, its
          // per-theme content colours. The *pill* is the package's, left as the
          // upstream demo renders it.
          // Only this subtree listens to the per-frame page position, so the
          // slide never rebuilds the PageView above it. Everything else here
          // (selected index, icon epoch) changes only on settle, when the outer
          // setState rebuilds this builder with fresh values anyway.
          bottomNavigationBar: ValueListenableBuilder<double>(
            valueListenable: _pagePosition,
            builder: (context, pagePosition, _) {
              // Distance to the nearest whole tab: 0 when parked, up to 0.5
              // mid-slide. Drives the masking-quality swap below.
              final double offTab =
                  (pagePosition - pagePosition.roundToDouble()).abs();
              // Clearance for the Android 3-button system navigation bar.
              //
              // The app renders edge-to-edge, so on a device with a
              // transparent system bar the window extends *behind* the
              // buttons and this Scaffold's bottom edge is the physical
              // screen edge. GlassTabBar's own `verticalPadding`
              // ([GlassNavTheme.verticalInset]) is a fixed design margin
              // measured from that edge, so the capsule was painted inside
              // the system bar's band — back arrow over DASHBOARD, home over
              // CALENDAR, recents over PROFILE.
              //
              // `viewPadding`, not `padding`: `padding` is *consumed* by
              // ancestor SafeAreas and by the keyboard, so it can read 0 here
              // even though the hardware inset is real, and it collapses when
              // the keyboard is open. `viewPadding` is the raw inset the OS
              // reports and no ancestor can eat it — it is the only value that
              // means "how much of my window the system bar covers".
              //
              // It is 0 on gesture-navigation and opaque-bar devices (there
              // the OS shrinks the window itself), so this Padding is a no-op
              // and the layout there is byte-for-byte what it is today.
              // Wrapping the bar rather than shrinking its internal
              // `verticalPadding` keeps the capsule's height, radius, glass
              // and horizontal insets untouched, and moves the hit region
              // along with the paint — taps at the capsule's bottom edge
              // still land on the nav item.
              final double systemNavInset = MediaQuery.viewPaddingOf(
                context,
              ).bottom;
              // The bar's glass is translucent by design, and on web the glass
              // shader is dropped — so a light-theme web build shows the page
              // straight through the bar (bug item 5) and, being additive-white
              // over a light page, the pill and labels lose their contrast. The
              // fix is an opaque, shape-matched white pad *behind* the glass, so
              // the same tuned glass composites over white instead of over live
              // page content. It is light-web-only: the package's own backer
              // (`LiquidGlassSettings.backerColor`) is skipped on the grouped
              // path the bar uses, so the pad is placed here at the point of
              // use rather than in the shared settings.
              //
              // App builds and the web dark theme are untouched: there the glass
              // shader runs (app) or the dark bar earns its edge off a dark page
              // (web dark), so no pad is inserted and the subtree is unchanged.
              // `opaqueWebBar` is computed once in `build`, above, because the
              // bar's material is chosen from it too.
              final GlassTabBar tabBar = GlassTabBar.bottom(
                selectedIndex: _currentIndex,
                // Maps page position 0…2 onto the pill's alignment space -1…1 —
                // same mapping as computeAlignment, on a continuous position.
                // (pos / (count - 1)) * 2 - 1; 2 is hard-coded to match the three
                // hard-coded tabs below.
                alignmentOverride: (pagePosition / 2).clamp(0.0, 1.0) * 2 - 1,
                onTabSelected: (index) {
                  Haptics.selection();
                  _onTabSelected(index);
                },
                settings: glassSettings,

                // Proportions — a floating object, not a full-width toolbar.
                barHeight: GlassNavTheme.barHeight,
                barBorderRadius: GlassNavTheme.barRadius,
                horizontalPadding: GlassNavTheme.horizontalInset,
                verticalPadding: GlassNavTheme.verticalInset,
                iconSize: GlassNavTheme.iconSize,
                iconLabelSpacing: 3,

                // ── The pill: the demo's look, this app's motion ──────────
                //
                // Look is upstream's. `indicatorSettings` is gone — that was the
                // blur-0 / index-1.0 material that made the pill a flat tinted
                // chip instead of a glass lens — so the pill takes the package's
                // own material, tinted and masked exactly as the demo does it.
                // `indicatorBorderRadius` and `indicatorExpansion` are unset for
                // the same reason: the demo sets neither, and both were hand-fitted
                // off [GlassNavTheme.barRadius].
                // Neutral frosted chip rather than a blue tint; the selected
                // icon/label colours below are untouched.
                //
                // The tint has to invert with the theme, because the pill is a step
                // in brightness away from the bar and the bar's glass sits at
                // opposite ends in the two themes. White at 0.12 is a visible lift
                // on dark glass; light mode steps *up* toward a blue-tinted fill
                // instead of down toward black.
                //
                // Light mode used to darken here — `Color(0xFF1F2126)` at low alpha
                // — on the theory that a light bar needs a dark pill to be found.
                // On Impeller that composites through the glass to a faint grey; on
                // web, where the glass shader is dropped, the same near-black tint
                // painted straight through as an opaque black slab over the icon and
                // label, animating from black→grey→light as its alpha rose across a
                // trip. A constant, opaque, blue-tinted fill resolved from the brand
                // (`#DBEAFE`, primary at ~12% over white) can never resolve dark, and
                // does not animate its alpha. The selected icon/label below stay the
                // brand blue and read cleanly on it (≈4.7:1 and up).
                indicatorColor: brightness == Brightness.dark
                    ? Colors.white.withValues(alpha: 0.12)
                    : GlassNavTheme.lightIndicatorFill,

                // The *travelling* pill, light mode only.
                //
                // `indicatorColor` above is only the resting chip. The moment the
                // pill starts moving it cross-fades to the package's glass lens,
                // whose default material is a near-transparent white — a lift, on a
                // bar that is already the brightest thing on a light screen. That
                // is the pill going faint mid-trip: not the chip's colour, the
                // lens's. Light mode swaps in a flat chip that matches the resting
                // one, so the cross-fade has nothing to give away.
                //
                // Dark mode passes null and keeps the package lens untouched — the
                // default lift works there precisely because the bar is dark.
                indicatorSettings: brightness == Brightness.dark
                    ? null
                    : GlassNavTheme.travellingPill(brightness),
                // High-quality masking is the pill's most expensive frame by far:
                // it clips two full-bar-width icon layers through
                // `Clip.antiAliasWithSaveLayer` and rebuilds two jelly clip paths
                // *every frame* the pill moves — the costliest raster op Flutter
                // has, on the Impeller path. None of it is visible mid-slide: the
                // "magic lens" reveal it buys only reads once the pill is parked
                // over an icon. So it runs at rest and drops to the clip-free
                // `.off` path the instant the pill is travelling.
                //
                // The swap is invisible because it happens at the extremes only.
                // `.off` parks the selected icon as a static overlay at the target
                // tab; `.high` reveals it through the moving lens. Those two
                // coincide exactly when the pill is over a tab, so restoring `.high`
                // within 0.02 of a whole tab (essentially parked) shows no jump.
                // `_pagePosition` is an exact integer at rest, so at rest this is
                // always `.high`.
                maskingQuality: offTab < 0.02
                    ? MaskingQuality.high
                    : MaskingQuality.off,

                // Motion is unchanged from what this app already had.
                //
                // The package layers three deformations on top of the glide — a
                // concave lens pinch, an icon scale-up, and a press bounce — and
                // with only three tabs the trip is short enough that they all fire
                // at once and read as the pill wobbling rather than moving. The
                // metaball blend that stretches it toward the bar's edges is the
                // fourth, and it costs a shared-layer composite every frame of the
                // move. All four stay neutralised, so the motion is one thing:
                // position.
                //
                // The one deformation kept is the jelly stretch, because it is the
                // only one that describes the travel rather than decorating it: the
                // pill elongates along its path and contracts on arrival, holding
                // its area throughout. Upstream has that backwards — it squashes
                // *along* the direction of motion, which took the pill to 0.6x
                // width on the Dashboard↔Profile trip and read as it receding
                // rather than accelerating. Fixed in the vendored copy of the
                // package; see third_party/liquid_glass_widgets/README.attendease.md.
                enableBlend: false,
                indicatorPinchStrength: 0,
                magnification: 1.0,
                pressScale: 1.0,

                // The tap glow, disabled on light web (bug item 4).
                //
                // Press feedback is a `GlassGlow` — an additive radial glare
                // that follows the pointer and clears on pointer-up/cancel.
                // On a touch web build there is no `PointerExit` to fall back
                // on, and a tap that ends without a clean up event leaves the
                // glare latched: the grey disc that stayed painted, off-centre,
                // after the finger lifted. `none` removes the glow sensor
                // entirely (`hasGlow` is false, so the wrapper is skipped), so
                // there is nothing left to latch; the pill already carries the
                // selection. App builds and web dark keep the full iOS-26
                // interaction — the latch was only ever the light-web case the
                // bug was filed against.
                interactionBehavior: opaqueWebBar
                    ? GlassInteractionBehavior.none
                    : GlassInteractionBehavior.full,

                // The pill keeps its resting chip for the whole gesture, on
                // light web only.
                //
                // The package paints the pill in two passes that trade places
                // on the jelly spring: the chip (`indicatorColor` above) while
                // it is parked, and a glass lens (`indicatorSettings`) while it
                // travels. Which one is on screen depends on how the pill was
                // moved — a page slide leaves the spring at rest and keeps the
                // chip, a drag *on the bar* raises it and hands over to the
                // lens. On Impeller the two match, so the swap is invisible.
                //
                // On web there is no glass shader, so the lens falls back to
                // painting a flat body of its own tint at full alpha: dragging
                // the pill along the bar turned it into an opaque light-blue
                // slab that covered its own icon and label, while the same pill
                // slid correctly when the *page* was swiped. That asymmetry is
                // the whole bug. Pinning the chip removes the second pass, so
                // both gestures render the one appearance that was already
                // right. Geometry is untouched — the pill still stretches and
                // travels on the same spring.
                staticIndicator: opaqueWebBar,

                selectedIconColor: GlassNavTheme.selectedIcon(brightness),
                selectedLabelColor: GlassNavTheme.selectedLabel(brightness),
                unselectedIconColor: unselectedContent,
                unselectedLabelColor: unselectedContent,
                labelFontSize: GlassNavTheme.labelSize,
                selectedLabelStyle: GlassNavTheme.labelStyle(selected: true),
                unselectedLabelStyle: GlassNavTheme.labelStyle(selected: false),

                // No glowColor on any tab. The package's default halo is 32px blur
                // at 0.6 opacity per tab, which is where the coloured haze across
                // the bar came from.
                //
                // One painter per tab in two variants — outline resting, solid
                // active — replacing the Material outlined/rounded pair. Mixing a
                // hand-drawn set with Material's would put two icon vocabularies in
                // one bar. See [_navIcon]: `filled` is the row, `active` is the
                // animation, and they are not the same axis.
                tabs: [
                  GlassTab(
                    icon: _navIcon(0, filled: false),
                    activeIcon: _navIcon(0, filled: true),
                    label: 'DASHBOARD',
                    semanticLabel: 'Dashboard',
                  ),
                  GlassTab(
                    icon: _navIcon(1, filled: false),
                    activeIcon: _navIcon(1, filled: true),
                    label: 'CALENDAR',
                    semanticLabel: 'Calendar',
                  ),
                  GlassTab(
                    icon: _navIcon(2, filled: false),
                    activeIcon: _navIcon(2, filled: true),
                    label: 'PROFILE',
                    semanticLabel: 'Profile',
                  ),
                ],
              );

              // The opaque white pad, light-web-only. A shape-matched
              // `#FFFFFF` fill clipped to the capsule, with a soft shadow and a
              // 1px hairline (`Color(0x14000000)`) so the seated bar reads as a
              // deliberate surface rather than bare see-through glass. It sits
              // *behind* the bar in a Stack, so the bar's tuned glass now
              // composites over solid white instead of over live page content.
              //
              // Inset to match the capsule: the bar's glass sits
              // [GlassNavTheme.horizontalInset] / [GlassNavTheme.verticalInset]
              // inside its own widget box (that is where `horizontalPadding` /
              // `verticalPadding` above place it), so a pad inset by the same
              // amounts lands exactly under the capsule and never pokes past its
              // rounded ends, at every width.
              final Widget barContent = opaqueWebBar
                  ? Stack(
                      children: <Widget>[
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: GlassNavTheme.horizontalInset,
                              vertical: GlassNavTheme.verticalInset,
                            ),
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(
                                    GlassNavTheme.barRadius,
                                  ),
                                  border: Border.all(
                                    color: const Color(0x14000000),
                                  ),
                                  boxShadow: const <BoxShadow>[
                                    BoxShadow(
                                      color: Color(0x1A000000),
                                      blurRadius: 18,
                                      offset: Offset(0, 6),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        tabBar,
                      ],
                    )
                  : tabBar;

              final Widget navBar = Padding(
                key: const Key('bottom_nav_bar'),
                padding: EdgeInsets.only(bottom: systemNavInset),
                // The tour target is a marker *inside* the padded bar, sized to
                // the capsule, not the bar's whole strip.
                //
                // The step used to wrap this Padding, so the spotlight — and the
                // tooltip pinned above it — measured the strip: the capsule's own
                // [GlassNavTheme.verticalInset] of empty space above it, plus the
                // system nav inset below. On gesture navigation that bottom inset
                // is ~0, which put the entire error on the top edge: the cutout
                // reached above the pill and the card floated a full inset higher
                // than the bar it describes. The marker below is placed exactly
                // where the glass paints, so the arrow lands
                // [Showcase.targetTooltipGap] above the capsule itself.
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    barContent,
                    Positioned(
                      top: GlassNavTheme.verticalInset,
                      left: GlassNavTheme.horizontalInset,
                      right: GlassNavTheme.horizontalInset,
                      height: GlassNavTheme.barHeight,
                      child: AppTour.step(
                        context,
                        key: AppTour.navBar,
                        targetRadius: GlassNavTheme.barHeight / 2,
                        above: true,
                        title: 'Move around the app',
                        description:
                            'Switch between your Dashboard, Calendar and Profile here.',
                        child: IgnorePointer(
                          child: SizedBox(
                            key: AppTour.navBarTarget,
                            width: double.infinity,
                            height: GlassNavTheme.barHeight,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );

              // Cap the bar to the content column on a desktop browser.
              //
              // Every signed-in web user lands on `/app/*` — the mobile UI in a
              // desktop viewport — and `horizontalPadding` above is a fixed
              // design inset measured from the screen edges. At 1568px that
              // stretched the capsule nearly edge to edge and flung DASHBOARD
              // and PROFILE into opposite corners, while the screens inside it
              // stayed capped at 600/700. Matching [AppDimens.maxContentWide]
              // keeps the bar under the content it belongs to.
              //
              // `Align(heightFactor: 1)` rather than `Center`: Scaffold lays a
              // `bottomNavigationBar` out against a *bounded* full-height
              // constraint, so a bare Center would expand to the whole viewport
              // height, be reported as the bar's height, and leave the body no
              // room at all. heightFactor pins the height to the child's own
              // while the width still fills — and centres horizontally, which
              // is the only axis this needs to touch.
              //
              // Below the cap this is a no-op, so every phone layout is
              // unchanged.
              return Align(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppDimens.maxContentWide,
                  ),
                  child: navBar,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// The animated icon for [index], in its outline or [filled] variant.
  ///
  /// Two axes, and they are not the same thing:
  ///
  /// * [filled] is which of the bar's two rows this copy belongs to — outline
  ///   for `icon`, solid for `activeIcon`. The bar draws both rows in full and
  ///   clips the solid one to the travelling pill, so the fill arrives exactly
  ///   as the pill sweeps across, with no state of its own.
  /// * `active` is whether this tab is the current one, and it drives the
  ///   animation. It has to be passed in because neither row's icon can see it
  ///   — one row is drawn wholly unselected and the other wholly selected, so
  ///   no icon ever observes a change. Handing the same flag to both copies is
  ///   also what keeps them in step: they start on the same setState.
  ///
  /// This runs on every frame of a swipe, since [_onPageScroll] rebuilds for
  /// the pill. That costs a widget and nothing more: the icons restart only
  /// when `active` or the replay token actually changes.
  Widget _navIcon(int index, {required bool filled}) {
    final bool active = _iconIndex == index;
    switch (index) {
      case 1:
        return CalendarDaysIcon(
          filled: filled,
          active: active,
          epoch: _iconEpoch,
          keys: _iconKeys,
        );
      case 2:
        return AvatarLookingAroundIcon(
          filled: filled,
          active: active,
          epoch: _iconEpoch,
          keys: _iconKeys,
        );
      default:
        return DashboardMorphIcon(
          filled: filled,
          active: active,
          epoch: _iconEpoch,
          keys: _iconKeys,
        );
    }
  }

  void _onTabSelected(int index) {
    if (index == _currentIndex) {
      // Already here — there is no navigation to do, but the tap should still
      // get an answer, so bump the epoch to replay the icon.
      setState(() => _iconEpoch++);
      return;
    }
    // Claim the destination before the strip starts moving, so the pages it
    // crosses on the way are recognised as crossings rather than arrivals.
    _navTarget = index;
    // Not jumpToPage: animating is what makes a tap read as the same motion as
    // a drag. onPageChanged fires as it settles, so _onPageSettled does the
    // GoRouter + reload work for both paths. Under "remove animations",
    // AppMotion.duration collapses to zero, so tap-switching is instant.
    //
    // Duration scales with the distance so a far tap (Dashboard↔Profile, two
    // pages) does not cover twice the ground in the same time and whip past the
    // middle screen. Scaling is sub-linear — √distance, so a two-page trip runs
    // ~1.41× the one-page time rather than 2× — which holds the *feel* roughly
    // constant without letting the far trip drag. The now-cheap `.off` masking
    // during motion makes the extra frames essentially free.
    final int distance = (index - _currentIndex).abs();
    final Duration base = Duration(
      milliseconds: (AppMotion.emphasized.inMilliseconds * math.sqrt(distance))
          .round(),
    );
    _pageController.animateToPage(
      index,
      duration: AppMotion.duration(context, base),
      curve: AppMotion.morph,
    );
  }
}
