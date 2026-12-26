import 'package:shared_preferences/shared_preferences.dart';
import '../services/scheduled_fetch_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import '../theme/app_page_transition.dart';

import '../screens/dashboard/attendance_forecast_screen.dart';
import '../screens/setup/restore_failed_screen.dart';
import '../screens/setup/sap_pending_screen.dart';
import '../screens/report/subject_detail_screen.dart';
import '../models/subject.dart';
import '../database/db_helper.dart';
import '../services/auth_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/web_account_session.dart';
import 'account_page.dart';
import 'account_page_loader.dart'
    if (dart.library.js_interop) 'account_page_loader_web.dart';
import 'web_routes.dart';

class AppRouter {
  static const accountStoragePath = '/account-storage';
  static final GlobalKey<NavigatorState> rootNavigatorKey =
      GlobalKey<NavigatorState>();

  static final attendanceForecastRoute = GoRoute(
    path: AttendanceForecastScreen.routeSegment,
    parentNavigatorKey: rootNavigatorKey,
    pageBuilder: (context, state) =>
        AppPageTransition.containerPage(
          state,
          accountPage(AccountPage.forecast),
        ),
  );

  static bool _waitingForWebFirstRoute = false;

  /// Defer the first frame while the initial browser redirect resolves.
  static void deferWebFirstFrame() {
    _waitingForWebFirstRoute = true;
    WidgetsBinding.instance.deferFirstFrame();
  }

  /// Router-level cache of "does this user have setup data yet?".
  ///
  /// The redirect below is async and runs on every navigation, so we memoise
  /// the (potentially slow) SQLite + cloud-restore lookup here. Because it is
  /// static it survives for the life of the process — which means it MUST be
  /// invalidated whenever the answer can change, otherwise the redirect keeps
  /// bouncing the user to the stale destination.
  ///
  /// Two events change the answer:
  ///   • setup completes (subjects now exist) — call [markSetupComplete]
  ///   • the user signs in or out (different UID, different data) — call [invalidateDataCache]
  static bool? _hasDataCache;

  /// Force the next redirect to re-check for setup data. Call on sign-in/out.
  static void invalidateDataCache() => _hasDataCache = null;

  /// The user just finished onboarding and their subjects are persisted, so
  /// the router can skip the lookup entirely and let /app/* through.
  static void markSetupComplete() => _hasDataCache = true;

  /// An account can sign out in another tab while this one is still open.
  static Future<void> watchWebSession() async {
    final auth = await WebAccountSession.ready;
    if (auth == null) return;
    var uid = auth.currentUser?.uid;
    auth.authStateChanges().listen((user) {
      if (user?.uid == uid) return;
      final hadSession = uid != null;
      uid = user?.uid;
      invalidateDataCache();
      if (!hadSession || AuthService.isSigningOut) return;

      final path = router.routeInformationProvider.value.uri.path;
      if (path.startsWith('/app/') ||
          path == '/setup' ||
          path.startsWith('/setup/')) {
        router.go(WebRoutes.start);
      }
    });
    if (uid == null) {
      try {
        await AuthService.markSignedOutStorage();
      } catch (_) {
        // Account navigation will retry and show a recovery page on failure.
      }
    }
  }

  /// Null when the cloud backup could not be checked. That answer is never
  /// cached, and never means "new student".
  static Future<bool?> _hasSetupData() async =>
      _hasDataCache ??= await lookUpSetupData(
        () => CloudSyncService().restoreDataFromCloud(),
      );

  @visibleForTesting
  static Future<bool?> lookUpSetupData(
    Future<RestoreOutcome> Function() restore,
  ) async {
    try {
      final db = await DBHelper.instance.database;
      final subjects = await db.query('subjects', limit: 1);
      if (subjects.isNotEmpty) return true;
      return switch (await restore()) {
        RestoreOutcome.restored || RestoreOutcome.keptLocal => true,
        RestoreOutcome.noData => false,
        RestoreOutcome.failed => null,
      };
    } catch (error) {
      debugPrint('Setup data check failed: $error');
      return null;
    }
  }

