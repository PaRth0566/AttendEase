import 'package:go_router/go_router.dart';

import '../screens/web/web_app_shell.dart';
import '../screens/web/web_calendar_page.dart';
import '../screens/web/web_dashboard_page.dart';
import '../screens/web/web_home_page.dart';
import '../screens/web/web_profile_page.dart';
import '../screens/web/web_faq_page.dart';
import '../screens/web/web_terms_page.dart';
import '../screens/web/web_timetable_page.dart';
import '../services/web_report_store.dart';

/// Routes for the browser's local report workspace and its account entry point.
class WebRoutes {
  WebRoutes._();

  static const home = '/web/home';
  static const dashboard = '/web/dashboard';
  static const terms = '/web/terms';
  static const faq = '/web/faq';
  static const accountDashboard = '/app/dashboard';

  static const _gated = {
    '/web/dashboard',
    '/web/calendar',
    '/web/timetable',
    '/web/profile',
  };

  /// The start page: straight into the dashboard for a returning visitor.
  static String get start =>
      WebReportStore.instance.hasReport ? dashboard : home;

  /// The site root opens the signed-in workspace for a returning account.
  /// Explicit `/web` URLs always open the local report experience.
  static String? accountRedirect(String location, {required bool signedIn}) {
    if (location == '/') return signedIn ? accountDashboard : start;
    if (isAuthLocation(location)) return signedIn ? accountDashboard : null;
    return signedIn ? null : start;
  }

  static bool isAuthLocation(String location) =>
      location == '/login' ||
      location == '/signup' ||
      location == '/forgot-password';

  /// Where a browser visitor belongs, decided purely by whether a report is
  /// saved locally — the web flow has no account. Null means "stay".
  static String? webRedirect(String location) {
    final hasReport = WebReportStore.instance.hasReport;
    if (location == '/web' || location == '/web/upload') return start;
    if (location == home && hasReport) return dashboard;
    if (_gated.contains(location) && !hasReport) return home;
    return null;
  }

  static final List<RouteBase> routes = [
    // Visitors without a saved report can import from the landing page.
    // Older upload links use the same start logic.
    GoRoute(path: home, builder: (context, state) => const WebHomePage()),
    GoRoute(path: '/web/upload', redirect: (context, state) => start),
    GoRoute(path: '/web', redirect: (context, state) => start),
    GoRoute(path: terms, builder: (context, state) => const WebTermsPage()),
    GoRoute(
      path: '/web/terms-and-conditions',
      redirect: (context, state) => terms,
    ),
    GoRoute(path: '/terms', redirect: (context, state) => terms),
    GoRoute(path: '/terms-and-conditions', redirect: (context, state) => terms),
    GoRoute(path: faq, builder: (context, state) => const WebFaqPage()),
    GoRoute(path: '/web/questions', redirect: (context, state) => faq),
    GoRoute(path: '/faq', redirect: (context, state) => faq),
    GoRoute(path: '/questions', redirect: (context, state) => faq),

    // After an upload: Dashboard, Calendar and Profile, all reading the report
    // saved in localStorage. Guarded by [webRedirect].
    StatefulShellRoute(
      builder: (context, state, navigationShell) =>
          WebAppShell(navigationShell: navigationShell),
      navigatorContainerBuilder: (context, shell, children) =>
          WebSwipeTabs(navigationShell: shell, children: children),
      // Preloading only sets up each tab's navigator. WebSwipeTabs decides when
      // the page inside is built.
      branches: [
        StatefulShellBranch(
          preload: true,
          routes: [
            GoRoute(
              path: dashboard,
              builder: (context, state) =>
                  const WebTab(index: 0, child: WebDashboardPage()),
            ),
          ],
        ),
        StatefulShellBranch(
          preload: true,
          routes: [
            GoRoute(
              path: '/web/calendar',
              builder: (context, state) =>
                  const WebTab(index: 1, child: WebCalendarPage()),
            ),
          ],
        ),
        StatefulShellBranch(
          preload: true,
          routes: [
            GoRoute(
              path: '/web/timetable',
              builder: (context, state) =>
                  const WebTab(index: 2, child: WebTimetablePage()),
            ),
          ],
        ),
        StatefulShellBranch(
          preload: true,
          routes: [
            GoRoute(
              path: '/web/profile',
              builder: (context, state) =>
                  const WebTab(index: 3, child: WebProfilePage()),
            ),
          ],
        ),
      ],
    ),
  ];
}
