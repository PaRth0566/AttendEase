import 'dart:async' show Timer, unawaited;
import 'dart:ui' show PointerDeviceKind;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart'
    show LiquidGlassShaders;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_options.dart';
import 'router/account_page_loader.dart'
    if (dart.library.js_interop) 'router/account_page_loader_web.dart'
    show loadAccountPages;
import 'router/app_router.dart';
import 'router/back_button.dart';
import 'screens/web/web_platform.dart';
import 'screens/web/web_pull_to_refresh.dart';
import 'screens/web/web_rendering.dart';
import 'screens/web/website_theme.dart';
import 'services/auth_service.dart';
import 'services/haptics.dart';
import 'services/sounds.dart';
import 'theme/app_theme.dart';
import 'theme/theme_provider.dart';
import 'services/play_update_service.dart';
import 'services/scheduled_fetch_service.dart';
import 'services/notification_service.dart';
import 'services/web_account_session.dart';
import 'services/web_report_store.dart';
import 'widgets/app_messenger.dart';
import 'widgets/clear_glass.dart';
import 'widgets/device_glass_scope.dart';
import 'widgets/glass_menu_picker.dart';
import 'widgets/incoming_pdf_handler.dart';
import 'widgets/theme_crossfade.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // A part of a page that fails to draw is a blank grey box in a release build.
  // Say so instead, and leave the rest of the page usable.
  if (kReleaseMode) ErrorWidget.builder = (_) => const _BrokenPart();

  // Enable Path URL strategy to remove '#' from web routing
  usePathUrlStrategy();

  // Everything below this point decides how long the user stares at a blank
  // page before the first frame paints, so on web we do as little as possible
  // here and move the rest off the critical path.
  if (kIsWeb) {
    try {
      await _startWebApp();
    } catch (error) {
      debugPrint('Web startup failed: ${error.runtimeType}');
      notifyWebBootFailed();
    }
    return;
  }

  // ☁️ INITIALIZE FIREBASE
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // The nightly SAP fetch runs off an Android alarm (NightlyFetch.kt); make
  // sure it's set if the student turned it on. Non-fatal: the app works
  // without it.
  unawaited(ScheduledFetchService.ensureScheduled());
  unawaited(NotificationService.listenForTaps(() => AppRouter.router.go('/app/dashboard')));

  // Pre-warm the liquid-glass shaders used by the bottom nav bar. Without
  // this the bar flashes white the first time it paints. Non-fatal: if the
  // renderer can't compile them the widgets fall back to a plainer blur, so a
  // failure here must not stop the app from starting.
  try {
    await LiquidGlassWidgets.initialize();
    await ClearGlass.load();
    await GlassMenuPicker.load();
    await LiquidGlassShaders.ensureLoaded();
  } catch (error) {
    debugPrint('Liquid glass shader warm-up skipped: $error');
  }

  // Read the saved theme mode BEFORE the app starts!
  // Defaults to 'system' if the user has never changed it.
  final prefs = await SharedPreferences.getInstance();
  final savedMode = prefs.getString('themeMode');
  themeProvider.initializeTheme(savedMode);
  Haptics.initialize(prefs);
  Sounds.initialize(prefs);
  final androidVersion = await DeviceGlassScope.readAndroidVersion();

  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]).then((_) {
    runApp(
      LiquidGlassWidgets.wrap(
        child: DeviceGlassScope(
          androidVersion: androidVersion,
          child: const AttendEaseApp(),
        ),
      ),
    );
  });
}

