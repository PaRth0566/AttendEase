import 'package:attend_ease/database/attendance_dao.dart';
import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/database/timetable_dao.dart';
import 'package:attend_ease/models/attendance_point.dart';
import 'package:attend_ease/models/timetable_entry.dart';
import 'package:attend_ease/router/app_router.dart';
import 'package:attend_ease/screens/dashboard/attendance_forecast_screen.dart';
import 'package:attend_ease/screens/dashboard/dashboard_screen.dart';
import 'package:attend_ease/screens/report/subject_detail_screen.dart';
import 'package:attend_ease/services/app_refresh_bus.dart';
import 'package:attend_ease/services/attendance_forecast_service.dart';
import 'package:attend_ease/services/cloud_sync_service.dart';
import 'package:attend_ease/services/pdf_attendance_import_service.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/container_transform.dart';
import 'package:attend_ease/theme/attendance_chart_palette.dart';
import 'package:attend_ease/utils/attendance_projection.dart';
import 'package:attend_ease/utils/forecast_plan.dart';
import 'package:attend_ease/widgets/attendance_history_chart.dart';
import 'package:attend_ease/widgets/attendance_absence_controls.dart';
import 'package:attend_ease/widgets/attendance_line_chart.dart';
import 'package:attend_ease/widgets/glass_menu_picker.dart';
import 'package:attend_ease/widgets/glass_tip.dart';
import 'package:attend_ease/widgets/liquid_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:table_calendar/table_calendar.dart';

