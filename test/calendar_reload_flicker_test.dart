// The day's records must not flicker when the Calendar tab is opened.
//
// Landing on the tab re-reads the day a moment later. That used to swap the
// list for a spinner and fade every row back in, though nothing had changed. A
// list that loaded while the tab was off screen was as bad: its fade-in could
// not run there, so it arrived invisible.

import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/calendar/calender_screen.dart';
import 'package:attend_ease/screens/root/root_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/app_tour.dart';
import 'package:attend_ease/widgets/month_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late String databasePath;
  late int seed;

  // A past weekday, so its rows can be marked: the 10th–16th of last month.
  final now = DateTime.now();
  final month = DateTime(now.year, now.month - 1);
  final monday = List.generate(
    7,
    (i) => DateTime(month.year, month.month, 10 + i),
  ).firstWhere((d) => d.weekday == DateTime.monday);

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'calendar_reload_flicker_test.db';
    databasePath = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await databaseFactory.deleteDatabase(databasePath);
    final db = await DBHelper.instance.database;
    for (final semester in [1, 2]) {
      final subject = await db.insert('subjects', {
        'name': 'Subject of semester $semester',
        'required_percent': 75.0,
        'semester': semester,
      });
      // Three lectures every day but Sunday; day 0 is where marks are stored.
      final id = await db.insert('timetable', {
        'day_of_week': 0,
        'subject_id': subject,
        'lecture_order': 0,
      });
      if (semester == 1) seed = id;
      for (var day = 1; day <= 6; day++) {
        for (var order = 1; order <= 3; order++) {
          await db.insert('timetable', {
            'day_of_week': day,
            'subject_id': subject,
            'lecture_order': order,
          });
        }
      }
    }
  });

  tearDownAll(() async {
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(databasePath);
  });

  final settings = <String, Object>{
    'semester': 1,
    for (final semester in [1, 2]) ...{
      'semester_start_$semester': month.toIso8601String(),
      'semester_end_$semester': DateTime(
        now.year,
        now.month + 3,
      ).toIso8601String(),
    },
  };

  // Within the calendar: the dashboard names its subjects too.
  final rows = find.descendant(
    of: find.byType(CalendarScreen),
    matching: find.textContaining('Subject of semester'),
  );

  /// How visible each row on screen is, with every fade above it applied.
  List<double> rowOpacities(WidgetTester tester) => [
    for (final row in rows.evaluate())
      () {
        var opacity = 1.0;
        row.visitAncestorElements((ancestor) {
          final widget = ancestor.widget;
          if (widget is Opacity) opacity *= widget.opacity;
          if (widget is FadeTransition) opacity *= widget.opacity.value;
          return widget is! CalendarScreen;
        });
        return opacity;
      }(),
  ];

  void expectSolidList(WidgetTester tester, String when) {
    expect(find.byType(CircularProgressIndicator), findsNothing, reason: when);
    expect(rowOpacities(tester), [1.0, 1.0, 1.0], reason: when);
  }

  /// Pumps frames while the database answers, calling [each] after every one.
  Future<void> run(
    WidgetTester tester,
    Future<void> Function() work, [
    void Function()? each,
  ]) async {
    await tester.runAsync(() async {
      var done = false;
      final future = work().whenComplete(() => done = true);
      for (var i = 0; i < 400 && !done; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
        await tester.pump(const Duration(milliseconds: 8));
        each?.call();
      }
      await future;
    });
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      each?.call();
    }
  }

  Future<void> waitForRows(WidgetTester tester) => run(tester, () async {
    for (var i = 0; i < 300 && rows.evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });

  late GlobalKey<CalendarScreenState> calendar;
  late ValueNotifier<bool> onScreen;

  /// The calendar as the tab strip holds it: tickers run only on screen.
  Future<void> pumpCalendar(WidgetTester tester, {required bool shown}) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(settings);
    final showcase = ShowcaseView.register();
    addTearDown(showcase.unregister);
    calendar = GlobalKey<CalendarScreenState>();
    onScreen = ValueNotifier(shown);
    addTearDown(onScreen.dispose);
    final page = CalendarScreen(key: calendar);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: ValueListenableBuilder<bool>(
          valueListenable: onScreen,
          builder: (_, enabled, _) => TickerMode(enabled: enabled, child: page),
        ),
      ),
    );
    await run(tester, () async {
      for (
        var i = 0;
        i < 300 && find.byType(MonthCalendar).evaluate().isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
  }

  Future<void> openMonday(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.chevron_left));
    await run(tester, () => Future<void>.delayed(Duration.zero));
    await tester.tap(
      find.descendant(
        of: find.byType(MonthCalendar),
        matching: find.text('${monday.day}'),
      ),
    );
    await tester.pump();
    await waitForRows(tester);
  }

  testWidgets('re-reading the open day never hides its records', (
    tester,
  ) async {
    await pumpCalendar(tester, shown: true);
    await openMonday(tester);
    expectSolidList(tester, 'before the reload');

    await run(
      tester,
      () => calendar.currentState!.reloadData(),
      () => expectSolidList(tester, 'during a reload with nothing new'),
    );

    // A record that did change is swapped in where it stands.
    expect(find.text('Present - Lecture 1'), findsNothing);
    await run(tester, () async {
      final db = await DBHelper.instance.database;
      await db.insert('attendance_records', {
        'timetable_entry_id': seed,
        'date': DateFormat('yyyy-MM-dd').format(monday),
        'status': 'P',
      });
      await calendar.currentState!.reloadData();
    }, () => expectSolidList(tester, 'during a reload with a new mark'));
    expect(find.text('Present - Lecture 1'), findsOneWidget);
  });

  testWidgets('records loaded off screen are there when the tab opens', (
    tester,
  ) async {
    await pumpCalendar(tester, shown: false);
    // Opens on today, which has no lectures on a Sunday.
    final sunday = DateTime.now().weekday == DateTime.sunday;
    if (!sunday) await waitForRows(tester);

    Future<void> openTab(String when) async {
      onScreen.value = true;
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        expectSolidList(tester, when);
      }
    }

    if (!sunday) await openTab('first visit');
    onScreen.value = true;
    await openMonday(tester);

    // Another semester, picked in Profile while the calendar is off screen.
    onScreen.value = false;
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('semester', 2);
    await run(tester, () => calendar.currentState!.reloadData());
    await openTab('after a semester change');
    expect(find.text('Subject of semester 1'), findsNothing);
    expect(find.text('Subject of semester 2'), findsNWidgets(3));
  });

  testWidgets('switching to the calendar tab keeps its records steady', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      ...settings,
      AppTour.seenKey: true,
      'battery_prompt_shown': true,
    });
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const RootScreen()),
    );

    // Real time passes too, so the re-read after landing gets its answer.
    Future<void> frames(int count, [void Function()? each]) =>
        tester.runAsync(() async {
          for (var i = 0; i < count; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 2));
            await tester.pump(const Duration(milliseconds: 8));
            each?.call();
          }
        });
    void open(int tab) =>
        tester.widget<GlassTabBar>(find.byType(GlassTabBar)).onTabSelected(tab);

    // Past the two-second prebuild of the other tabs, then onto a marked day.
    await frames(400);
    open(1);
    await frames(150);
    await tester.runAsync(() => tester.tap(find.byIcon(Icons.chevron_left)));
    await frames(100);
    await tester.runAsync(
      () => tester.tap(
        find.descendant(
          of: find.byType(MonthCalendar),
          matching: find.text('${monday.day}'),
        ),
      ),
    );
    await frames(150);
    expect(rowOpacities(tester), [1.0, 1.0, 1.0]);

    for (final from in [0, 2]) {
      open(from);
      await frames(150);
      open(1);
      // The slide, the wait after it, the re-read, and well past its fades.
      await frames(200, () {
        final spinner = find.descendant(
          of: find.byType(CalendarScreen),
          matching: find.byType(CircularProgressIndicator),
        );
        expect(spinner, findsNothing, reason: 'from tab $from');
        if (find.byType(CalendarScreen).evaluate().isEmpty) return;
        expect(rowOpacities(tester), everyElement(1.0), reason: 'from $from');
        expect(rows, findsNWidgets(3), reason: 'from tab $from');
      });
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
