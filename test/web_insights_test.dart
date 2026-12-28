// The web dashboard's "What stands out", "Term at a glance" and "Each subject
// over time" sections.
import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/screens/web/web_history_chart.dart';
import 'package:attend_ease/screens/web/web_insights.dart';
import 'package:attend_ease/screens/web/web_palette.dart';
import 'package:attend_ease/services/web_report_store.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/app_tooltip.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

/// Six weeks, Mon–Fri, three subjects in fixed slots:
/// 1 Algorithms always attended, 2 Networks missed every Friday,
/// 3 Compilers missed every other lecture.
WebReport _report({String termEnd = '2026-10-02'}) {
  const slots = [(1, '9:00:00 AM'), (2, '11:00:00 AM'), (3, '2:00:00 PM')];
  final lectures = <WebLecture>[];
  var n = 0;
  for (var d = DateTime(2026, 8, 17);
      !d.isAfter(DateTime(2026, 9, 25));
      d = DateTime(d.year, d.month, d.day + 1)) {
    if (d.weekday > 5) continue;
    for (final (id, time) in slots) {
      final absent = switch (id) {
        2 => d.weekday == DateTime.friday,
        3 => n++ % 2 == 0,
        _ => false,
      };
      lectures.add(
        WebLecture(
          date: DateFormat('yyyy-MM-dd').format(d),
          subjectId: id,
          time: time,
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
    collegeType: 'degree',
    startDate: '2026-08-17',
    endDate: '2026-09-25',
    fileName: 'r.pdf',
    uploadedAt: DateTime(2026, 9, 26),
    source: 'local',
    overallTarget: 75,
    subjects: [
      for (final (i, name) in const ['Algorithms', 'Networks', 'Compilers'].indexed)
        Subject(id: i + 1, name: name, requiredPercent: 75, semester: 5),
    ],
    lectures: lectures,
    fixedStats: const {},
    termEnd: termEnd,
  );
}

void main() {
  group('standoutsFor', () {
    test('names the subject furthest below target, with the lectures to attend', () {
      final s = standoutsFor(_report(), 75);
      // Compilers: 15 of 30. Getting to 75% takes 30 straight lectures.
      expect(s.first.tone.name, 'bad');
      expect(
        s.first.text,
        'Compilers is at 50%. Attend the next 30 lectures to get back to 75%.',
      );
    });

    test('picks out the weakest weekday', () {
      final s = standoutsFor(_report(), 75);
      expect(
        s.map((e) => e.text),
        contains(
          'Fridays are your weakest day at 50%. Your best is Monday.',
        ),
      );
    });

    test('finds the subject with the most room to coast', () {
      // Algorithms is at 100%: 30 lectures leave room for 10 misses, more
      // than the 5 it has left this (one-week) term.
      final s = standoutsFor(_report(), 75);
      expect(
        s.last.text,
        'You could skip Algorithms entirely until the end of term and stay '
        'on 75%.',
      );
    });

    test('a longer term ends the coast on the 11th lecture', () {
      // Ten misses from 28 Sep: Algorithms drops below 75% on 12 Oct.
      final s = standoutsFor(_report(termEnd: '2026-12-31'), 75);
      expect(
        s.last.text,
        'You could skip Algorithms entirely until 12 Oct and stay on 75%.',
      );
    });
  });

  group('sections render', () {
    Future<void> pump(
      WidgetTester tester,
      Widget child, {
      Size size = const Size(1100, 900),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: child,
            ),
          ),
        ),
      );
    }

    testWidgets('What stands out shows each finding', (tester) async {
      await pump(tester, WebStandouts(items: standoutsFor(_report(), 75)));
      expect(find.textContaining('weakest day', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Term at a glance summarises class days', (tester) async {
      await pump(tester, WebTermHeatmap(report: _report()));
      expect(find.byType(RawScrollbar), findsNothing);
      // Every Friday loses Networks; every day also loses or keeps Compilers.
      expect(
        find.textContaining('class days', findRichText: true),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Term at a glance uses square cells on desktop and phone', (
      tester,
    ) async {
      for (final size in const [Size(1100, 900), Size(390, 780)]) {
        await pump(tester, WebTermHeatmap(report: _report()), size: size);
        final grid = tester.getSize(find.byKey(const ValueKey('term-attendance-grid')));
        final cellWidth = (grid.width - 32 - 6 * 3) / 7;
        final cellHeight = (grid.height - 18 - 4 * 3) / 5;
        expect(cellWidth, closeTo(cellHeight, 0.01));
      }
    });

    testWidgets('Term at a glance tooltips move to the active row', (tester) async {
      await pump(tester, WebTermHeatmap(report: _report()));
      final grid = tester.getRect(find.byKey(const ValueKey('term-attendance-grid')));
      await tester.tapAt(grid.topLeft + const Offset(50, 36));
      await tester.pumpAndSettle();
      final monday = find.text('Monday 17 Aug');
      expect(monday, findsOneWidget);
      final firstY = tester.getTopLeft(monday).dy;

      await tester.tapAt(grid.bottomLeft + const Offset(50, -12));
      await tester.pumpAndSettle();
      final friday = find.text('Friday 21 Aug');
      expect(friday, findsOneWidget);
      expect(tester.getTopLeft(friday).dy, greaterThan(firstY + 75));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone day details stay below the grid and group repeats', (tester) async {
      final report = _report();
      await pump(
        tester,
        WebTermHeatmap(report: report.copyWith(lectures: [
          ...report.lectures,
          const WebLecture(
            date: '2026-08-21',
            subjectId: 2,
            time: '12:00 PM',
            status: 'A',
          ),
        ])),
        size: const Size(390, 780),
      );
      final grid = find.byKey(const ValueKey('term-attendance-grid'));
      final before = tester.getRect(grid);
      await tester.tapAt(before.bottomLeft + const Offset(50, -12));
      await tester.pumpAndSettle();

      final friday = find.text('Friday 21 Aug');
      expect(friday, findsOneWidget);
      expect(tester.getTopLeft(friday).dy, greaterThan(before.bottom));
      expect(tester.getRect(grid), before);
      expect(find.text('Attended 1 of 4 lectures'), findsOneWidget);
      final networks = find.text('Networks');
      final compilers = find.text('Compilers');
      final repeats = find.text('×2');
      expect(tester.getTopLeft(compilers).dy, greaterThan(tester.getTopLeft(networks).dy));
      expect(tester.getTopLeft(repeats).dy, tester.getTopLeft(networks).dy);
      await tester.pump(const Duration(seconds: 3));
      expect(friday, findsOneWidget);

      await tester.tapAt(before.topLeft + const Offset(50, 36));
      await tester.pumpAndSettle();
      expect(friday, findsNothing);
      expect(find.text('Monday 17 Aug'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Monday 17 Aug'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('long terms scroll on phones and include recorded Saturdays', (tester) async {
      final report = _report(termEnd: '2026-12-31');
      tester.view.padding = const FakeViewPadding(top: 57, bottom: 60);
      await pump(
        tester,
        WebTermHeatmap(report: report.copyWith(lectures: [
          ...report.lectures,
          const WebLecture(
            date: '2026-08-22',
            subjectId: 1,
            time: '9:00 AM',
            status: 'P',
          ),
        ])),
        size: const Size(320, 700),
      );
      await tester.pumpAndSettle();
      final grid = find.byKey(const ValueKey('term-attendance-grid'));
      final before = tester.getRect(grid);
      final scrollbar = tester.widget<RawScrollbar>(find.byType(RawScrollbar));
      expect(scrollbar.thumbVisibility, isTrue);
      expect(scrollbar.scrollbarOrientation, ScrollbarOrientation.bottom);
      final scrollbarPaint = find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.foregroundPainter is ScrollbarPainter,
      );
      final painter =
          tester.widget<CustomPaint>(scrollbarPaint).foregroundPainter!
              as ScrollbarPainter;
      final paintBounds = tester.getRect(scrollbarPaint);
      expect(
        painter.hitTestOnlyThumbInteractive(
          Offset(10, paintBounds.height - 3),
          PointerDeviceKind.mouse,
        ),
        isTrue,
      );
      expect(
        painter.hitTestOnlyThumbInteractive(
          Offset(10, before.bottom - paintBounds.top - 1),
          PointerDeviceKind.mouse,
        ),
        isFalse,
      );
      await tester.tapAt(before.bottomLeft + const Offset(40, -12));
      await tester.pumpAndSettle();
      expect(find.text('Saturday 22 Aug'), findsOneWidget);
      expect(find.text('Attended 1 of 1 lectures'), findsOneWidget);
      await tester.dragFrom(before.topLeft + const Offset(200, 38), const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(grid).dx, lessThan(before.left));
      expect(tester.takeException(), isNull);
    });

    Future<Offset Function(int)> pumpSubjectChart(
      WidgetTester tester,
      Size size,
    ) async {
      final report = _report().copyWith(
        lectures: const [
          WebLecture(date: '2026-08-17', subjectId: 3, time: '', status: 'A'),
          WebLecture(date: '2026-08-18', subjectId: 3, time: '', status: 'P'),
          WebLecture(date: '2026-08-19', subjectId: 3, time: '', status: 'A'),
        ],
      );
      await pump(
        tester,
        WebSubjectTrend(report: report, subjectId: 3, target: 75),
        size: size,
      );
      final finder = find.byType(WebHistoryChart);
      final chart = tester.widget<WebHistoryChart>(finder);
      final origin = tester.getTopLeft(finder);
      return (index) => origin + chart.geometry.point(chart.history[index]);
    }

    testWidgets('mouse hover reads one date and drag compares a range', (
      tester,
    ) async {
      final point = await pumpSubjectChart(tester, const Size(1100, 900));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: point(1));
      await mouse.moveTo(point(1) + const Offset(1, 0));
      await tester.pumpAndSettle();
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('50.0%'), findsOneWidget);
      await mouse.removePointer();

      await tester.dragFrom(
        point(0),
        point(1) - point(0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('Running'), findsNothing);
      expect(find.text('+50%'), findsOneWidget);
      // At the graph's top edge, whatever the line does.
      final finder = find.byType(WebHistoryChart);
      final plot = tester.widget<WebHistoryChart>(finder).geometry.plot;
      expect(
        tester
            .getTopLeft(
              find.ancestor(
                of: find.text('+50%'),
                matching: find.byType(GlassTooltipSurface),
              ),
            )
            .dy,
        closeTo(tester.getTopLeft(finder).dy + plot.top, 0.01),
      );
      await tester.tapAt(point(1), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('+50%'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('subject tooltips clear when the last finger lifts', (
      tester,
    ) async {
      final point = await pumpSubjectChart(tester, const Size(320, 740));
      expect(
        find.text('Hold two fingers to compare dates. Lift to dismiss.'),
        findsOneWidget,
      );
      final first = await tester.startGesture(point(2));
      await tester.pump();
      expect(find.text('−16.67%'), findsNothing);
      final second = await tester.startGesture(point(1));
      await tester.pump();
      final loss = tester.widget<Text>(find.text('−16.67%'));
      expect(loss.style!.color, const WebPalette(Brightness.light).bad);
      expect(find.text('50% → 33.3%'), findsOneWidget);

      await second.cancel();
      await tester.pump();
      expect(find.text('−16.67%'), findsOneWidget);
      await first.up();
      await tester.pump();
      expect(find.text('−16.67%'), findsNothing);
      expect(find.text('Running'), findsNothing);

      final finger = await tester.startGesture(point(0));
      await finger.moveTo(point(1));
      await tester.pumpAndSettle();
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('50.0%'), findsOneWidget);
      expect(find.text('−16.67%'), findsNothing);
      expect(find.text('+50%'), findsNothing);
      await finger.up();
      await tester.pump();
      expect(find.text('Running'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a subject row draws its own trend', (tester) async {
      await pump(
        tester,
        WebSubjectTrend(report: _report(), subjectId: 3, target: 75),
      );
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.textContaining('trend appears'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
