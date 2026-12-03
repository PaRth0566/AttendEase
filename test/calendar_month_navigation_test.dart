import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/calendar/calender_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late String databasePath;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'calendar_month_navigation_test.db';
    databasePath = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await databaseFactory.deleteDatabase(databasePath);
    await DBHelper.instance.database;
  });

  tearDownAll(() async {
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(databasePath);
  });

  testWidgets('arrows and swipes stop at both month limits', (tester) async {
    final now = DateTime.now();
    final currentMonth = DateTime(now.year, now.month);
    final previousMonth = DateTime(now.year, now.month - 1);
    final nextMonth = DateTime(now.year, now.month + 1);
    SharedPreferences.setMockInitialValues({
      'semester_start_1': previousMonth.toIso8601String(),
      'semester_end_1': DateTime(now.year, now.month + 3).toIso8601String(),
    });
    final showcase = ShowcaseView.register();
    addTearDown(showcase.unregister);
    final calendarKey = GlobalKey<CalendarScreenState>();
    final previous = find.widgetWithIcon(IconButton, Icons.chevron_left);
    final next = find.widgetWithIcon(IconButton, Icons.chevron_right);
    final page = find.byType(PageView);

    void expectMonth(
      DateTime month, {
      required bool back,
      required bool forward,
    }) {
      expect(find.text(DateFormat.yMMMM().format(month)), findsOneWidget);
      expect(tester.widget<IconButton>(previous).onPressed != null, back);
      expect(tester.widget<IconButton>(next).onPressed != null, forward);
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: CalendarScreen(key: calendarKey),
      ),
    );
    final loading = find.byType(CircularProgressIndicator);
    await tester.runAsync(() async {
      for (var attempt = 0; attempt < 200; attempt++) {
        if (next.evaluate().isNotEmpty && loading.evaluate().isEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump(const Duration(milliseconds: 20));
      }
    });
    expect(loading, findsNothing);

    expectMonth(currentMonth, back: true, forward: false);
    await tester.tap(next);
    await tester.fling(page, const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expectMonth(currentMonth, back: true, forward: false);

    await tester.tap(previous);
    await tester.pumpAndSettle();
    expectMonth(previousMonth, back: false, forward: true);
    await tester.tap(previous);
    await tester.fling(page, const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expectMonth(previousMonth, back: false, forward: true);

    await tester.tap(next);
    await tester.pumpAndSettle();
    expectMonth(currentMonth, back: true, forward: false);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('semester_start_1', currentMonth.toIso8601String());
    await tester.runAsync(calendarKey.currentState!.reloadData);
    await tester.pumpAndSettle();
    expectMonth(currentMonth, back: false, forward: false);

    await prefs.setString('semester_start_1', nextMonth.toIso8601String());
    await tester.runAsync(calendarKey.currentState!.reloadData);
    await tester.pumpAndSettle();
    expectMonth(currentMonth, back: false, forward: false);
    expect(find.text('This semester hasn’t started yet'), findsOneWidget);
  });
}
