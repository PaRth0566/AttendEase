import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/calendar/calender_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/month_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late String databasePath;

  // Last month's first day with lectures.
  final now = DateTime.now();
  final marked = [
    for (var day = 1; day <= 2; day++) DateTime(now.year, now.month - 1, day),
  ].firstWhere((day) => day.weekday != DateTime.sunday);

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'calendar_month_navigation_test.db';
    databasePath = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await databaseFactory.deleteDatabase(databasePath);
    final db = await DBHelper.instance.database;
    final subject = await db.insert('subjects', {
      'name': 'Physics',
      'required_percent': 75.0,
      'semester': 1,
    });
    final slot = await db.insert('timetable', {
      'day_of_week': 0,
      'subject_id': subject,
      'lecture_order': 0,
    });
    await db.insert('attendance_records', {
      'timetable_entry_id': slot,
      'date': DateFormat('yyyy-MM-dd').format(marked),
      'status': 'P',
    });
  });

  tearDownAll(() async {
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(databasePath);
  });

  testWidgets('arrows and swipes respect both month limits', (tester) async {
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
    final page = find.byType(MonthCalendar);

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
    final top = tester.getTopLeft(page).dy;
    await tester.tap(next);
    await tester.pumpAndSettle();
    expectMonth(currentMonth, back: true, forward: false);

    await tester.fling(page, const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expectMonth(currentMonth, back: true, forward: false);
    await tester.fling(page, const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expectMonth(previousMonth, back: false, forward: true);
    await tester.fling(page, const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expectMonth(previousMonth, back: false, forward: true);
    await tester.fling(page, const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expectMonth(currentMonth, back: true, forward: false);

    await tester.tap(previous);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    // Its colours are there as it slides in, not some time after.
    expect(
      find.bySemanticsLabel(
        '${DateFormat.yMMMMEEEEd().format(marked)}, All present',
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expectMonth(previousMonth, back: false, forward: true);
    expect(tester.getTopLeft(page).dy, top);
    await tester.tap(previous);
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