Future<void> _startWebApp() async {
  markWebStartup('dart-start');
  final path = Uri.base.path;
  final public = path == '/web' ||
      path.startsWith('/web/') ||
      const {'/faq', '/questions', '/terms', '/terms-and-conditions'}.contains(path) ||
      (path == '/' && !await AuthService.hasLocalAccount());

  if (!public) {
    // Share the router's in-flight request. Explicit account routes can
    // download their deferred screens while the local report is decoded.
    loadAccountPages().ignore();
    unawaited(_watchWebAccount());
  }

  // Both restores share the same cached preferences instance. Neither may
  // finish after routing: the initial theme and report redirect depend on them.
  await Future.wait([_restoreWebTheme(), _restoreWebReport()]);
  AppRouter.deferWebFirstFrame();
  markWebStartup('run-app');
  runApp(const AttendEaseApp());
  await _waitForWebPaint();
  notifyWebViewReady();

  if (public) {
    // An explicit account action still accesses WebAccountSession.ready
    // immediately, even during this delay.
    await Future<void>.delayed(const Duration(milliseconds: 750));
  }
  WebAccountSession.finishStartup();
  if (public) unawaited(_watchWebAccount());
}

Future<void> _watchWebAccount() async {
  markWebStartup('session-start');
  await AppRouter.watchWebSession();
  markWebStartup('session-settled');
}

Future<void> _restoreWebTheme() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    themeProvider.initializeTheme(prefs.getString('themeMode'));
  } catch (error) {
    debugPrint('Theme restore skipped: ${error.runtimeType}');
  }
  markWebStartup('theme-settled');
}

Future<void> _restoreWebReport() async {
  markWebStartup('report-start');
  await WebReportStore.instance.load(refresh: false);
  markWebStartup('report-settled');
}

Future<void> _waitForWebPaint() async {
  final binding = WidgetsBinding.instance;
  Timer? probe;
  void afterFrame(Duration _) {
    if (binding.firstFrameRasterized) return;
    if (!binding.sendFramesToEngine) {
      // The router is still resolving. Observe the next real frame without
      // scheduling any builds while auth or storage is pending.
      binding.addPostFrameCallback(afterFrame);
      return;
    }
    markWebStartup('frame-submitted');
    // The web engine batches raster timings for 100 ms. A static page needs
    // another frame to flush that batch, even if nothing animates.
    probe = Timer.periodic(const Duration(milliseconds: 110), (_) {
      if (binding.framesEnabled && !binding.hasScheduledFrame) {
        binding.scheduleFrame();
      }
    });
  }

  binding.addPostFrameCallback(afterFrame);
  try {
    await binding.waitUntilFirstFrameRasterized;
  } finally {
    probe?.cancel();
  }
}

/// Stands in for a part of a page that could not be drawn. It may be anywhere,
/// so it brings its own direction and colours.
class _BrokenPart extends StatelessWidget {
  const _BrokenPart();

  @override
  Widget build(BuildContext context) => const Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: Padding(
        padding: EdgeInsets.all(12),
        child: Text(
          'This part could not be shown. Please go back and try again.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: AppTheme.fontFamily,
            fontSize: 13,
            color: Color(0xFF8A8F98),
            decoration: TextDecoration.none,
          ),
        ),
      ),
    ),
  );
}

class AttendEaseApp extends StatefulWidget {
  const AttendEaseApp({super.key});

  @override
  State<AttendEaseApp> createState() => _AttendEaseAppState();
}

class AppScrollBehavior extends MaterialScrollBehavior {
  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    // Hide scrollbars globally, especially useful for Web aesthetics
    return child;
  }

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.unknown,
  };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (!kIsWeb && getPlatform(context) == TargetPlatform.android) {
      return const ClampingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      );
    }
    return const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    );
  }

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    // Keep the Android viewport stationary when a drag hits either edge.
    if (!kIsWeb && getPlatform(context) == TargetPlatform.android) return child;
    return super.buildOverscrollIndicator(context, child, details);
  }
}

