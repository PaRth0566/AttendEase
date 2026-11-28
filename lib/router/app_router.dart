import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../theme/app_page_transition.dart';

import '../screens/auth/login_screen.dart';
import '../screens/auth/signup_screen.dart';
import '../screens/calendar/calender_screen.dart';
import '../screens/dashboard/dashboard_screen.dart';
import '../screens/dashboard/refresh_pdf_screen.dart';
import '../screens/profile/account_settings_screen.dart';
import '../screens/profile/auto_refresh_settings_screen.dart';
import '../screens/profile/bug_report_screen.dart';
import '../screens/profile/faq_screen.dart';
import '../screens/profile/profile_screen.dart';
import '../screens/report/report_screen.dart';
import '../screens/root/root_screen.dart';
import '../screens/setup/add_subjects_screen.dart';
import '../screens/setup/attendance_criteria_screen.dart';
import '../screens/setup/basic_info_screen.dart';
import '../screens/setup/fetch_sap_screen.dart';
import '../screens/setup/setup_choice_screen.dart';
import '../screens/setup/timetable_setup_screen.dart';
import '../screens/setup/upload_pdf_screen.dart';
import '../screens/report/subject_detail_screen.dart';
import '../screens/auth/forgot_password_screen.dart';
import '../models/subject.dart';
import '../database/db_helper.dart';
import '../services/cloud_sync_service.dart';
import 'web_routes.dart';

class AppRouter {
  static final GlobalKey<NavigatorState> rootNavigatorKey =
      GlobalKey<NavigatorState>();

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

  static String get _webStart => WebRoutes.start;

  static final GoRouter router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: kIsWeb ? _webStart : '/',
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
      router.go(kIsWeb ? _webStart : '/');
    },
    redirect: (context, state) async {
      if (kIsWeb && state.matchedLocation == '/') return _webStart;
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

      final user = FirebaseAuth.instance.currentUser;
      final bool isLoggingIn =
          state.matchedLocation == '/login' ||
          state.matchedLocation == '/signup' ||
          state.matchedLocation == '/forgot-password';
      final bool isAppRoute = state.matchedLocation.startsWith('/app');
      final bool isSetupRoute = state.matchedLocation.startsWith('/setup');

      // ── 1. NOT LOGGED IN ──────────────────────────────────────
      if (user == null) {
        // Auth pages are always accessible
        if (isLoggingIn) return null;

        // /app/* and /setup/* require login
        if (isAppRoute || isSetupRoute) {
          return kIsWeb ? _webStart : '/login';
        }

        // Fallback: send to login or the web start page
        return kIsWeb ? _webStart : '/login';
      }

      // ── 2. LOGGED IN ──────────────────────────────────────────

      // The browser planner and the signed-in Android workspace have
      // independent start pages.
      if (isLoggingIn) {
        return kIsWeb ? _webStart : '/app/dashboard';
      }

      // /app/* routes require setup completion (subjects must exist)
      if (isAppRoute) {
        if (_hasDataCache == null) {
          try {
            final db = await DBHelper.instance.database;
            final subjects = await db.query('subjects', limit: 1);
            if (subjects.isNotEmpty) {
              _hasDataCache = true;
            } else {
              _hasDataCache = await CloudSyncService().restoreDataFromCloud();
            }
          } catch (_) {
            _hasDataCache = false;
          }
        }

        if (!(_hasDataCache ?? false)) {
          return '/setup';
        }
        return null; // allow — user has auth + data
      }

      // If they hit the root domain '/', send them to the appropriate start page
      if (state.matchedLocation == '/') {
        if (_hasDataCache == null) {
          try {
            final db = await DBHelper.instance.database;
            final subjects = await db.query('subjects', limit: 1);
            if (subjects.isNotEmpty) {
              _hasDataCache = true;
            } else {
              _hasDataCache = await CloudSyncService().restoreDataFromCloud();
            }
          } catch (_) {
            _hasDataCache = false;
          }
        }

        return (_hasDataCache ?? false) ? '/app/dashboard' : '/setup';
      }

      // Allow everything else (/setup/*)
      return null;
    },
    routes: [
      // ── Web (browser) experience — see web_routes.dart ────────
      ...WebRoutes.routes,

      // Main App with Tabs (Dashboard, Calendar, Profile)
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return RootScreen(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/app/dashboard',
                builder: (context, state) => const DashboardScreen(),
                routes: [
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
                        SubjectDetailScreen(subject: subject),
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
                builder: (context, state) => const CalendarScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/app/profile',
                builder: (context, state) => const ProfileScreen(),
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
                          const BasicInfoScreen(isEditMode: true),
                        ),
                  ),
                  GoRoute(
                    path: 'subjects',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          const AddSubjectsScreen(isEditMode: true),
                        ),
                  ),
                  GoRoute(
                    path: 'timetable',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          const TimetableSetupScreen(isEditMode: true),
                        ),
                  ),
                  GoRoute(
                    path: 'criteria',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          const AttendanceCriteriaScreen(isEditMode: true),
                        ),
                  ),
                  GoRoute(
                    path: 'report',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          const ReportScreen(),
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
                            SubjectDetailScreen(
                              subject: args.subject,
                              reportRange: args.range,
                              reportLabel: args.label,
                              collegeType: args.collegeType,
                              juniorOverallSafe: args.juniorOverallSafe,
                            ),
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
                          const RefreshPdfScreen(),
                        ),
                  ),
                  GoRoute(
                    path: 'account',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          const AccountSettingsScreen(),
                        ),
                  ),
                  GoRoute(
                    path: 'bug-report',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          const BugReportScreen(),
                        ),
                  ),
                  GoRoute(
                    path: 'faq',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          const FaqScreen(),
                        ),
                  ),
                  GoRoute(
                    path: 'auto-refresh',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) =>
                        AppPageTransition.containerPage(
                          state,
                          const AutoRefreshSettingsScreen(),
                        ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),

      // Auth
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(
        path: '/signup',
        pageBuilder: (context, state) =>
            AppPageTransition.containerPage(state, const SignupScreen()),
      ),
      GoRoute(
        path: '/forgot-password',
        pageBuilder: (context, state) => AppPageTransition.containerPage(
          state,
          const ForgotPasswordScreen(),
        ),
      ),

      // Setup Flow (Now as fully linkable routes)
      GoRoute(
        path: '/setup',
        builder: (context, state) => const SetupChoiceScreen(),
        routes: [
          GoRoute(
            path: 'upload',
            pageBuilder: (context, state) =>
                AppPageTransition.containerPage(state, const UploadPdfScreen()),
          ),
          GoRoute(
            path: 'fetch',
            pageBuilder: (context, state) =>
                AppPageTransition.containerPage(state, const FetchSapScreen()),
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
                BasicInfoScreen(isEditMode: false, prefilledData: extra),
              );
            },
            routes: [
              GoRoute(
                path: 'criteria',
                builder: (context, state) =>
                    const AttendanceCriteriaScreen(isEditMode: false),
                routes: [
                  GoRoute(
                    path: 'subjects',
                    builder: (context, state) =>
                        const AddSubjectsScreen(isEditMode: false),
                    routes: [
                      GoRoute(
                        path: 'timetable',
                        builder: (context, state) =>
                            const TimetableSetupScreen(isEditMode: false),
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
