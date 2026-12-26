import 'dart:async' show unawaited;
import 'dart:ui' show PointerDeviceKind;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart'
    show LiquidGlassShaders;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_options.dart';
import 'router/app_router.dart';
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

  // Enable Path URL strategy to remove '#' from web routing
  usePathUrlStrategy();

  // Everything below this point decides how long the user stares at a blank
  // page before the first frame paints, so on web we do as little as possible
  // here and move the rest off the critical path.
  if (kIsWeb) {
    final path = Uri.base.path;
    final opensPublicWebsite =
        path == '/web' ||
        path.startsWith('/web/') ||
        (path == '/' && !await AuthService.hasLocalAccount());
    if (!opensPublicWebsite) unawaited(AppRouter.watchWebSession());

    // The shader warm-up is deliberately NOT awaited on web. It exists to stop
    // the glass nav bar flashing white on its first paint, and that bar is
    // mobile-only — it never renders in the web shell. On web the two
    // `FragmentProgram.fromAsset` calls inside it are network fetches for
    // shader assets, so awaiting them bought nothing while blocking first
    // paint. `LightweightLiquidGlass` already pre-warms itself lazily on first
    // use, so dropping it here costs nothing.
    //
    // The theme read, by contrast, IS still awaited. It backs onto
    // localStorage rather than the network, so it is cheap — and it has to
    // resolve before the first frame: `initializeTheme` deliberately does not
    // call `notifyListeners()`, so a late load would leave a saved dark-mode
    // user on the light theme until something else happened to rebuild.
    try {
      final prefs = await SharedPreferences.getInstance();
      themeProvider.initializeTheme(prefs.getString('themeMode'));
    } catch (error) {
      // Falls back to ThemeMode.system, which is the default anyway.
      debugPrint('Theme restore skipped: $error');
    }

    // The web dashboard/calendar/profile read a report saved in localStorage
    // (never Firebase). Loaded before the first frame because the router's
    // redirect and start page both depend on whether one exists.
    await WebReportStore.instance.load(refresh: false);

    // Keep the HTML loader visible until the initial route has painted.
    AppRouter.deferWebFirstFrame();
    runApp(const AttendEaseApp());
    // The web engine reports a frame only along with one drawn at least 100 ms
    // later. A page where nothing moves never draws another, which left the
    // loading screen up until the visitor touched something. Keep frames coming
    // until the first is reported.
    while (!WidgetsBinding.instance.firstFrameRasterized) {
      await WidgetsBinding.instance.endOfFrame;
    }
    notifyWebViewReady();
    if (opensPublicWebsite) {
      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 750),
          () async {
            WebAccountSession.finishStartup();
            await AppRouter.watchWebSession();
          },
        ),
      );
    } else {
      WebAccountSession.finishStartup();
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

          routerConfig: AppRouter.router,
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