class _AttendEaseAppState extends State<AttendEaseApp>
    with WidgetsBindingObserver {
  final _routerConfig = withAppBackButton(
    AppRouter.router,
    AppRouter.rootNavigatorKey,
  );
  bool _startupFlowRan = false;
  VoidCallback? _stopWatchingDocumentTheme;

  void _syncDocumentTheme() => setWebDocumentMode(themeProvider.themeMode.name);

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      themeProvider.addListener(_syncDocumentTheme);
      _stopWatchingDocumentTheme = watchWebDocumentMode((name) {
        final mode = switch (name) {
          'dark' => ThemeMode.dark,
          'light' => ThemeMode.light,
          _ => ThemeMode.system,
        };
        if (themeProvider.themeMode != mode) themeProvider.setThemeMode(mode);
      });
      _syncDocumentTheme();
    }
    // Listen for OS-level brightness changes so ThemeMode.system reacts live
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _runUpdateStartupFlow(),
    );
  }

  Future<void> _runUpdateStartupFlow() async {
    if (kIsWeb || _startupFlowRan) return;
    _startupFlowRan = true;
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    // Ask Google Play whether a newer build is on the user's track and, if so,
    // download it flexibly in the background then prompt to restart. No-op on
    // non-Play builds; every failure is swallowed inside the service.
    await PlayUpdateService.instance.checkAndStartFlexibleUpdate();
  }

  @override
  void dispose() {
    if (kIsWeb) themeProvider.removeListener(_syncDocumentTheme);
    _stopWatchingDocumentTheme?.call();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Called by Flutter whenever the platform brightness changes (e.g. the user
  /// switches between light and dark mode in their OS settings).
  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    // Delegates to ThemeProvider which only fires if we're in system mode.
    themeProvider.onPlatformBrightnessChanged();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeProvider,
      builder: (context, child) {
        return MaterialApp.router(
          debugShowCheckedModeBanner: false,
          title: 'AttendEase',
          scrollBehavior: AppScrollBehavior(),

          // DYNAMIC THEME IMPLEMENTATION
          themeAnimationDuration: Duration.zero,
          themeMode: themeProvider.themeMode,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,

          routerConfig: _routerConfig,
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            final overlayTheme = AppTheme.withResponsiveOverlays(
              Theme.of(context),
              mq.size.width,
            );
            final scale = mq.textScaler.scale(1.0);
            // The app's layouts are dense — subject names, the profile hero and
            // the dashboard cards all pack text into fixed-width rows — so a
            // large system font setting was the single biggest source of
            // truncated names and overflow ribbons on other people's phones.
            //
            // 1.15 is the ceiling those layouts hold at with every name still
            // fully readable; past that Android's own "Font size"/"Display
            // size" sliders start eating the content instead of enlarging it.
            // The 0.9 floor keeps a shrunk system setting legible.
            //
            // Narrow phones get a tighter ceiling still: the same 1.15 that is
            // comfortable at 400dp starts clipping at 360dp, where there is
            // simply less width for a scaled-up subject name to live in.
            const double minScale = 0.9;
            final double maxScale = mq.size.width < 360
                ? 1.0
                : (mq.size.width < 400 ? 1.1 : 1.15);
            // Only clamp when the system scale is outside our comfort range;
            // calling clamp with equal min/max triggers an assertion in some
            // Flutter versions.
            final needsClamp = scale < minScale || scale > maxScale;
            final effective = needsClamp
                ? TextScaler.linear(scale.clamp(minScale, maxScale))
                : mq.textScaler;
            final content = kIsWeb
                ? WebPullToRefresh(
                    child: WebsiteTheme(router: AppRouter.router, child: child!),
                  )
                : child!;
            return MediaQuery(
              data: mq.copyWith(textScaler: effective),
              // Wraps the whole app so a Dark Mode toggle reads as one unified
              // crossfade (background, text, icons, cards, glass nav bar all on
              // the same timeline) instead of half the UI snapping at the theme
              // lerp midpoint. Triggered via ThemeCrossfade.of(context) — see
              // the Profile screen's Dark Mode switch.
              //
              // The incoming-PDF handler sits outside that crossfade and renders
              // its child untouched. It lives here, above the router's pages,
              // because a report opened from Android's "Open with" chooser can
              // arrive on any screen — or before there is one, on a cold start —
              // so nothing further down the tree is reliably alive to catch it.
              child: Theme(
                data: overlayTheme,
                child: AppMessenger(
                  child: kIsWeb
                      ? WebRendering(child: ThemeCrossfade(child: content))
                      : IncomingPdfHandler(
                          child: ThemeCrossfade(child: content),
                        ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
