import 'package:attend_ease/screens/auth/auth_footer.dart';
import 'package:attend_ease/screens/web/web_rendering.dart';
import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/calendar/calender_screen.dart';
import 'package:attend_ease/screens/dashboard/dashboard_screen.dart';
import 'package:attend_ease/screens/profile/profile_screen.dart';
import 'package:attend_ease/screens/root/root_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/app_tour.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'web_account_layout_test.db';
  });

  tearDownAll(() async {
    final path = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(path);
  });

  for (final (prompt, label) in [
    ("Don't have an account?", 'Sign up'),
    ('Already have an account?', 'Log In'),
  ]) {
    testWidgets('$label wraps on narrow web and stays clickable', (
      tester,
    ) async {
      var taps = 0;
      Widget app(double width, double scale) => MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: AuthFooter(
                  web: true,
                  prompt: prompt,
                  action: TextButton(
                    onPressed: () => taps++,
                    child: Text(label),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(232, 1.4));
      expect(
        tester.getTopLeft(find.text(label)).dy,
        greaterThan(tester.getBottomLeft(find.text(prompt)).dy),
      );
      await tester.tap(find.text(label));
      expect(taps, 1);
      await tester.pumpWidget(app(480, 1));
      expect(
        tester.getCenter(find.text(label)).dy,
        closeTo(tester.getCenter(find.text(prompt)).dy, 2),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'lightweight root builds only visited tabs and responds to mode changes',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        AppTour.seenKey: true,
        'battery_prompt_shown': true,
      });
      tester.view.physicalSize = const Size(390, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      GoRoute branch(String path) =>
          GoRoute(path: path, builder: (_, _) => const SizedBox.shrink());
      final router = GoRouter(
        initialLocation: '/dashboard',
        routes: [
          StatefulShellRoute.indexedStack(
            builder: (_, _, shell) => RootScreen(navigationShell: shell),
            branches: [
              StatefulShellBranch(routes: [branch('/dashboard')]),
              StatefulShellBranch(routes: [branch('/calendar')]),
              StatefulShellBranch(routes: [branch('/profile')]),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      String location() => router.routerDelegate.currentConfiguration.uri.path;
      GlassTabBar bar() => tester.widget<GlassTabBar>(find.byType(GlassTabBar));
      Finder page(Type type) => find.byType(type, skipOffstage: false);
      final lite = ValueNotifier(false);
      addTearDown(lite.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
          builder: (_, child) => ValueListenableBuilder(
            valueListenable: lite,
            builder: (_, value, _) =>
                WebRendering(lightweight: value, child: child!),
          ),
        ),
      );
      Future<void> waitSeconds(int seconds) async {
        for (var i = 0; i < seconds * 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await waitSeconds(1);
      lite.value = true;
      await waitSeconds(3);
      expect(page(CalendarScreen), findsNothing);
      expect(page(ProfileScreen), findsNothing);
      final dashboard = tester.state(page(DashboardScreen));
      bar().onTabSelected(2);
      await tester.pump();
      await tester.pump();
      expect(location(), '/profile');
      expect(page(ProfileScreen), findsOneWidget);
      expect(page(CalendarScreen), findsNothing);
      router.go('/dashboard');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(tester.getTopLeft(page(DashboardScreen)).dx, closeTo(0, 0.5));
      expect(tester.state(page(DashboardScreen)), same(dashboard));
      expect(page(CalendarScreen), findsNothing);
      lite.value = false;
      await waitSeconds(3);
      expect(page(CalendarScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
