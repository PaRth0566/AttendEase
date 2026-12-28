// "Where you'll finish" on the web dashboard: the projection maths, the
// saved term end, and that the controls drive the third line.
import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/screens/web/web_history_chart.dart';
import 'package:attend_ease/screens/web/web_home_demo.dart';
import 'package:attend_ease/screens/web/web_projection.dart';
import 'package:attend_ease/services/web_report_store.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/utils/attendance_absence.dart';
import 'package:attend_ease/widgets/month_calendar.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Mon..Fri: weekday -> subject per slot.
const _timetable = {
  1: [1, 2],
  2: [2, 1],
  3: [1, 2],
  4: [2, 1],
  5: [1, 2],
};
const _times = ['9:00:00 AM', '11:00:00 AM'];

/// Four weeks from Mon 31 Aug 2026 to Fri 25 Sep. Subject 2 misses every
/// 9:00 lecture, subject 1 misses every fourth one.
WebReport _report({String termEnd = '', String collegeType = 'degree'}) {
  final lectures = <WebLecture>[];
  var n = 0;
  for (var d = DateTime(2026, 8, 31);
      !d.isAfter(DateTime(2026, 9, 25));
      d = DateTime(d.year, d.month, d.day + 1)) {
    for (final (slot, id) in (_timetable[d.weekday] ?? const <int>[]).indexed) {
      n++;
      final absent = id == 2 ? slot == 0 : n % 4 == 0;
      lectures.add(
        WebLecture(
          date: DateFormat('yyyy-MM-dd').format(d),
          subjectId: id,
          time: _times[slot],
          status: absent ? 'A' : 'P',
        ),
      );
    }
  }
  return WebReport(
    studentName: 'Test Student',
    program: 'B.Tech',
    semester: '5',
    academicYear: '2026-27',
    collegeType: collegeType,
    startDate: '2026-08-31',
    endDate: '2026-09-25',
    fileName: 'r.pdf',
    uploadedAt: DateTime(2026, 9, 26),
    source: 'local',
    overallTarget: 75,
    subjects: [
      Subject(id: 1, name: 'Algorithms', requiredPercent: 75, semester: 5),
      Subject(id: 2, name: 'Networks', requiredPercent: 80, semester: 5),
    ],
    lectures: lectures,
    fixedStats: const {},
    termEnd: termEnd,
  );
}

