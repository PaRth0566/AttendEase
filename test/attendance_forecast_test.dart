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
import 'package:attend_ease/services/pdf_attendance_import_service.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/attendance_chart_palette.dart';
import 'package:attend_ease/utils/attendance_projection.dart';
import 'package:attend_ease/widgets/attendance_history_chart.dart';
import 'package:attend_ease/widgets/attendance_line_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

    await tester.ensureVisible(forecast);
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

    expect(find.text('Timetable'), findsNothing);
    expect(
      find.text('Based on the weekly timetable in Profile.'),
      findsOneWidget,
    );
    final count = find.text('Lecture count');
    await tester.ensureVisible(count);
    await tester.tap(count);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);

    final termEnd = find.text('Term end');
    await tester.ensureVisible(termEnd);
    final termRow = find.ancestor(of: termEnd, matching: find.byType(ListTile));
    final reset = find.byTooltip('Use estimated date');
    final edit = find.byTooltip('Edit term end');
    expect(find.descendant(of: termRow, matching: reset), findsOneWidget);
    expect(find.descendant(of: termRow, matching: edit), findsOneWidget);
    expect(find.text('5 Oct 2026'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(reset);
      for (var i = 0; i < 50 && reset.evaluate().isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
      expect((await service.load()).termEndDay, isNull);
    });
    expect(reset, findsNothing);
    expect(find.textContaining('Estimated'), findsOneWidget);
    expect(
      tester.widget<AttendanceHistoryChart>(chart).geometry.end,
      DateTime(2026, 10, 26),
    );

    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(forecast, findsOneWidget);

    await tester.ensureVisible(forecast);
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
                    projected: [
                      for (final (label, value) in [
                        ('Attend all', 80.0),
                        ('Recent pace', 72.0),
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
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration == theme.tooltipTheme.decoration,
          ),
        );

        await tester.tapAt(point(projectedDay));
        await tester.pump();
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
            findsOneWidget,
          );
        }

        final first = await tester.startGesture(point(firstDay));
        final second = await tester.startGesture(point(lastDay));
        await first.up();
        await second.up();
        await tester.pump();
        expect(appTooltipFor('100% → 70%'), findsOneWidget);
        expect(projected, findsNothing);
      },
    );
  }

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
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();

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

    await tester.tapAt(firstPoint);
    await tester.pump();
    expect(find.textContaining('Algorithms · 7 Sep'), findsOneWidget);
    final first = await tester.startGesture(firstPoint);
    final second = await tester.startGesture(lastPoint);
    await first.moveBy(const Offset(0, -40));
    await second.moveBy(const Offset(0, -40));
    await first.up();
    await second.up();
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

    await tester.dragFrom(firstPoint, const Offset(0, 65));
    await tester.pumpAndSettle();
    expect(position.pixels, lessThan(before));
    expect(find.text('100% → 100%'), findsNothing);
  });
}
