import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/month_calendar.dart';
import 'package:attend_ease/widgets/month_wheel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The test font is wider and taller than any real one.
  setUpAll(() async {
    final font = FontLoader(AppTheme.fontFamily)
      ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf'));
    await font.load();
  });

  late DateTime month;
  DateTime? selected;
  late List<DateTime> turned;
  late StateSetter update;

  /// From 5 August 2025 to 20 June 2026, open on February 2026.
  Future<void> open(
    WidgetTester tester, {
    double width = 400,
    double textScale = 1,
    bool still = false,
    DayShape shape = DayShape.square,
    bool marks = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    month = DateTime.utc(2026, 2);
    selected = DateTime.utc(2026, 2, 10);
    turned = [];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: still,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return MonthCalendar(
                  shape: shape,
                  firstDay: DateTime.utc(2025, 8, 5),
                  lastDay: DateTime.utc(2026, 6, 20),
                  month: month,
                  onMonthChanged: (value) => setState(() {
                    month = value;
                    turned.add(value);
                  }),
                  selectedDay: selected,
                  onDaySelected: (day) => setState(() => selected = day),
                  markOf: marks
                      ? (day) =>
                            day.weekday == DateTime.sunday ? DayMark.off : null
                      : null,
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  final calendar = find.byType(MonthCalendar);
  final next = find.byTooltip('Next month');
  final previous = find.byTooltip('Previous month');
  double height(WidgetTester tester) => tester.getSize(calendar).height;

  testWidgets('it is as tall as the month has weeks', (tester) async {
    await open(tester);
    final four = height(tester);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('March 2026'), findsOneWidget);
    final five = height(tester);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(height(tester), five);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('May 2026'), findsOneWidget);
    expect(height(tester) - five, moreOrLessEquals(five - four));
  });

  testWidgets('a month slides in over the one before it', (tester) async {
    await open(tester);
    double left(String day) => tester.getCenter(find.text(day).last).dx;
    final fourth = left('4');
    await tester.tap(next);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // Both months have a 4th, on the same weekday.
    expect(find.text('4'), findsNWidgets(2));
    expect(left('4'), greaterThan(fourth));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsOneWidget);
    expect(left('4'), moreOrLessEquals(fourth));
  });

  testWidgets('quick taps are all counted', (tester) async {
    await open(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(next);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(find.text('May 2026'), findsOneWidget);
    expect(turned.map((month) => month.month), [3, 4, 5]);
  });

  for (final wait in [16, 40, 80, 120]) {
    testWidgets('touching the days $wait ms after an arrow keeps the new month', (
      tester,
    ) async {
      await open(tester);
      Future<void> check(int now) async {
        await tester.pump();
        await tester.pump(Duration(milliseconds: wait));
        await tester.tapAt(tester.getTopLeft(calendar) + const Offset(200, 200));
        await tester.pumpAndSettle();
        expect(month.month, now);
        // A day of the month on its way out is not there to be picked.
        expect(selected!.month, anyOf(now, 2));
        if (selected!.month == 2) expect(selected!.day, 10);
      }

      await tester.tap(next);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(next);
      await check(4);
      selected = DateTime.utc(2026, 2, 10);
      await tester.tap(previous);
      await check(3);
      expect(turned.map((month) => month.month), [3, 4, 3]);
    });
  }

  testWidgets('a swipe turns one month, and a small one none', (tester) async {
    await open(tester);
    await tester.drag(calendar, const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(turned, isEmpty);
    await tester.drag(calendar, const Offset(-240, 0));
    await tester.pumpAndSettle();
    expect(find.text('March 2026'), findsOneWidget);
    await tester.fling(calendar, const Offset(90, 0), 900);
    await tester.pumpAndSettle();
    expect(find.text('February 2026'), findsOneWidget);
  });

  testWidgets('it cannot be turned past either end', (tester) async {
    await open(tester);
    for (final (button, way, name) in [
      (next, -1.0, 'June 2026'),
      (previous, 1.0, 'August 2025'),
    ]) {
      for (var i = 0; i < 12; i++) {
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
      expect(find.text(name), findsOneWidget);
      await tester.fling(calendar, Offset(300 * way, 0), 2000);
      await tester.pumpAndSettle();
      expect(find.text(name), findsOneWidget);
    }
  });

  testWidgets('only days in the range can be picked', (tester) async {
    await open(tester);
    await tester.tap(find.text('17'));
    expect(selected, DateTime.utc(2026, 2, 17));
    for (var i = 0; i < 4; i++) {
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('21'));
    expect(selected, DateTime.utc(2026, 2, 17));
    await tester.tap(find.text('20'));
    expect(selected, DateTime.utc(2026, 6, 20));
  });

  testWidgets('the month opens a wheel to pick another', (tester) async {
    await open(tester);
    expect(find.byType(MonthWheel), findsNothing);
    await tester.tap(find.text('February 2026'));
    await tester.pumpAndSettle();
    expect(find.text('10'), findsNothing);
    await tester.tap(find.text('April'));
    await tester.pumpAndSettle();
    expect(find.text('April 2026'), findsOneWidget);

    await tester.tap(find.text('April 2026'));
    await tester.pumpAndSettle();
    expect(find.byType(MonthWheel), findsNothing);
    expect(find.text('30'), findsOneWidget);
    expect(turned.last, DateTime.utc(2026, 4));
  });

  group('the wheel', () {
    Finder inWheel(String text) =>
        find.descendant(of: find.byType(MonthWheel), matching: find.text(text));

    testWidgets('has only the months that can be chosen', (tester) async {
      await open(tester);
      await tester.tap(find.text('February 2026'));
      await tester.pumpAndSettle();
      // Years next to 2025 and 2026 used to be on it.
      expect(inWheel('2024'), findsNothing);
      expect(inWheel('2027'), findsNothing);

      // However hard it is thrown, it stops at the last month and at the first.
      for (final (distance, month, year) in [
        (-900.0, 'June', '2026'),
        (900.0, 'August', '2025'),
      ]) {
        await tester.fling(inWheel(year == '2026' ? 'February' : 'June'),
            Offset(0, distance), 4000);
        await tester.pumpAndSettle();
        expect(find.text('$month $year'), findsOneWidget);
        expect(inWheel('July 2026'), findsNothing);
      }
      expect(
        turned.every(
          (month) =>
              !month.isBefore(DateTime.utc(2025, 8)) &&
              !month.isAfter(DateTime.utc(2026, 6)),
        ),
        isTrue,
      );
    });

    testWidgets('takes the year along past December', (tester) async {
      await open(tester);
      await tester.tap(find.text('February 2026'));
      await tester.pumpAndSettle();
      await tester.tap(inWheel('January'));
      await tester.pumpAndSettle();
      await tester.tap(inWheel('December'));
      await tester.pumpAndSettle();
      expect(find.text('December 2025'), findsOneWidget);
      double opacityOf(String text) => tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: inWheel(text),
              matching: find.byType(AnimatedOpacity),
            ).first,
          )
          .opacity;
      expect(opacityOf('2025'), 1);
      expect(opacityOf('2026'), lessThan(1));
    });

    testWidgets('goes to the nearest month of another year', (tester) async {
      await open(tester);
      await tester.tap(find.text('February 2026'));
      await tester.pumpAndSettle();
      // There is no February 2025.
      await tester.tap(inWheel('2025'));
      await tester.pumpAndSettle();
      expect(find.text('August 2025'), findsOneWidget);
      // Nor an August 2026.
      await tester.tap(inWheel('2026'));
      await tester.pumpAndSettle();
      expect(find.text('June 2026'), findsOneWidget);
    });

    testWidgets('keeps in step when a finger stops it halfway', (tester) async {
      await open(tester);
      await tester.tap(find.text('February 2026'));
      await tester.pumpAndSettle();
      final at = tester.getCenter(inWheel('February'));
      await tester.tap(inWheel('2025'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final finger = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 60));
      await finger.up();
      await tester.pumpAndSettle();
      // Whichever month it stopped on, the title and both wheels agree.
      final DateTime now = turned.last;
      expect(now, month);
      expect(inWheel('${now.year}'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a month set from outside closes the wheel', (tester) async {
    await open(tester);
    await tester.tap(find.text('February 2026'));
    await tester.pumpAndSettle();
    update(() => month = DateTime.utc(2025, 9, 3));
    await tester.pumpAndSettle();
    expect(find.byType(MonthWheel), findsNothing);
    expect(find.text('September 2025'), findsOneWidget);
    expect(find.text('30'), findsOneWidget);
    expect(turned, isEmpty);
  });

  testWidgets('a day says what it is', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    expect(
      tester.getSemantics(
        find.bySemanticsLabel('Sunday, February 1, 2026, No classes'),
      ),
      isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Tuesday, February 10, 2026')),
      isSemantics(isButton: true, isSelected: true),
    );
    semantics.dispose();
  });

  testWidgets('nothing moves with animations turned off', (tester) async {
    await open(tester, still: true);
    await tester.tap(next);
    await tester.pump();
    expect(find.text('March 2026'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    await tester.tap(find.text('March 2026'));
    await tester.pump();
    expect(find.text('10'), findsNothing);
    expect(find.byType(MonthWheel), findsOneWidget);
  });

  testWidgets('its days are squares, or discs where asked', (tester) async {
    for (final (shape, form) in [
      (DayShape.square, BoxShape.rectangle),
      (DayShape.round, BoxShape.circle),
    ]) {
      await open(tester, shape: shape);
      final day = find.ancestor(
        of: find.text('17'),
        matching: find.byType(AnimatedContainer),
      );
      final plate = tester.widget<AnimatedContainer>(day).decoration;
      expect((plate! as BoxDecoration).shape, form);
      final size = tester.getSize(day);
      expect(size.width, moreOrLessEquals(size.height));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('without marks, the selected day is filled with blue', (
    tester,
  ) async {
    await open(tester, marks: false);
    final blue = find.descendant(
      of: calendar,
      matching: find.byWidgetPredicate(
        (box) => box is ColoredBox && box.color == AppTheme.primaryBlue,
      ),
    );
    // What shows of the blue, which has the days in white on it.
    Rect window() {
      final clip = tester.widget<ClipRRect>(
        find.ancestor(of: blue, matching: find.byType(ClipRRect)).first,
      );
      return clip.clipper!
          .getClip(tester.getSize(blue))
          .outerRect
          .shift(tester.getTopLeft(blue));
    }

    final white = find.descendant(of: blue, matching: find.text('17'));
    final dark = find.text('17').first;
    expect(tester.widget<Text>(white).style!.color, Colors.white);
    // The one is exactly over the other.
    expect(
      tester.getCenter(white),
      offsetMoreOrLessEquals(tester.getCenter(dark), epsilon: 0.01),
    );

    Offset at(String day) => tester.getCenter(find.text(day).first);
    expect(window().center, offsetMoreOrLessEquals(at('10'), epsilon: 0.5));
    await tester.tapAt(at('17'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(window().center.dy, inExclusiveRange(at('10').dy, at('17').dy));
    await tester.pumpAndSettle();
    expect(selected, DateTime.utc(2026, 2, 17));
    expect(window().center, offsetMoreOrLessEquals(at('17'), epsilon: 0.5));

    // No other colour, on a Sunday either.
    Color? inkOf(String day) =>
        tester.widget<Text>(find.text(day).first).style!.color;
    expect(inkOf('8'), inkOf('9'));
  });

  testWidgets('several days and a range can be picked', (tester) async {
    await open(tester);
    final tapped = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MonthCalendar(
            firstDay: DateTime(2026, 2, 5),
            lastDay: DateTime(2026, 2, 25),
            month: DateTime(2026, 2),
            onMonthChanged: (_) {},
            selectedDay: null,
            onDaySelected: (day) => tapped.add(day.day),
            pickOf: (day) => switch (day.day) {
              10 || 13 => DayPick.picked,
              > 10 && < 13 => DayPick.between,
              _ => null,
            },
          ),
        ),
      ),
    );
    Color? plate(String day) =>
        (tester
                    .widget<AnimatedContainer>(
                      find.ancestor(
                        of: find.text(day),
                        matching: find.byType(AnimatedContainer),
                      ),
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    expect(plate('10'), AppTheme.primaryBlue);
    expect(plate('13'), AppTheme.primaryBlue);
    expect(plate('11'), AppTheme.primaryBlue.withValues(alpha: 0.2));
    expect(plate('14'), Colors.transparent);
    // A picked day answers too, so that it can be let go. A closed one does not.
    for (final day in ['10', '14', '4', '26']) {
      await tester.tap(find.text(day));
    }
    expect(tapped, [10, 14]);
  });

  testWidgets('the legend names every colour on one line', (tester) async {
    for (final width in [280.0, 400.0]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 300);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: Column(children: [CalendarLegend()])),
        ),
      );
      expect(tester.takeException(), isNull);
      final names = [
        for (final mark in DayMark.values)
          tester.getCenter(find.text(mark.short)),
      ];
      expect(names.map((name) => name.dy).toSet(), hasLength(1));
      expect(tester.getTopRight(find.text('No class')).dx, lessThan(width));
    }
  });

  testWidgets('it fits a small phone with large text', (tester) async {
    await open(tester, width: 300, textScale: 2);
    for (var i = 0; i < 5; i++) {
      await tester.tap(previous);
      await tester.pumpAndSettle();
    }
    expect(find.text('September 2025'), findsOneWidget);
    await tester.tap(find.text('September 2025'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('it can go in the middle of a swipe', (tester) async {
    await open(tester);
    for (final distance in [12.0, 90.0]) {
      await open(tester);
      final finger = await tester.startGesture(
        tester.getCenter(find.byType(MonthCalendar)),
      );
      await tester.pump(const Duration(milliseconds: 60));
      await finger.moveBy(Offset(distance, 0));
      await tester.pump(const Duration(milliseconds: 16));
      turned.clear();
      await tester.pumpWidget(const SizedBox());
      await finger.up();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(turned, isEmpty);
    }
  });
}