/// Two weeks after the last record: 10 weekdays, two lectures each.
final _end = DateTime(2026, 10, 9);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Projection.build', () {
    test('counts history and the lectures left from the timetable', () {
      final r = _report();
      final pr = Projection.build(report: r, target: 75, end: _end)!;
      final a = r.lectures.where((l) => l.status == 'P').length;
      expect(pr.total, r.lectures.length);
      expect(pr.attended, a);
      expect(pr.from, DateTime(2026, 9, 25));
      expect(pr.left, 20);
      expect(pr.slots.values, ['9:00 AM', '11:00 AM']);
      expect(pr.weekdays, [1, 2, 3, 4, 5]);
    });

    test('attend-all and the miss budget agree with the formula', () {
      final r = _report();
      final pr = Projection.build(report: r, target: 75, end: _end)!;
      expect(
        pr.lines[0].finalPct,
        closeTo((pr.attended + 20) / (pr.total + 20) * 100, 1e-9),
      );
      // Missing exactly maxMiss lands on or above target; one more does not.
      double finish(int miss) => Projection.build(
        report: r,
        target: 75,
        end: _end,
        custom: CustomScenario(countMode: true, missCount: miss),
      )!.lines[2].finalPct;
      final maxMiss = pr.maxMiss!;
      expect(maxMiss, greaterThan(0));
      expect(finish(maxMiss), greaterThanOrEqualTo(75 - 1e-9));
      expect(finish(maxMiss + 1), lessThan(75));
    });

    test('the slider defaults to the budget and spreads misses evenly', () {
      final pr = Projection.build(
        report: _report(),
        target: 75,
        end: _end,
        custom: const CustomScenario(countMode: true),
      )!;
      expect(pr.missCount, pr.maxMiss);
      expect(pr.lines[2].attended, 20 - pr.missCount);
      expect(pr.lines[2].short, 'Miss ${pr.missCount}');
    });

    test('skipping a slot and a weekday drops those lectures only', () {
      final pr = Projection.build(
        report: _report(),
        target: 75,
        end: _end,
        // 9:00 every day (10) plus Friday's 11:00 (2) — the Friday 9:00s
        // are already counted, so 12 in all.
        custom: const CustomScenario(
          skipMinutes: {9 * 60},
          skipWeekdays: {DateTime.friday},
        ),
      )!;
      expect(pr.lines[2].attended, 20 - 12);
      expect(pr.lines[2].label, 'Skip 9:00 AM and Fridays (12 lectures)');
      expect(pr.lines[2].short, 'Skip 9:00 AM + Fri');
    });

    test('one subject uses only its own lectures and target', () {
      final r = _report();
      final pr = Projection.build(
        report: r,
        target: 80,
        end: _end,
        subjectId: 2,
      )!;
      final mine = r.lectures.where((l) => l.subjectId == 2);
      expect(pr.total, mine.length);
      expect(pr.attended, mine.where((l) => l.status == 'P').length);
      expect(pr.left, 10);
      // Networks sits at 40%: even ten straight lectures can't reach 80%.
      expect(pr.maxMiss, lessThan(0));
    });

    test('a simulated day ahead keeps its outcome and the days before it', () {
      final r = _report();
      final plain = Projection.build(report: r, target: 75, end: _end)!;
      // Simulate both lectures on the last day of the window: one absent.
      final slots = r.expectedOn(_end);
      final sim = r.copyWith(
        lectures: [
          ...r.lectures,
          slots[0].withStatus('A'),
          slots[1].withStatus('P'),
        ],
      );
      final pr = Projection.build(report: sim, target: 75, end: _end)!;
      // "So far" is still the report, and every day up to the simulated one
      // still counts; only the two simulated lectures are no longer open.
      expect(pr.from, plain.from);
      expect(pr.total, plain.total);
      expect(pr.left, plain.left - 2);
      expect(pr.simulatedAhead, 2);
      // Attend-all can't undo the simulated absence.
      expect(
        pr.lines[0].finalPct,
        closeTo((pr.attended + 19) / (pr.total + 20) * 100, 1e-9),
      );
      expect(pr.maxMiss, plain.maxMiss! - 1);
    });

    test('date selections skip exact days and ignore saved simulations', () {
      final r = _report();
      final saved = r.expectedOn(_end).first.withStatus('A');
      final report = r.copyWith(lectures: [...r.lectures, saved]);
      final monday = DateTime(2026, 9, 28);
      final plan = AbsencePlan.range(monday, DateTime(2026, 10, 2));
      final range = Projection.build(
        report: report,
        target: 75,
        end: _end,
        custom: CustomScenario(absence: plan),
      )!;
      final specific = Projection.build(
        report: report,
        target: 80,
        end: _end,
        subjectId: 2,
        custom: CustomScenario(
          absence: AbsencePlan.specific([monday, DateTime(2026, 10, 3), _end]),
        ),
      )!;
      expect(range.lines.last.label, 'Skip date range (10 lectures)');
      expect(range.lines.last.attended, 10);
      expect(range.lines.first.attended, 20);
      expect(range.simulatedAhead, 0);
      expect(specific.lines.last.label, 'Skip selected dates (2 lectures)');
      expect(specific.lines.last.attended, 8);
    });

    test('absence summary finds recovery days and shortfalls by subject', () {
      final report = _report();
      final plan = AbsencePlan.specific([DateTime(2026, 9, 28)]);
      final summary = AbsenceImpactSummary.build(
        report: report,
        end: _end,
        plan: plan,
        overallTarget: 69,
        subjects: report.subjects,
        overallOnlyTarget: false,
      );
      expect(summary.schoolDaysMissed, 1);
      expect(summary.overall.missed, 2);
      expect(summary.overall.recoveryDays, 2);
      expect(summary.overall.recoveryDate, DateTime(2026, 9, 30));
      final risky = summary.subjects.first;
      expect(risky.name, 'Networks');
      expect(risky.shortfall, greaterThan(risky.missed));
      final projection = Projection.build(
        report: report,
        target: 80,
        end: _end,
        subjectId: 2,
        custom: CustomScenario(absence: plan),
      )!;
      expect(risky.finalPct, projection.lines.last.finalPct);
    });

    test('lectures the portal has not marked are reported, not counted', () {
      final r = _report();
      final first = r.lectures.first;
      final nu = r.copyWith(
        lectures: [
          WebLecture(
            date: first.date,
            subjectId: first.subjectId,
            time: first.time,
            status: 'NU',
          ),
          ...r.lectures.skip(1),
        ],
      );
      final pr = Projection.build(report: nu, target: 75, end: _end)!;
      expect(pr.pending, 1);
      expect(pr.total, r.lectures.length - 1);
    });

    test('nothing left when the end is on or before the last record', () {
      final pr = Projection.build(
        report: _report(),
        target: 75,
        end: DateTime(2026, 9, 25),
      )!;
      expect(pr.left, 0);
      expect(pr.lines.every((l) => l.points.length == 1), isTrue);
    });
  });

  group('term end', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await WebReportStore.instance.clear();
    });

    test('round-trips through JSON and is absent by default', () {
      expect(_report().toJson().containsKey('termEnd'), isFalse);
      final back = WebReport.fromJson(_report(termEnd: '2026-11-14').toJson());
      expect(back.termEndDay, DateTime(2026, 11, 14));
    });

    test('the store saves and clears it', () async {
      await WebReportStore.instance.save(_report());
      await WebReportStore.instance.setTermEnd(DateTime(2026, 11, 14));
      expect(WebReportStore.instance.report!.termEnd, '2026-11-14');
      await WebReportStore.instance.setTermEnd(null);
      expect(WebReportStore.instance.report!.termEndDay, isNull);
    });
  });

  group('WebProjection', () {
    Future<void> pump(WidgetTester tester, WebReport r) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: WebProjection(report: r, overallTarget: 75),
            ),
          ),
        ),
      );
    }

    testWidgets('starts on the earliest slot, flags an estimated end', (
      tester,
    ) async {
      await pump(tester, _report());
      expect(find.textContaining('Estimated'), findsOneWidget);
      expect(find.textContaining('Skip 9:00 AM ('), findsOneWidget);
      expect(find.text('Attend every lecture'), findsOneWidget);
    });

    testWidgets('warns that the lines rest on the timetable', (tester) async {
      await pump(tester, _report());
      expect(find.textContaining('Check your timetable first.'), findsOneWidget);
      expect(find.textContaining('worked out from your report'), findsOneWidget);
      expect(find.text('Review and correct timetable'), findsOneWidget);

      // Once the user has set their own week, say that instead.
      await pump(
        tester,
        _report().copyWith(
          customTimetable: {
            DateTime.monday: [const TimetableSlot(1, '9:00:00 AM')],
          },
        ),
      );
      expect(find.textContaining('the timetable you edited'), findsOneWidget);
      expect(find.text('Review timetable'), findsOneWidget);
    });

    testWidgets('a saved end date replaces the estimate', (tester) async {
      await pump(tester, _report(termEnd: '2026-10-09'));
      expect(find.textContaining('Estimated'), findsNothing);
      expect(find.text('9 Oct 2026'), findsOneWidget);
      expect(find.byTooltip('Use estimated date'), findsOneWidget);
    });

    testWidgets('date modes require a term end and preview picked absences', (
      tester,
    ) async {
      await pump(tester, _report());
      await tester.tap(find.text('Date range'));
      await tester.pumpAndSettle();
      expect(
        find.text('Set your tentative term end date first'),
        findsOneWidget,
      );
      expect(find.textContaining('Both dates are included.'), findsOneWidget);
      final chooseRange = find.ancestor(
        of: find.text('Pick a date range'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      expect(tester.widget<FilledButton>(chooseRange).onPressed, isNull);

      final now = DateTime.now();
      final tomorrow = DateTime(now.year, now.month, now.day + 1);
      final end = DateTime(now.year, now.month, now.day + 14);
      await pump(
        tester,
        _report(termEnd: DateFormat('yyyy-MM-dd').format(end)).copyWith(
          customTimetable: {
            for (var day = DateTime.monday; day <= DateTime.sunday; day++)
              day: const [
                TimetableSlot(1, '9:00:00 AM'),
                TimetableSlot(2, '11:00:00 AM'),
              ],
          },
        ),
      );
      await tester.tap(find.text('Specific dates'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pick specific dates'));
      await tester.pumpAndSettle();
      final date = find.descendant(
        of: find.byType(MonthCalendar),
        matching: find.text('${tomorrow.day}'),
      );
      await tester.tap(date);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Skip selected dates (2 lectures)'), findsOneWidget);
      expect(find.text('Impact of your planned absence'), findsOneWidget);

      await tester.tap(find.text('Miss a number'));
      await tester.pumpAndSettle();
      expect(find.text('Impact of your planned absence'), findsNothing);
    });

    testWidgets('chips and the slider drive the third line', (tester) async {
      await pump(tester, _report(termEnd: '2026-10-09'));
      await tester.tap(find.text('Fri'));
      await tester.pump();
      expect(
        find.text('Skip 9:00 AM and Fridays (12 lectures)'),
        findsOneWidget,
      );

      await tester.tap(find.text('Miss a number'));
      await tester.pump();
      expect(find.byType(Slider), findsOneWidget);
      expect(find.textContaining(', spread evenly'), findsOneWidget);
    });

    testWidgets('slider value disappears on release or cancellation', (tester) async {
      await pump(tester, _report(termEnd: '2026-10-09'));
      await tester.tap(find.text('Miss a number'));
      await tester.pumpAndSettle();
      final slider = find.byType(Slider);
      await tester.ensureVisible(slider);
      Slider current() => tester.widget<Slider>(slider);
      for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
        for (final cancel in [false, true]) {
          final drag = await tester.startGesture(tester.getCenter(slider), kind: kind);
          await drag.moveBy(const Offset(35, 0));
          await tester.pump();
          expect(current().showValueIndicator, ShowValueIndicator.alwaysVisible);
          final value = current().value;
          if (cancel) {
            await drag.cancel();
          } else {
            await drag.up();
          }
          await tester.pump();
          expect(current().showValueIndicator, ShowValueIndicator.never);
          expect(current().value, value);
        }
      }
      await tester.pumpAndSettle();
    });

    testWidgets('picking a subject rescopes the sentence', (tester) async {
      await pump(tester, _report(termEnd: '2026-10-09'));
      await tester.tap(find.text('Overall'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Networks').last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Even attending every Networks lecture'),
        findsOneWidget,
      );
    });

    testWidgets('Junior College offers overall and subject projections', (
      tester,
    ) async {
      final report = _report(collegeType: 'junior', termEnd: '2026-10-09');
      await pump(tester, report);
      Projection chart() => tester
          .widget<WebProjectionChart>(find.byType(WebProjectionChart))
          .projection;

      expect(find.text('Show'), findsOneWidget);
      expect(chart().total, 40);
      expect(chart().target, 75);
      await tester.tap(find.text('Overall'));
      await tester.pumpAndSettle();
      expect(find.text('Algorithms'), findsOneWidget);
      await tester.tap(find.text('Networks').last);
      await tester.pumpAndSettle();
      expect(chart().total, 20);
      expect(chart().attended, 12);
      expect(chart().left, 10);
      expect(chart().target, isNull);
      expect(chart().maxMiss, isNull);
      expect(
        find.textContaining('applies to overall attendance'),
        findsOneWidget,
      );

      await tester.tap(find.text('Miss a number'));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0);

      await tester.tap(find.text('Networks'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overall').last);
      await tester.pumpAndSettle();
      expect(chart().total, 40);
      expect(chart().target, 75);
    });

    testWidgets('a subject without attendance keeps the selector available', (
      tester,
    ) async {
      final report = _report(collegeType: 'junior');
      await pump(
        tester,
        report.copyWith(
          lectures: report.lectures.where((l) => l.subjectId == 1).toList(),
        ),
      );
      await tester.tap(find.text('Overall'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Networks').last);
      await tester.pumpAndSettle();
      expect(find.byType(WebProjectionChart), findsNothing);
      expect(
        find.text('There is no recorded attendance for Networks yet.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Networks'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overall').last);
      await tester.pumpAndSettle();
      expect(find.byType(WebProjectionChart), findsOneWidget);
    });

    Future<Offset Function(int)> pumpRangeChart(WidgetTester tester) async {
      final dates = ['2026-09-21', '2026-09-22', '2026-09-23'];
      final report = _report().copyWith(
        customTimetable: const {
          DateTime.friday: [TimetableSlot(1, '9:00:00 AM')],
        },
        lectures: [
          for (final (i, date) in dates.indexed)
            WebLecture(
              date: date,
              subjectId: 1,
              time: '9:00 AM',
              status: i == 1 ? 'A' : 'P',
            ),
        ],
      );
      final projection = Projection.build(
        report: report,
        target: 75,
        end: DateTime(2026, 9, 25),
      )!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 340,
                height: 260,
                child: WebProjectionChart(projection: projection),
              ),
            ),
          ),
        ),
      );
      final chart = tester.getRect(find.byType(WebProjectionChart));
      // Four days on the x-axis, from the first record to the end date.
      final dayWidth = (chart.width - 42 - 8) / 4;
      return (index) => chart.topLeft + Offset(42.0 + index * dayWidth, 125);
    }

    testWidgets('one finger scrubs the overall chart one date at a time', (
      tester,
    ) async {
      final point = await pumpRangeChart(tester);
      final finger = await tester.startGesture(point(0));
      await finger.moveTo(point(1));
      await tester.pumpAndSettle();
      expect(find.text('Tue 22 Sep'), findsOneWidget);
      expect(find.text('50.0%'), findsOneWidget);
      expect(find.text('−50%'), findsNothing);

      await finger.moveTo(point(2));
      await tester.pumpAndSettle();
      expect(find.text('Wed 23 Sep'), findsOneWidget);
      expect(find.text('66.7%'), findsOneWidget);
      expect(find.text('+16.67%'), findsNothing);
      await finger.up();
      await tester.pump();
      expect(find.text('Wed 23 Sep'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('two fingers compare until the last finger lifts', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final point = await pumpRangeChart(tester);

      await tester.tapAt(point(2));
      await tester.pumpAndSettle();
      expect(find.text('+16.67%'), findsNothing);
      await tester.tapAt(point(1));
      await tester.pumpAndSettle();
      expect(find.text('Tue 22 Sep'), findsNothing);
      expect(find.text('+16.67%'), findsNothing);

      final first = await tester.startGesture(point(2));
      final second = await tester.startGesture(point(1));
      await tester.pump();
      expect(find.text('+16.67%'), findsOneWidget);
      expect(find.text('50% → 66.7%'), findsOneWidget);
      expect(find.text('22 Sep – 23 Sep'), findsOneWidget);

      await first.moveTo(point(0));
      await tester.pump();
      expect(find.text('+16.67%'), findsNothing);
      expect(find.text('−50%'), findsOneWidget);
      expect(find.text('100% → 50%'), findsOneWidget);

      await first.up();
      await tester.pump();
      expect(find.text('−50%'), findsOneWidget);
      await second.up();
      await tester.pump();
      expect(find.text('−50%'), findsNothing);

      final single = await tester.startGesture(point(4));
      await tester.pump();
      expect(find.text('−50%'), findsNothing);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.textContaining('projected'), findsOneWidget);
      await single.cancel();
      await tester.pump();
      expect(find.textContaining('projected'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('landing preview uses the same touch gestures', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: SizedBox(width: 440, child: WebHomeInsights()),
              ),
            ),
          ),
        ),
      );
      final finder = find.byType(WebHistoryChart);
      final chart = tester.widget<WebHistoryChart>(finder);
      final origin = tester.getTopLeft(finder);
      final firstDay = chart.history.first.day;
      final lastDay = chart.history.last.day;
      Offset position(DateTime day) =>
          origin + Offset(chart.geometry.x(day), 90);
      final format = DateFormat('d MMM');
      final range = find.text(
        '${format.format(firstDay)} – ${format.format(lastDay)}',
      );

      final finger = await tester.startGesture(position(firstDay));
      await finger.moveTo(position(lastDay));
      await tester.pumpAndSettle();
      expect(
        find.text(DateFormat('EEE d MMM').format(lastDay)),
        findsOneWidget,
      );
      expect(range, findsNothing);

      await finger.up();
      await tester.pump();
      expect(find.text(DateFormat('EEE d MMM').format(lastDay)), findsNothing);
      final first = await tester.startGesture(position(firstDay));
      final second = await tester.startGesture(position(lastDay));
      await tester.pump();
      expect(range, findsOneWidget);
      await second.up();
      await first.up();
      await tester.pump();
      expect(range, findsNothing);

      final scrollable = find.byType(Scrollable).first;
      final scrollPosition = tester.state<ScrollableState>(scrollable).position;
      await tester.dragFrom(position(firstDay), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(scrollPosition.pixels, greaterThan(0));
      expect(range, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