  static String _startFor(bool? hasSetupData) => switch (hasSetupData) {
    true => '/app/dashboard',
    false => '/setup',
    null => RestoreFailedScreen.routePath,
  };

  @visibleForTesting
  static String? sapSetupRedirect(String location, {required bool pending}) {
    final onPendingScreen = location == SapPendingScreen.routePath ||
        location == SapPendingScreen.settingsPath;
    if (pending) return onPendingScreen ? null : SapPendingScreen.routePath;
    return onPendingScreen ? '/' : null;
  }

  static final GoRouter router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    observers: [if (kIsWeb) _WebFirstRouteObserver()],
    // Never strand the user on go_router's Page Not Found screen.
    //
    // The case this exists for: a PDF opened from another app arrives as an
    // intent whose data URI some Android builds hand to Flutter as the initial
    // route. go_router cannot match "content://com.whatsapp.provider.media/..."
    // and used to render a black error page — the app looked broken, and the
    // handler that imports the report never ran. `flutter_deeplinking_enabled`
    // is off in the manifest so this should no longer arrive at all; this is the
    // backstop for the OEM that ignores it. Sending the user to the normal
    // start route lets the redirect above sort out where they actually belong,
    // and the PDF is delivered separately over the incoming_pdf channel.
    onException: (context, state, router) {
      debugPrint('Unroutable location ignored: ${state.uri}');
      router.go('/');
    },
    redirect: (context, state) async {
      if (state.matchedLocation == '/terms' ||
          state.matchedLocation == '/terms-and-conditions') {
        return WebRoutes.terms;
      }
      if (state.matchedLocation == '/faq' ||
          state.matchedLocation == '/questions') {
        return WebRoutes.faq;
      }

      // ── 0. WEB ROUTES ─────────────────────────────────────────
      // Decided before Firebase is consulted at all: the browser flow keeps
      // its data in localStorage and never signs anyone in.
      if (state.matchedLocation.startsWith('/web')) {
        return WebRoutes.webRedirect(state.matchedLocation);
      }

      if (kIsWeb &&
          state.matchedLocation == '/' &&
          !await AuthService.hasLocalAccount()) {
        return WebRoutes.start;
      }

      // Fetched alongside the session check; the page reports a failure itself.
      if (kIsWeb) loadAccountPages().ignore();

      await AuthService.waitForSignOut();
      // If Firebase is slow or unreachable, open the local website. Keep
      // restoring the session in the background for later account navigation.
      final auth = kIsWeb
          ? await WebAccountSession.ready.timeout(
              const Duration(seconds: 4),
              onTimeout: () => null,
            )
          : FirebaseAuth.instance;
      if (auth == null) return WebRoutes.start;
      final location = state.matchedLocation;
      final isLoggingIn = WebRoutes.isAuthLocation(location);

      final User? user;
      try {
        if (!kIsWeb) await AuthService.checkAndroidGuestInstall(auth);
        user = auth.currentUser;
        if (user == null) {
          await AuthService.markSignedOutStorage();
        } else {
          final uid = user.uid;
          await AuthService.prepareLocalAccount(
            uid,
            isCurrent: () => auth.currentUser?.uid == uid,
          );
        }
      } catch (_) {
        return location == accountStoragePath ? null : accountStoragePath;
      }
      if (auth.currentUser?.uid != user?.uid) return '/';
      if (location == accountStoragePath) return '/';

      if (kIsWeb) {
        final destination = WebRoutes.accountRedirect(
          location,
          signedIn: user != null,
        );
        if (destination != null) return destination;
      }

      // ── 1. NOT LOGGED IN ──────────────────────────────────────
      if (user == null) {
        // Auth pages are always accessible
        if (isLoggingIn) return null;

        return '/login';
      }

      // ── 2. LOGGED IN ──────────────────────────────────────────

      if (!kIsWeb) {
        final prefs = await SharedPreferences.getInstance();
        final destination = sapSetupRedirect(
          location,
          pending: ScheduledFetchService.firstPending(prefs),
        );
        if (destination != null) {
          if (destination == '/') invalidateDataCache();
          return destination;
        }
      }
      if (isLoggingIn) {
        return '/app/dashboard';
      }

      // /app/* routes require setup completion (subjects must exist)
      if (location.startsWith('/app')) {
        final hasSetupData = await _hasSetupData();
        if (auth.currentUser?.uid != user.uid) {
          return '/';
        }
        return hasSetupData == true ? null : _startFor(hasSetupData);
      }

      if (location == '/') {
        return _startFor(await _hasSetupData());
      }

      // Allow everything else (/setup/*)
      return null;
    },
    routes: [
      GoRoute(
        path: accountStoragePath,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Account storage')),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'AttendEase could not prepare local storage for this account.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => context.go('/'),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      GoRoute(
        path: RestoreFailedScreen.routePath,
        builder: (context, _) => RestoreFailedScreen(
          onRetry: () async {
            final hasSetupData = await _hasSetupData();
            if (hasSetupData == null) return false;
            router.go(_startFor(hasSetupData));
            return true;
          },
          // Safe to offer: a device that never loaded the backup can't
          // overwrite it (see CloudSyncService.decide).
          onSetUp: () => router.go('/setup'),
        ),
      ),
      // ── Web (browser) experience — see web_routes.dart ────────
      ...WebRoutes.routes,

      // Main App with Tabs (Dashboard, Calendar, Profile)
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return accountPage(AccountPage.root, navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/app/dashboard',
                builder: (context, state) => accountPage(AccountPage.dashboard),
                routes: [
                  if (!kIsWeb) attendanceForecastRoute,
                  GoRoute(
                    path: 'subject-detail',
                    parentNavigatorKey: rootNavigatorKey,
                    redirect: (context, state) {
                      // Guard: this route requires a Subject passed via state.extra.
                      // If force-browsed directly without data, redirect to dashboard.
                      if (state.extra == null || state.extra is! Subject) {
                        return '/app/dashboard';
                      }
                      return null;
                    },
                    pageBuilder: (context, state) {
                      final subject = state.extra as Subject;
                      return AppPageTransition.containerPage(
                        state,
                        accountPage(AccountPage.subject, subject),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/app/calendar',
                builder: (context, state) => accountPage(AccountPage.calendar),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/app/profile',
                builder: (context, state) => accountPage(AccountPage.profile),
                routes: [
                  // Every settings row on the profile screen is wrapped in a
                  // ContainerTransformAnchor, so these pages grow out of the
                  // tapped tile (budget-app style) instead of cross-fading.
                  GoRoute(
                    path: 'basic',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.editBasic),
                        ),
                  ),
                  GoRoute(
                    path: 'subjects',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.editSubjects),
                        ),
                  ),
                  GoRoute(
                    path: 'timetable',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.editTimetable),
                        ),
                  ),
                  GoRoute(
                    path: 'criteria',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.editCriteria),
                        ),
                  ),
                  GoRoute(
                    path: 'report',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.report),
                        ),
                    routes: [
                      // The report's subject-breakdown cards open the same
                      // detail page the Dashboard's do — same container
                      // transform, same anchor — but scoped to the period the
                      // report was generated over, which is what
                      // [SubjectReportArgs] carries.
                      GoRoute(
                        path: 'subject-detail',
                        parentNavigatorKey: rootNavigatorKey,
                        redirect: (context, state) {
                          // Guard: needs a generated report's scope in
                          // state.extra. Force-browsed without it, there is no
                          // period to report on — send the user to generate one.
                          if (state.extra is! SubjectReportArgs) {
                            return '/app/profile/report';
                          }
                          return null;
                        },
                        pageBuilder: (context, state) {
                          final args = state.extra as SubjectReportArgs;
                          return AppPageTransition.containerPage(
                            state,
                            accountPage(AccountPage.subject, args),
                          );
                        },
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'refresh-pdf',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.refreshPdf),
                        ),
                  ),
                  GoRoute(
                    path: 'account',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.account),
                        ),
                  ),
                  GoRoute(
                    path: 'bug-report',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.bugReport),
                        ),
                  ),
                  if (hasDeveloperPage)
                    GoRoute(
                      path: 'developer',
                      parentNavigatorKey: rootNavigatorKey,
                      pageBuilder: (context, state) =>
                          AppPageTransition.containerPage(
                            state,
                            accountPage(AccountPage.developer),
                          ),
                    ),
                  GoRoute(
                    path: 'faq',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(AccountPage.faq),
                        ),
                  ),
                  GoRoute(
                    path: 'auto-refresh',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          accountPage(
                            AccountPage.autoRefresh,
                            state.uri.queryParameters.containsKey('new-time'),
                          ),
                        ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),

      // Auth
      GoRoute(path: '/login', builder: (context, state) => accountPage(AccountPage.login)),
      GoRoute(
        path: '/signup',
        pageBuilder: (context, state) =>
            AppPageTransition.containerPage(state, accountPage(AccountPage.signup)),
      ),
      GoRoute(
        path: '/forgot-password',
        pageBuilder: (context, state) => AppPageTransition.containerPage(
          state,
          accountPage(AccountPage.forgotPassword),
        ),
      ),

      if (!kIsWeb)
        GoRoute(
          path: SapPendingScreen.routePath,
          builder: (context, state) => accountPage(AccountPage.sapPending),
          routes: [
            GoRoute(
              path: SapPendingScreen.settingsSegment,
              builder: (context, state) => accountPage(AccountPage.autoRefresh),
            ),
          ],
        ),

      // Setup Flow (Now as fully linkable routes)
      GoRoute(
        path: '/setup',
        builder: (context, state) => accountPage(AccountPage.setup),
        routes: [
          GoRoute(
            path: 'upload',
            pageBuilder: (context, state) =>
                AppPageTransition.containerPage(state, accountPage(AccountPage.setupUpload)),
          ),
          GoRoute(
            path: 'fetch',
            pageBuilder: (context, state) =>
                AppPageTransition.containerPage(state, accountPage(AccountPage.setupFetch)),
          ),
          GoRoute(
            path: 'basic',
            pageBuilder: (context, state) {
              final extra = state.extra as Map<String, dynamic>?;
              // Reached two ways: tapping the "Manual Configuration" card
              // (container transform) or continuing after a PDF upload
              // (no anchor → falls back to fade + slide).
              return AppPageTransition.containerPage(
                state,
                accountPage(AccountPage.setupBasic, extra),
              );
            },
            routes: [
              GoRoute(
                path: 'criteria',
                builder: (context, state) =>
                    accountPage(AccountPage.setupCriteria),
                routes: [
                  GoRoute(
                    path: 'subjects',
                    builder: (context, state) =>
                        accountPage(AccountPage.setupSubjects),
                    routes: [
                      GoRoute(
                        path: 'timetable',
                        builder: (context, state) =>
                            accountPage(AccountPage.setupTimetable),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),

      // Legacy root redirect
      GoRoute(
        path: '/',
        builder: (context, state) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final bg = kIsWeb
              ? (isDark ? const Color(0xFF12110F) : const Color(0xFFF6F4EE))
              : Theme.of(context).scaffoldBackgroundColor;
          final spinnerColor = isDark
              ? const Color(0xFFA7A297)
              : const Color(0xFF68645A);
          return Scaffold(
            backgroundColor: bg,
            body: Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: spinnerColor,
                ),
              ),
            ),
          );
        },
      ),
    ],
  );
}

class _WebFirstRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (!AppRouter._waitingForWebFirstRoute) return;
    AppRouter._waitingForWebFirstRoute = false;
    Future.microtask(WidgetsBinding.instance.allowFirstFrame);
  }
}
