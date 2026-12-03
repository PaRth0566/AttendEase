// A tab slide must stay cheap until it lands: the bar's selection moves at the
// half-way point, and the router and the pages hear about it only at rest.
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
    DBHelper.databaseFileName = 'tab_slide_arrival_test.db';
  });

  tearDownAll(() async {
    final path = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(path);
  });

  testWidgets('the router follows once the slide ends, and pages are kept', (tester) async {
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
    Widget page(Type type) => tester.widget(find.byType(type, skipOffstage: false));

    await tester.pumpWidget(
      MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
    );
    // Past the two-second prebuild of the other tabs.
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final before = [page(DashboardScreen), page(CalendarScreen), page(ProfileScreen)];

    bar().onTabSelected(2);
    var selectedMidSlide = false;
    for (var i = 0; i < 100 && location() == '/dashboard'; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      if (bar().selectedIndex == 2 && location() == '/dashboard') selectedMidSlide = true;
    }
    expect(selectedMidSlide, isTrue, reason: 'the bar should not wait for the slide to end');
    expect(location(), '/profile');
    expect(tester.getTopLeft(find.byType(ProfileScreen)).dx, moreOrLessEquals(0, epsilon: 0.5),
        reason: 'the router should only hear once the page is at rest');

    await tester.pump(const Duration(milliseconds: 100));
    final after = [page(DashboardScreen), page(CalendarScreen), page(ProfileScreen)];
    for (var i = 0; i < 3; i++) {
      expect(identical(after[i], before[i]), isTrue, reason: 'page $i was rebuilt');
    }

    // A branch change from outside still moves the strip.
    router.go('/calendar');
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(bar().selectedIndex, 1);
    expect(tester.getTopLeft(find.byType(CalendarScreen)).dx, moreOrLessEquals(0, epsilon: 0.5));

    // And a swipe ends on the right branch.
    await tester.flingFrom(const Offset(300, 60), const Offset(-250, 0), 1500);
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(location(), '/profile');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
