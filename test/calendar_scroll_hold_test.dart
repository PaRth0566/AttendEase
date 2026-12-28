// The month grid must stay where it is when another day is tapped.
//
// The page is one scroll view, and a day without lectures is much shorter than
// a day with them. With the page scrolled down a little, opening a Sunday used
// to leave the scroll offset past the new end of the page, so it sprang back and
// the whole calendar slid down under the finger.

import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/calendar/calender_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/month_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late String databasePath;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'calendar_scroll_hold_test.db';
    databasePath = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await databaseFactory.deleteDatabase(databasePath);
    final db = await DBHelper.instance.database;
    final subject = await db.insert('subjects', {
      'name': 'Software Engineering',
      'required_percent': 75.0,
      'semester': 1,
    });
    // Six lectures every Monday, none on any other day.
    for (var order = 0; order <= 6; order++) {
      await db.insert('timetable', {
        'day_of_week': order == 0 ? 0 : 1,
        'subject_id': subject,
        'lecture_order': order,
      });
    }
  });

  tearDownAll(() async {
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(databasePath);
  });

  testWidgets('opening a day without lectures leaves the calendar in place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final now = DateTime.now();
    final month = DateTime(now.year, now.month - 1);
    SharedPreferences.setMockInitialValues({
      'semester': 1,
      'semester_start_1': month.toIso8601String(),
      'semester_end_1': DateTime(now.year, now.month + 3).toIso8601String(),
    });
    final showcase = ShowcaseView.register();
    addTearDown(showcase.unregister);

    // Lets the database answer, then the cross-fade and any scroll finish.
    Future<void> settle() async {
      await tester.runAsync(() async {
        for (var i = 0; i < 200; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(MonthCalendar).evaluate().isNotEmpty &&
              find.byType(CircularProgressIndicator).evaluate().isEmpty) {
            return;
          }
        }
      });
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const CalendarScreen()),
    );
    await settle();
    await tester.tap(find.byIcon(Icons.chevron_left));
    await settle();

    // 10–16 is one full week of dates that no neighbouring month repeats.
    Finder dayOf(int weekday) {
      final date = List.generate(
        7,
        (i) => DateTime(month.year, month.month, 10 + i),
      ).firstWhere((d) => d.weekday == weekday);
      return find.descendant(
        of: find.byType(MonthCalendar),
        matching: find.text('${date.day}'),
      );
    }

    double calendarTop() => tester.getTopLeft(find.byType(MonthCalendar)).dy;

    await tester.tap(dayOf(DateTime.monday));
    await settle();
    expect(find.textContaining('Software Engineering'), findsWidgets);
    final unscrolled = calendarTop();

    // From the grid itself, which leaves vertical drags to the page.
    await tester.dragFrom(const Offset(200, 300), const Offset(0, -140));
    await tester.pumpAndSettle();
    final scrolled = calendarTop();
    expect(scrolled, lessThan(unscrolled - 100));

    await tester.tap(dayOf(DateTime.sunday));
    await settle();
    expect(find.text('Sunday — no classes'), findsOneWidget);
    expect(calendarTop(), moreOrLessEquals(scrolled));

    await tester.tap(dayOf(DateTime.monday));
    await settle();
    expect(calendarTop(), moreOrLessEquals(scrolled));

    await tester.tap(dayOf(DateTime.tuesday));
    await settle();
    expect(find.textContaining('No records for this date'), findsOneWidget);
    expect(calendarTop(), moreOrLessEquals(scrolled));

    // The page can still be scrolled back to the top.
    await tester.dragFrom(const Offset(200, 500), const Offset(0, 160));
    await settle();
    expect(calendarTop(), moreOrLessEquals(unscrolled));
  });

  testWidgets('turning to a shorter month leaves the arrows in place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    SharedPreferences.setMockInitialValues({
      'semester': 1,
      'semester_start_1': DateTime(now.year - 1, now.month).toIso8601String(),
      'semester_end_1': DateTime(now.year, now.month + 3).toIso8601String(),
    });
    final showcase = ShowcaseView.register();
    addTearDown(showcase.unregister);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const CalendarScreen()),
    );
    final previous = find.byTooltip('Previous month');
    Future<void> settle() async {
      await tester.runAsync(() async {
        for (var i = 0; i < 40 || previous.evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          await tester.pump(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
    }

    await settle();
    final position = tester
        .state<ScrollableState>(
          find
              .ancestor(
                of: find.byType(MonthCalendar),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    var shorter = 0;
    for (var i = 0; i < 12; i++) {
      // Scrolled right to the end, with the arrows still clear of the top bar.
      position.jumpTo(0);
      final view = tester.view.physicalSize;
      tester.view.physicalSize = Size(
        view.width,
        view.height + position.maxScrollExtent - 24,
      );
      await tester.pumpAndSettle();
      expect(position.maxScrollExtent, moreOrLessEquals(24));
      position.jumpTo(24);
      await tester.pumpAndSettle();
      final arrow = tester.getCenter(previous);
      final height = tester.getSize(find.byType(MonthCalendar)).height;
      await tester.tap(previous);
      await settle();
      if (tester.getSize(find.byType(MonthCalendar)).height < height) shorter++;
      expect(tester.getCenter(previous), arrow);
    }
    expect(shorter, greaterThan(0));
  });
}
