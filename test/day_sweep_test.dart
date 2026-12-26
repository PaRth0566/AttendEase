// The day change on the Calendar tab: cards slide out, and the new day's come
// in from the side it is on.

import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/day_sweep.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const width = 400.0;
  final day = DateTime.utc(2026, 12, 14);
  DateTime after(int days) => day.add(Duration(days: days));

  List<SweepItem> cards(String name, int count) => [
    for (var i = 0; i < count; i++)
      SweepCard(
        surface: Card(key: ValueKey('$name$i surface')),
        child: SizedBox(height: 62, child: Text('$name$i')),
      ),
  ];
  const nothing = [SweepDrop(icon: DropIcon.calendar, message: 'Nothing')];

  Future<void> show(
    WidgetTester tester,
    DateTime? day,
    List<SweepItem>? items, {
    bool still = false,
    bool onScreen = true,
  }) async {
    tester.view.physicalSize = const Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(width, 900),
            disableAnimations: still,
          ),
          child: TickerMode(
            enabled: onScreen,
            child: Scaffold(
              body: SingleChildScrollView(
                child: DaySweep(
                  day: day,
                  items: items,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  double middle(WidgetTester tester, String text) =>
      tester.getCenter(find.byKey(ValueKey('$text surface'))).dx - width / 2;

  testWidgets('it moves as in the design that was picked', (tester) async {
    await show(tester, day, cards('old', 2));
    await show(tester, after(1), cards('new', 3));
    // Points from its place for each card, and how far the first new one is
    // drawn out, all taken from the page the animation was picked on.
    const design = {
      100: ([-115.3, -79.4], [371.0, 440.9, 472.0], 0.16),
      200: ([-267.0, -237.8], [172.0, 258.6, 357.9], 0.16),
      300: ([-362.7, -346.5], [34.7, 76.8, 138.7], 0.0969),
      450: (null, [-17.9, -16.7, -9.6], 0.0014),
      600: (null, [-7.8, -11.6, -15.9], 0.0091),
      900: (null, [0.7, 0.8, 0.8], 0.0003),
    };
    var now = 0;
    for (final MapEntry(key: at, value: (old, next, stretch))
        in design.entries) {
      await tester.pump(Duration(milliseconds: at - now));
      now = at;
      for (final (i, x) in (old ?? const <double>[]).indexed) {
        expect(middle(tester, 'old$i'), closeTo(x, 2), reason: 'old$i, $at ms');
      }
      for (final (i, x) in next.indexed) {
        expect(middle(tester, 'new$i'), closeTo(x, 2), reason: 'new$i, $at ms');
      }
      final size = tester.getSize(find.byKey(const ValueKey('new0 surface')));
      expect(size.width, closeTo(368 * (1 + 0.7 * stretch), 0.5));
      expect(size.height, closeTo(62 * (1 - 0.8 * stretch), 0.5));
    }
    expect(find.text('old0'), findsNothing);
    await tester.pumpAndSettle();
    expect(middle(tester, 'new0'), 0);
    expect(
      tester.getSize(find.byKey(const ValueKey('new0 surface'))).width,
      368,
    );
  });

  testWidgets('an earlier day comes from the left', (tester) async {
    await show(tester, day, cards('old', 1));
    await show(tester, after(-3), cards('new', 1));
    await tester.pump(const Duration(milliseconds: 150));
    expect(middle(tester, 'old0'), greaterThan(50));
    expect(middle(tester, 'new0'), lessThan(-50));
    await tester.pumpAndSettle();
  });

  testWidgets('the old day leaves at once, and the new one follows', (
    tester,
  ) async {
    await show(tester, day, cards('old', 1));
    await show(tester, after(1), null);
    await tester.pump(const Duration(milliseconds: 100));
    expect(middle(tester, 'old0'), lessThan(-50));
    await show(tester, after(1), nothing);
    await tester.pump(const Duration(milliseconds: 100));
    // The drop has its message with it.
    expect(tester.getCenter(find.text('Nothing')).dx, greaterThan(width / 2));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Nothing')).dx, width / 2);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('reading the same day again moves nothing', (tester) async {
    await show(tester, day, cards('a', 2));
    await show(tester, day, cards('b', 3));
    expect(tester.hasRunningAnimations, isFalse);
    for (var i = 0; i < 3; i++) {
      expect(middle(tester, 'b$i'), 0);
    }
    expect(find.text('a0'), findsNothing);
  });

  for (final (name, still, onScreen) in [
    ('with less motion asked for', true, true),
    ('off screen', false, false),
  ]) {
    testWidgets('$name a day is just there', (tester) async {
      await show(tester, day, cards('a', 2), still: still, onScreen: onScreen);
      await show(
        tester,
        after(1),
        cards('b', 1),
        still: still,
        onScreen: onScreen,
      );
      expect(find.text('a0'), findsNothing);
      expect(middle(tester, 'b0'), 0);
    });
  }

  testWidgets('many quick taps end on the last day', (tester) async {
    await show(tester, day, cards('a', 2));
    var on = 0;
    for (final (i, gap) in [30, 90, 200, 16, 350, 60, 120, 10].indexed) {
      on += i.isEven ? 2 : -3;
      await show(tester, after(on), null);
      await tester.pump(Duration(milliseconds: gap ~/ 4));
      await show(
        tester,
        after(on),
        i == 3 ? nothing : cards('d$i-', 1 + i % 4),
      );
      await tester.pump(Duration(milliseconds: gap));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();
    expect(find.byType(Card), findsNWidgets(4));
    expect(middle(tester, 'd7-0'), 0);
  });

  testWidgets('a day on its way out cannot be pressed or read out', (
    tester,
  ) async {
    await show(tester, day, cards('old', 1));
    final handle = tester.ensureSemantics();
    await show(tester, after(1), cards('new', 1));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('old0').hitTestable(), findsNothing);
    expect(find.semantics.byLabel('old0'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel('new0'), findsOne);
    handle.dispose();
  });
}