/// `tester.ensureVisible` stops at the top of the viewport, which is behind the
/// glass title bar. Half way down is clear of it.
Future<void> bringIntoView(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const semester = 3;
  const lectureTime = '9:00:00 AM';
  const subjectName = 'Algorithms';
  const firstDay = '2026-09-07';
  const lastDay = '2026-09-14';
  const service = AttendanceForecastService();
  final dao = AttendanceDao();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'attendance_forecast_test.db';
  });

  Future<void> importReport(String lastStatus) async {
    await PdfAttendanceImportService().replaceSemesterFromParsedPdf(
      semester: semester,
      data: {
        'subjects': [subjectName],
        'attendanceRecords': [
          for (final (date, status) in [(firstDay, 'P'), (lastDay, lastStatus)])
            {
              'date': date,
              'subject': subjectName,
              'status': status,
              'time': lectureTime,
            },
        ],
        'inferredTimetable': {
          DateTime.monday: [subjectName],
        },
      },
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({'semester': semester});
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(
      '${await getDatabasesPath()}/${DBHelper.databaseFileName}',
    );
    await importReport('A');
  });

  test(
    'Only explicitly selected semester end dates are eligible for backup',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final firstKey = 'forecast_term_end_$semester';
      final otherKey = 'forecast_term_end_${semester + 1}';
      expect((await service.load()).termEndDay, isNull);
      expect(prefs.containsKey(firstKey), isFalse);

      await service.setTermEnd(semester, DateTime(2026, 9, 28));
      await service.setTermEnd(semester + 1, DateTime(2027, 3, 9));
      expect(CloudSyncService.isPrefKeyAllowed(firstKey), isTrue);
      expect(CloudSyncService.isPrefKeyAllowed(otherKey), isTrue);
      expect(
        CloudSyncService.isPrefKeyAllowed('forecast_timetable_$semester'),
        isFalse,
      );
      expect(prefs.getString(firstKey), '2026-09-28');
      expect(prefs.getString(otherKey), '2027-03-09');

      await service.setTermEnd(semester, null);
      expect(prefs.containsKey(firstKey), isFalse);
      expect(prefs.getString(otherKey), '2027-03-09');
      expect((await service.load()).termEndDay, isNull);
    },
  );

  test('verified cloud restore keeps semester dates, clears resets and preserves pending edits', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('forecast_term_end_3', '2026-09-20');
    await prefs.setString('forecast_term_end_5', '2026-10-11');
    await prefs.setString('pending_forecast_term_end_5', '2026-10-11');

    await CloudSyncService.restoreForecastDates(prefs, {
      'forecast_term_end_3': '2026-09-20',
      'forecast_term_end_4': '2027-03-10',
    }, {
      '3': null,
      '4': '2027-03-15',
      '5': '2026-10-02',
    });

    expect(prefs.containsKey('forecast_term_end_3'), isFalse);
    expect(prefs.getString('forecast_term_end_4'), '2027-03-15');
    expect(prefs.getString('forecast_term_end_5'), '2026-10-11');
  });

  test(
    'uses the app timetable and preserves lecture times and term settings',
    () async {
      final report = await service.load();
      expect(report.lectures.map((row) => row.time), everyElement(lectureTime));
      expect(report.weeklySlots[DateTime.monday]!.single.time, lectureTime);
      final subject = report.subjects.single;
      final stored = await dao.getAttendanceHistoryForSubject(subject.id!);
      await dao.upsertAttendance(
        timetableId: stored.first['timetable_entry_id'] as int,
        date: lastDay,
        status: 'P',
        source: 'manual',
        originalStatus: 'A',
      );
      await service.setTermEnd(semester, DateTime(2026, 9, 28));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'forecast_timetable_$semester',
        '{"5":[{"s":${subject.id},"t":"11:00:00 AM"}]}',
      );
      final edited = await service.load();
      expect(edited.lectures.map((row) => row.time), everyElement(lectureTime));
      expect(edited.lectures.map((row) => row.status), ['P', 'P']);
      expect(edited.termEndDay, DateTime(2026, 9, 28));
      expect(edited.weeklySlots.keys, [DateTime.monday]);

      final timetableDao = TimetableDao();
      await timetableDao.deleteEntriesForDay(DateTime.monday, semester);
      await timetableDao.insertEntry(
        TimetableEntry(
          dayOfWeek: DateTime.friday,
          subjectId: subject.id!,
          lectureOrder: 1,
        ),
      );
      final rescheduled = await service.load();
      expect(rescheduled.weeklySlots.keys, [DateTime.friday]);
      final friday = DateTime(2026, 9, 18);
      final upcoming = rescheduled.expectedBetween(
        DateTime(2026, 9, 14),
        friday,
      );
      final calendar = await dao.getDaySchedule('2026-09-18', semester);
      expect(
        upcoming.map((row) => row.subjectId),
        calendar.map((row) => row['subject_id']),
      );
      expect(upcoming.single.time, isEmpty);

      await timetableDao.deleteEntriesForDay(DateTime.friday, semester);
      expect((await service.load()).weeklySlots, isEmpty);

      await prefs.setInt('semester', 4);
      final nextTerm = await service.load();
      expect(nextTerm.lectures, isEmpty);
      expect(nextTerm.termEndDay, isNull);
    },
  );

  test('opens an existing v8 report with an untimed timetable', () async {
    final db = await DBHelper.instance.database;
    await db.execute('ALTER TABLE attendance_records DROP COLUMN lecture_time');
    await db.setVersion(8);
    await DBHelper.resetForTest();

    final report = await service.load();
    expect(report.lectures.map((row) => row.time), everyElement(isEmpty));
    expect(report.lectures.map((row) => row.status), ['P', 'A']);
    final projection = Projection.build(
      report: report,
      target: report.overallTarget,
      end: DateTime(2026, 9, 28),
    )!;
    expect(projection.pct, 50);
    expect(projection.left, 2);
    expect(projection.slots, isEmpty);
  });

  Future<void> pumpPage(WidgetTester tester, Widget app, Finder ready) async {
    tester.view.physicalSize = const Size(390, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(app);
      for (var i = 0; i < 50 && ready.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(ready, findsOneWidget);
  }

  Map<int, List<Path>> paintedLines(WidgetTester tester) {
    final finder = find.byType(AttendanceHistoryChart);
    final chart = tester.widget<AttendanceHistoryChart>(finder);
    final canvas = TestRecordingCanvas();
    chart.chart(null, null).paint(canvas, tester.getSize(finder));
    final paths = <int, List<Path>>{};
    for (final record in canvas.invocations) {
      final call = record.invocation;
      if (call.memberName != #drawPath) continue;
      final [Path path, Paint paint] = call.positionalArguments;
      (paths[paint.color.toARGB32()] ??= []).add(path);
    }
    return paths;
  }

  testWidgets('many lecture times stay compact until the picker opens', (
    tester,
  ) async {
    const times = [
      '7:00:00 AM',
      '8:00:00 AM',
      '10:20:00 AM',
      '11:20:00 AM',
      '12:00:00 PM',
      '1:30:00 PM',
      '3:45:00 PM',
      '6:00:00 PM',
    ];
    final subjects = [
      for (var index = 0; index < times.length; index++) 'Subject $index',
    ];
    await tester.runAsync(() async {
      await TimetableDao().deleteEntriesForDay(DateTime.monday, semester);
      await PdfAttendanceImportService().replaceSemesterFromParsedPdf(
        semester: semester,
        data: {
          'subjects': subjects,
          'attendanceRecords': [
            for (final date in [firstDay, lastDay])
              for (final (index, time) in times.indexed)
                {
                  'subject': subjects[index],
                  'date': date,
                  'time': time,
                  'status': 'P',
                },
          ],
          'inferredTimetable': {DateTime.monday: subjects},
        },
      );
    });
    final chart = find.byType(AttendanceLineChart);
    await pumpPage(
      tester,
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const AttendanceForecastScreen(),
      ),
      chart,
    );
    tester.view.physicalSize = const Size(320, 740);
    await tester.pumpAndSettle();
    // Same colours as every other screen.
    expect(
      Theme.of(tester.element(chart)).cardTheme.color,
      AppTheme.lightTheme.cardTheme.color,
    );

    final weekly = find.text('Every week');
    await bringIntoView(tester, weekly);
    await tester.tap(weekly);
    await tester.pumpAndSettle();
    final choose = find.text('Choose times');
    expect(find.widgetWithText(OutlinedButton, 'Mon'), findsOneWidget);
    // Nothing is planned until the student picks something.
    expect(find.text('No times selected'), findsOneWidget);
    expect(tester.widget<AttendanceLineChart>(chart).projected, hasLength(2));
    expect(find.text('6:00 PM'), findsNothing);
    await bringIntoView(tester, choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.text('Morning'), findsOneWidget);
    expect(find.text('Afternoon'), findsOneWidget);
    expect(find.text('Evening'), findsOneWidget);
    final evening = find.text('6:00 PM');
    await bringIntoView(tester, evening);
    await tester.tap(evening);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply (1)'));
    await tester.pumpAndSettle();
    expect(find.text('6:00 PM'), findsOneWidget);
    expect(
      tester.widget<AttendanceLineChart>(chart).projected.last.short,
      'Skip 6:00 PM',
    );

    // The verdict that appeared may have moved it.
    await bringIntoView(tester, choose);
    await tester.pumpAndSettle();
    await tester.tap(choose);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AttendanceLineChart>(chart).projected.last.short,
      'Skip 6:00 PM',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a date range updates the Android forecast and subject summary', (
    tester,
  ) async {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month, now.day + 1);
    final last = DateTime(now.year, now.month, now.day + 7);
    await service.setTermEnd(semester, last);
    final chart = find.byType(AttendanceLineChart);
    await pumpPage(
      tester,
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const AttendanceForecastScreen(),
      ),
      chart,
    );
    final mode = find.text('A trip');
    tester.view.physicalSize = const Size(320, 740);
    await tester.pumpAndSettle();
    for (final option in ['Some days', 'A trip', 'Every week', 'A number']) {
      expect(find.text(option), findsOneWidget);
    }
    await bringIntoView(tester, mode);
    await tester.pumpAndSettle();
    await tester.tap(mode);
    await tester.pump();
    final reveal = tester
        .widget<AttendanceLineChart>(find.byType(AttendanceLineChart))
        .scenarioReveal!;
    expect(reveal.value, 0);
    await tester.pump(const Duration(milliseconds: 150));
    expect(reveal.value, allOf(greaterThan(0), lessThan(1)));
    await tester.pumpAndSettle();
    expect(reveal.value, 1);
    expect(find.textContaining('Both dates are included.'), findsOneWidget);
    final picker = find.text('Pick a date range');
    await bringIntoView(tester, picker);
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final dialog = find.byType(AbsenceCalendarDialog);
    expect(dialog, findsOneWidget);
    final calendar = find.byType(TableCalendar<void>);
    expect(tester.getSize(calendar).height, lessThan(370));
    Finder day(DateTime date) =>
        find.descendant(of: calendar, matching: find.text('${date.day}'));
    await tester.tap(day(first));
    await tester.pumpAndSettle();
    expect(find.text('Tap the last day off'), findsOneWidget);
    if (first.month != last.month) {
      await tester.tap(
        find.descendant(
          of: calendar,
          matching: find.byIcon(Icons.chevron_right),
        ),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(day(last));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply range'));
    await tester.pump();
    final colors = attendanceSeriesColors(Brightness.light)
        .map((color) => color.toARGB32());
    final atStart = paintedLines(tester);
    for (final color in colors) {
      expect(atStart[color], isNull);
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final partway = paintedLines(tester);
    await tester.pumpAndSettle();
    final finished = paintedLines(tester);
    for (final color in colors) {
      expect(partway[color] ?? const <Path>[], isNotEmpty);
      expect(finished[color]!.length, greaterThan(partway[color]!.length));
    }
    expect(
      tester.widget<AttendanceLineChart>(chart).projected.last.label,
      'Skip date range (1 lecture)',
    );
    // The answer, right under the choice that led to it, below the graph.
    final verdict = find.text('Careful with $subjectName');
    final question = find.text('Can I take time off?');
    expect(verdict, findsNothing);
    final result = find.textContaining('This assumes you attend everything');
    expect(
      tester.getBottomLeft(question).dy,
      lessThan(tester.getTopLeft(result).dy),
    );
    expect(
      tester.getBottomLeft(chart).dy,
      lessThan(tester.getTopLeft(question).dy),
    );
    final details = find.text('See every subject');
    await bringIntoView(tester, details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('End of term with this plan'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final scope = find.byType(GlassMenuPicker<int>);
    await bringIntoView(tester, scope);
    await tester.pumpAndSettle();
    await tester.tap(scope);
    await tester.pumpAndSettle();
    await tester.tap(find.text(subjectName).hitTestable().last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<AttendanceLineChart>(chart).projected.last.label,
      'Skip date range (1 lecture)',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Overall Attendance button opens a separate live forecast', (
    tester,
  ) async {
    await service.setTermEnd(semester, DateTime(2026, 10, 5));
    final tour = ShowcaseView.register();
    addTearDown(tour.unregister);
    final router = GoRouter(
      navigatorKey: AppRouter.rootNavigatorKey,
      initialLocation: '/app/dashboard',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, _) =>
              const PopScope(canPop: false, child: DashboardScreen()),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/app/dashboard',
                  builder: (_, _) => const SizedBox.shrink(),
                  routes: [AppRouter.attendanceForecastRoute],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    final chart = find.byType(AttendanceHistoryChart);
    final forecast = find.text(attendanceForecastLabel);
    await pumpPage(
      tester,
      MaterialApp.router(theme: AppTheme.darkTheme, routerConfig: router),
      forecast,
    );
    final overallCard = find.ancestor(
      of: find.textContaining('Overall Attendance', findRichText: true).first,
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: overallCard, matching: forecast),
      findsOneWidget,
    );
    expect(find.text('Features'), findsNothing);
    expect(
      find.ancestor(of: forecast, matching: find.byType(TextButton)),
      findsOneWidget,
    );
    expect(chart, findsNothing);

    await bringIntoView(tester, forecast);
    await tester.runAsync(() async {
      await tester.tap(forecast);
      await tester.pump();
      for (var i = 0; i < 50 && chart.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    final page = find.byType(AttendanceForecastScreen);
    expect(page, findsOneWidget);
    expect(find.descendant(of: page, matching: chart), findsOneWidget);
    expect(find.byType(DashboardScreen), findsNothing);
    expect(find.textContaining('Check your timetable first'), findsNothing);
    final chartCard = find.ancestor(of: chart, matching: find.byType(Card));
    final legend = find.descendant(
      of: chartCard,
      matching: find.text('So far'),
    );
    expect(legend, findsOneWidget);
    expect(
      tester.getBottomLeft(legend).dy,
      lessThan(tester.getTopLeft(chart).dy),
    );
    expect(tester.widget<AttendanceHistoryChart>(chart).history.last.pct, 50);
    await tester.runAsync(() async {
      await importReport('P');
      AppRefreshBus.instance.refreshAll();
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        if (tester.widget<AttendanceHistoryChart>(chart).history.last.pct ==
            100) {
          break;
        }
      }
    });
    expect(tester.widget<AttendanceHistoryChart>(chart).history.last.pct, 100);

    await tester.runAsync(() async {
      final subject = (await service.load()).subjects.single;
      final records = await dao.getAttendanceHistoryForSubject(subject.id!);
      final entryId =
          records.firstWhere(
                (row) => row['date'] == lastDay,
              )['timetable_entry_id']
              as int;
      await dao.upsertAttendance(
        timetableId: entryId,
        date: lastDay,
        status: 'A',
        source: 'manual',
      );
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        if (tester.widget<AttendanceHistoryChart>(chart).history.last.pct ==
            50) {
          break;
        }
      }
    });
    expect(tester.widget<AttendanceHistoryChart>(chart).history.last.pct, 50);

    final count = find.text('A number');
    await bringIntoView(tester, count);
    await tester.tap(count);
    await tester.pumpAndSettle();
    expect(find.byType(LiquidSlider), findsOneWidget);

    final termEnd = find.text('Term ends 5 Oct 2026');
    await bringIntoView(tester, termEnd);
    await tester.pumpAndSettle();
    final reset = find.byTooltip('Use an estimated date');
    expect(reset, findsOneWidget);
    expect(find.text('Change'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(reset);
      for (var i = 0; i < 50 && reset.evaluate().isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
      expect((await service.load()).termEndDay, isNull);
    });
    expect(reset, findsNothing);
    expect(find.textContaining('We\'re guessing 26 Oct 2026'), findsOneWidget);
    expect(
      tester.widget<AttendanceHistoryChart>(chart).geometry.end,
      DateTime(2026, 10, 26),
    );

    final pickEnd = find.text('Set date');
    await bringIntoView(tester, pickEnd);
    await tester.tap(pickEnd);
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Closing shrinks the page back into the button that opened it.
    final morph = find.ancestor(
      of: page,
      matching: find.byType(ContainerTransformTransition),
    );
    expect(morph, findsOneWidget);
    final button = tester.widget<ContainerTransformTransition>(morph).origin;
    expect(button.rect.width, lessThan(390));
    final closing = tester.getSize(
      find.descendant(of: morph, matching: find.byType(Material)).first,
    );
    expect(closing.height, inExclusiveRange(button.rect.height, 780));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(forecast, findsOneWidget);

    await bringIntoView(tester, forecast);
    await tester.runAsync(() async {
      await tester.tap(forecast);
      await tester.pump();
      for (var i = 0; i < 50 && chart.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(forecast, findsOneWidget);
  });

  for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    testWidgets(
      'forecast tooltips follow the ${theme.brightness.name} app theme',
      (tester) async {
        final firstDay = DateTime(2026, 9, 7);
        final lastDay = DateTime(2026, 9, 14);
        final projectedDay = DateTime(2026, 9, 21);
        final chart = find.byType(AttendanceHistoryChart);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 320,
                  height: 240,
                  child: AttendanceLineChart(
                    history: [ProjPoint(firstDay, 100), ProjPoint(lastDay, 70)],
                    target: 75,
                    to: projectedDay,
                    projectedNames: const ['Attend all', 'Recent pace'],
                    projected: [
                      for (final (label, value) in [
                        ('Attend all', 80.0),
                        ('30-day pace', 72.0),
                        ('Custom', 65.0),
                      ])
                        ProjLine(label, label, [
                          ProjPoint(lastDay, 70),
                          ProjPoint(projectedDay, value),
                        ], 1),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final widget = tester.widget<AttendanceHistoryChart>(chart);
        final origin = tester.getTopLeft(chart);
        Offset point(DateTime day) =>
            origin +
            Offset(widget.geometry.x(day), widget.geometry.plot.center.dy);
        Finder appTooltipFor(String text) => find.ancestor(
          of: find.text(text),
          matching: find.byType(LiquidPane),
        );

        final finger = await tester.startGesture(point(lastDay));
        await finger.moveTo(point(projectedDay));
        await tester.pumpAndSettle();
        final projected = appTooltipFor('Mon 21 Sep · Projected');
        expect(projected, findsOneWidget);
        for (final color in attendanceSeriesColors(theme.brightness)) {
          expect(
            find.descendant(
              of: projected,
              matching: find.byWidgetPredicate(
                (widget) => widget is Container && widget.color == color,
              ),
            ),
            // Two dashes, as the graph draws a forecast.
            findsNWidgets(2),
          );
        }

        // The graph's legend, inside the tooltip.
        for (final (label, value) in [
          ('Attend all', '80.0%'),
          ('Recent pace', '72.0%'),
          ('Custom', '65.0%'),
        ]) {
          for (final text in [label, value]) {
            expect(
              find.descendant(of: projected, matching: find.text(text)),
              findsOneWidget,
            );
          }
        }

        await finger.up();
        await tester.pumpAndSettle();
        expect(projected, findsNothing);

        final first = await tester.startGesture(point(firstDay));
        final second = await tester.startGesture(point(lastDay));
        await tester.pumpAndSettle();
        final comparison = appTooltipFor('100% → 70%');
        expect(comparison, findsOneWidget);
        await first.up();
        await tester.pumpAndSettle();
        expect(comparison, findsOneWidget);
        await second.up();
        await tester.pumpAndSettle();
        expect(comparison, findsNothing);
        expect(projected, findsNothing);
      },
    );
  }

  group('a graph\'s tip keeps out from under the fingers', () {
    const room = Rect.fromLTRB(0, 40, 360, 800);
    const size = Size(200, 70);
    Rect place(Offset at, List<Offset> fingers, {Size size = size}) =>
        tipClearOfFingers(
          wants: at & size,
          fingers: fingers,
          room: room,
          screenTop: 4,
        );

    test('it stays by the line while the finger is lower', () {
      const at = Offset(80, 300);
      expect(place(at, const []), at & size);
      expect(place(at, const [Offset(180, 420)]), at & size);
    });

    test('it rises above the highest finger', () {
      final tip = place(const Offset(80, 300), const [
        Offset(120, 330),
        Offset(240, 280),
      ]);
      expect(tip.left, 80);
      expect(tip.bottom, 280 - tipFingerClearance);
    });

    test('with no room above, it goes beside or over the status bar', () {
      final beside = place(const Offset(0, 60), const [Offset(60, 110)]);
      expect(beside.left, greaterThan(60 + 24));
      expect(beside.right, lessThanOrEqualTo(room.right));
      final mirrored = place(const Offset(160, 60), const [Offset(300, 110)]);
      expect(mirrored.right, lessThan(300 - 24));
      expect(mirrored.left, greaterThanOrEqualTo(room.left));
      final wide = place(
        const Offset(20, 60),
        const [Offset(180, 110)],
        size: const Size(300, 70),
      );
      expect(wide.top, 4);
      expect(wide.bottom, lessThan(110));
    });

    testWidgets('all over the graph, as they move', (tester) async {
      final history = [
        for (final (week, pct) in const [100.0, 60.0, 85.0, 97.0].indexed)
          ProjPoint(DateTime(2026, 9, 7 + week * 7), pct),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Center(
            child: SizedBox(
              width: 330,
              height: 200,
              child: AttendanceLineChart(history: history),
            ),
          ),
        ),
      );
      final chart = find.byType(AttendanceHistoryChart);
      final plot = tester
          .widget<AttendanceHistoryChart>(chart)
          .geometry
          .plot
          .shift(tester.getTopLeft(chart));
      Rect tip() => tester.getRect(find.byType(LiquidPane));

      final finger = await tester.startGesture(plot.center);
      await finger.moveBy(const Offset(30, 0));
      for (final x in [0.02, 0.35, 0.65, 0.98]) {
        for (final y in [0.0, 0.5, 1.0]) {
          final at = plot.topLeft + Offset(plot.width * x, plot.height * y);
          await finger.moveTo(at);
          await tester.pumpAndSettle();
          expect(tip().bottom, lessThanOrEqualTo(at.dy - 39.9));
        }
      }
      // Lifting it does not drop the tip on the way out.
      await finger.moveTo(plot.topCenter);
      await tester.pumpAndSettle();
      final bottom = tip().bottom;
      await finger.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tip().bottom, closeTo(bottom, 0.5));
      await tester.pumpAndSettle();
      expect(find.byType(LiquidPane), findsNothing);

      final first = await tester.startGesture(
        plot.topLeft + const Offset(4, 90),
      );
      final second = await tester.startGesture(plot.topRight);
      await tester.pumpAndSettle();
      expect(find.byType(GlassRangeTip), findsOneWidget);
      expect(tip().bottom, lessThanOrEqualTo(plot.top - 39.9));
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(find.byType(LiquidPane), findsNothing);
    });
  });

  testWidgets('the subject chart reveals its solid history line', (tester) async {
    final history = [
      ProjPoint(DateTime(2026, 9, 7), 100),
      ProjPoint(DateTime(2026, 9, 14), 50),
    ];
    Widget page({bool disableAnimations = false}) => MaterialApp(
      theme: AppTheme.lightTheme,
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: Center(
          child: SizedBox(
            width: 320,
            height: 140,
            child: AttendanceLineChart(history: history, animateHistory: true),
          ),
        ),
      ),
    );
    final color = attendanceSeriesColors(Brightness.light).first.toARGB32();
    await tester.pumpWidget(page());
    expect(paintedLines(tester)[color], isNull);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final partial = paintedLines(tester)[color]!.single.getBounds();
    await tester.pumpAndSettle();
    final full = paintedLines(tester)[color]!.single.getBounds();
    expect(partial.left, full.left);
    expect(partial.right, lessThan(full.right));

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page(disableAnimations: true));
    expect(paintedLines(tester)[color]!.single.getBounds(), full);
  });

  testWidgets('the subject chart compares dates without scrolling the page', (
    tester,
  ) async {
    final subject = (await tester.runAsync(
      () => service.load(),
    ))!.subjects.single;
    final finder = find.byType(AttendanceHistoryChart);
    await pumpPage(
      tester,
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: SubjectDetailScreen(subject: subject),
      ),
      finder,
    );
    await bringIntoView(tester, finder);
    await tester.pumpAndSettle();

    expect(
      tester.widget<AttendanceLineChart>(find.byType(AttendanceLineChart))
          .animateHistory,
      isTrue,
    );
    final chart = tester.widget<AttendanceHistoryChart>(finder);
    final origin = tester.getTopLeft(finder);
    Offset point(ProjPoint record) =>
        origin +
        Offset(chart.geometry.x(record.day), chart.geometry.plot.center.dy);
    final firstPoint = point(chart.history.first);
    final lastPoint = point(chart.history.last);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final before = position.pixels;

    final finger = await tester.startGesture(lastPoint);
    await finger.moveTo(firstPoint);
    await tester.pumpAndSettle();
    final dateTip = find.text('7 Sep');
    expect(dateTip, findsOneWidget);
    await finger.cancel();
    await tester.pumpAndSettle();
    expect(dateTip, findsNothing);
    final first = await tester.startGesture(firstPoint);
    final second = await tester.startGesture(lastPoint);
    await first.moveBy(const Offset(0, -40));
    await second.moveBy(const Offset(0, -40));
    await tester.pumpAndSettle();
    expect(position.pixels, before);
    expect(find.text('100% → 50%'), findsOneWidget);

    await tester.runAsync(() async {
      final records = await dao.getAttendanceHistoryForSubject(subject.id!);
      final record = records.firstWhere((row) => row['date'] == lastDay);
      await dao.upsertAttendance(
        timetableId: record['timetable_entry_id'] as int,
        date: lastDay,
        status: 'P',
        source: 'manual',
      );
      for (
        var i = 0;
        i < 50 && find.text('100% → 100%').evaluate().isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    expect(find.text('100% → 100%'), findsOneWidget);

    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    expect(find.text('100% → 100%'), findsNothing);

    await tester.dragFrom(firstPoint, const Offset(0, 65));
    await tester.pumpAndSettle();
    expect(position.pixels, lessThan(before));
    expect(find.text('100% → 100%'), findsNothing);
  });

  group('plan verdicts', () {
    // Mondays: one lecture attended, one missed, three still to come.
    Future<PlanOutcome> plan(Set<int> weekdays, {double target = 50}) async {
      final report = await service.load();
      return PlanOutcome.fromScenario(
        report: report,
        end: DateTime(2026, 10, 5),
        target: target,
        subjects: report.subjects,
        scenario: CustomScenario(skipWeekdays: weekdays),
      )!;
    }

    test('budgets match what a subject can still miss', () async {
      final report = await service.load();
      final budget = SubjectBudget.build(
        report: report,
        subjects: report.subjects,
        end: DateTime(2026, 10, 5),
      ).single;
      // 4 of 5 is 80%, so a 70% target leaves room for none: 3 of 5 is 60%.
      expect((budget.left, budget.target, budget.maxMiss), (3, 70, 0));
    });

    test('says no, and how many to keep, when overall falls short', () async {
      final outcome = await plan({DateTime.monday});
      expect(outcome.missed, 3);
      expect(outcome.finalPercent, 20);
      expect(outcome.verdict, PlanVerdict.overallShort);
      expect(outcome.shortfall, 2);
    });

    test('flags a subject even when overall is fine', () async {
      final outcome = await plan({DateTime.monday}, target: 20);
      expect(outcome.verdict, PlanVerdict.subjectsShort);
      expect(outcome.subjects.single.name, subjectName);
    });

    test('separates no classes from a target that was already lost', () async {
      expect((await plan({DateTime.friday})).verdict, PlanVerdict.noClasses);
      expect(
        (await plan({DateTime.friday}, target: 90)).verdict,
        PlanVerdict.outOfReach,
      );
    });
  });
}
