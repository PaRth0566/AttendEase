// On the Calendar tab a sideways swipe changes the tab from anywhere, the month
// card too, and the bar's pill moves by exactly as much of a tab as the page
// moves of a screen.
import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/calendar/calender_screen.dart';
import 'package:attend_ease/screens/root/root_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/app_tour.dart';
import 'package:attend_ease/widgets/glass_nav_bar.dart';
import 'package:attend_ease/widgets/month_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'calendar_tab_swipe_test.db';
  });

  tearDownAll(() async {
    final path = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(path);
  });

  testWidgets('a swipe over the month card carries the page and the pill', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      AppTour.seenKey: true,
      'battery_prompt_shown': true,
    });
    const width = 400.0;
    tester.view.physicalSize = const Size(width, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    GoRoute branch(String path) =>
        GoRoute(path: path, builder: (_, _) => const SizedBox.shrink());
    final router = GoRouter(
      initialLocation: '/calendar',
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
    await tester.pumpWidget(
      MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
    );
    final card = find.byType(MonthCalendar);
    for (var i = 0; i < 200 && card.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(card, findsOneWidget);

    double pill() =>
        tester.widget<GlassNavBar>(find.byType(GlassNavBar)).position.value;
    double page() => tester
        .getTopLeft(find.byType(CalendarScreen, skipOffstage: false))
        .dx;
    String location() => router.routerDelegate.currentConfiguration.uri.path;
    Future<void> settle() async {
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    final from = tester.getCenter(card);
    expect(pill(), 1);

    // Out and back under one finger: the pill has no motion of its own.
    final finger = await tester.startGesture(from);
    await finger.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final start = page();
    for (final by in [-40.0, -60.0, -25.0, 70.0, 30.0]) {
      final before = page();
      await finger.moveBy(Offset(by, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expect(page() - before, moreOrLessEquals(by, epsilon: 0.01));
      expect(pill(), moreOrLessEquals(1 - page() / width, epsilon: 0.001));
    }
    expect(page(), moreOrLessEquals(start - 25, epsilon: 0.01));
    await finger.up();
    await settle();
    expect(location(), '/calendar');
    expect(pill(), moreOrLessEquals(1, epsilon: 0.001));

    // Far enough, it lands on the next tab, either way.
    await tester.dragFrom(from, const Offset(-280, 0));
    await settle();
    expect(location(), '/profile');
    router.go('/calendar');
    await settle();
    await tester.dragFrom(tester.getCenter(card), const Offset(280, 0));
    await settle();
    expect(location(), '/dashboard');

    await tester.pumpWidget(const SizedBox.shrink());
    // Past the ten seconds after which the database warns of a slow query.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 11));
  });
}
