import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attend_ease/router/app_router.dart';
import 'package:attend_ease/screens/setup/sap_pending_screen.dart';
import 'package:attend_ease/services/scheduled_fetch_service.dart';
import 'package:attend_ease/theme/app_theme.dart';

void main() {
  const dashboard = '/app/dashboard';
  const calendar = '/app/calendar';
  const profile = '/app/profile';
  const pending = SapPendingScreen.routePath;
  const settings = SapPendingScreen.settingsPath;

  test('pending setup intercepts launches and all three app tabs', () {
    for (final path in [
      '/',
      '/login',
      '/setup',
      dashboard,
      calendar,
      profile,
    ]) {
      expect(AppRouter.sapSetupRedirect(path, pending: true), pending);
      expect(AppRouter.sapSetupRedirect(path, pending: false), isNull);
    }
    for (final path in [pending, settings]) {
      expect(AppRouter.sapSetupRedirect(path, pending: true), isNull);
      expect(AppRouter.sapSetupRedirect(path, pending: false), '/');
    }
  });

  for (final dark in [false, true]) {
    testWidgets(
      'waiting screen opens settings and hands off when ready ($dark)',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          ScheduledFetchService.firstFetchKey: DateTime.utc(
            2099,
            12,
            11,
            12,
            33,
          ).millisecondsSinceEpoch,
          'nightly_fetch_enabled': true,
        });
        final prefs = await SharedPreferences.getInstance();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);
        final router = GoRouter(
          initialLocation: calendar,
          redirect: (context, state) {
            final path = state.matchedLocation;
            return AppRouter.sapSetupRedirect(
                  path,
                  pending: ScheduledFetchService.firstPending(prefs),
                ) ??
                (path == '/' ? dashboard : null);
          },
          routes: [
            GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink()),
            GoRoute(path: calendar, builder: (_, _) => const Text('Calendar')),
            GoRoute(
              path: dashboard,
              builder: (_, _) => Scaffold(
                body: const Center(child: Text('Dashboard')),
                bottomNavigationBar: NavigationBar(
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      label: 'Home',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.calendar_today),
                      label: 'Calendar',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.person_outline),
                      label: 'Profile',
                    ),
                  ],
                ),
              ),
            ),
            GoRoute(
              path: pending,
              builder: (_, _) => const SapPendingScreen(),
              routes: [
                GoRoute(
                  path: SapPendingScreen.settingsSegment,
                  builder: (_, _) => const Scaffold(body: Text('SAP recovery')),
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          MaterialApp.router(
            theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
            routerConfig: router,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Your first SAP report'), findsOneWidget);
        expect(find.text('6:03 PM IST'), findsOneWidget);
        expect(find.byType(NavigationBar), findsNothing);
        final settingsButton = find.widgetWithText(
          OutlinedButton,
          'SAP settings',
        );
        await tester.ensureVisible(settingsButton);
        await tester.tap(settingsButton);
        await tester.pumpAndSettle();
        expect(find.text('SAP recovery'), findsOneWidget);
        expect(find.byType(NavigationBar), findsNothing);

        await prefs.setBool('is_setup_complete', true);
        await prefs.remove(ScheduledFetchService.firstFetchKey);
        await tester.pump(const Duration(seconds: 31));
        await tester.pumpAndSettle();
        expect(find.text('Dashboard'), findsOneWidget);
        expect(find.text('Calendar'), findsOneWidget);
        expect(find.text('Profile'), findsOneWidget);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.byType(SapPendingScreen), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
