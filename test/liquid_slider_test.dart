import 'package:attend_ease/widgets/liquid_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const labels = ['Faint', 'Light', 'Normal', 'Firm', 'Strong'];
  const width = 280.0;
  const frame = Duration(milliseconds: 16);
  late int value;
  late int max;
  late List<int> changes;
  late StateSetter rebuild;

  void change(int next) {
    changes.add(next);
    rebuild(() => value = next);
  }

  Widget host(
    Widget Function() slider, {
    bool still = false,
    bool scrolls = false,
  }) {
    final live = StatefulBuilder(
      builder: (context, setState) {
        rebuild = setState;
        return slider();
      },
    );
    return MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: Scaffold(
            body: scrolls
                ? PageView(
                    children: [
                      ListView(children: [live, const SizedBox(height: 2000)]),
                      const SizedBox(),
                    ],
                  )
                : Center(
                    child: SizedBox(width: width, child: live),
                  ),
          ),
        ),
      ),
    );
  }

  Widget steps() => LiquidStepSlider(
    labels: labels,
    index: value,
    semanticLabel: 'Vibration strength',
    onChanged: change,
  );

  Widget smooth({IconData? start, IconData? end}) => LiquidSlider(
    value: value,
    max: max,
    startIcon: start,
    endIcon: end,
    semanticLabel: 'Lectures to miss',
    semanticValue: (value) => '$value of $max',
    onChanged: change,
  );

  /// The painter of the track, with where its thumb is and what shape it is in.
  dynamic track(WidgetTester tester) => tester
      .widgetList<CustomPaint>(
        find.descendant(
          of: find.byWidgetPredicate(
            (widget) => widget is LiquidSlider || widget is LiquidStepSlider,
          ),
          matching: find.byType(CustomPaint),
        ),
      )
      .map((paint) => paint.painter)
      .nonNulls
      .single;
  double at(WidgetTester tester) => track(tester).at as double;
  double shift(WidgetTester tester) => track(tester).shift as double;
  double up(WidgetTester tester) => track(tester).up as double;

  Offset step(WidgetTester tester, double step) {
    final box = tester.getRect(find.byType(LiquidStepSlider));
    final first = LiquidStepSlider.stopAt(0, labels.length, box.width);
    final second = LiquidStepSlider.stopAt(1, labels.length, box.width);
    return box.topLeft + Offset(first + (second - first) * step, 24);
  }

  Offset spot(WidgetTester tester, double share) {
    final box = tester.getRect(find.byType(LiquidSlider));
    return box.topLeft + Offset(18.5 + (box.width - 37) * share, 24);
  }

  setUp(() => changes = []);

  group('in steps', () {
    setUp(() => value = 2);

    testWidgets('a tap goes to the nearest one', (tester) async {
      await tester.pumpWidget(host(steps));
      await tester.tapAt(step(tester, 3.3));
      await tester.pumpAndSettle();
      expect(changes, [3]);
      await tester.tap(find.text('Faint'));
      await tester.pumpAndSettle();
      expect(changes, [3, 0]);
      expect(up(tester), 0);
      expect(shift(tester), 0);
    });

    testWidgets('a drag reports each one it reaches, once', (tester) async {
      await tester.pumpWidget(host(steps));
      final gesture = await tester.startGesture(step(tester, 2));
      for (var at = 2.0; at <= 4.5; at += 0.1) {
        await gesture.moveTo(step(tester, at));
        await tester.pump(frame);
      }
      expect(changes, [3, 4]);
      for (var at = 4.5; at >= -0.5; at -= 0.1) {
        await gesture.moveTo(step(tester, at));
        await tester.pump(frame);
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(changes, [3, 4, 3, 2, 1, 0]);
    });

    testWidgets('a finger resting between two does not rattle them', (
      tester,
    ) async {
      await tester.pumpWidget(host(steps));
      final gesture = await tester.startGesture(step(tester, 2));
      for (var i = 0; i < 20; i++) {
        await gesture.moveTo(step(tester, i.isEven ? 2.45 : 2.55));
        await tester.pump(frame);
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
    });

    testWidgets('taken hold of off centre at an end, it does not jump', (
      tester,
    ) async {
      value = 4;
      await tester.pumpWidget(host(steps));
      final gesture = await tester.startGesture(
        step(tester, 4) + const Offset(4, 0),
      );
      await gesture.moveBy(const Offset(9, 0));
      await tester.pump(frame);
      expect(shift(tester), closeTo(0, 0.001));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
    });

    testWidgets('sliding it does not turn the page', (tester) async {
      await tester.pumpWidget(host(steps, scrolls: true));
      await tester.dragFrom(step(tester, 4), const Offset(-760, 0));
      await tester.pumpAndSettle();
      expect(value, 0);
      expect(find.byType(LiquidStepSlider).hitTestable(), findsOneWidget);
    });

    testWidgets('scrolling past it lets the lens go and changes nothing', (
      tester,
    ) async {
      await tester.pumpWidget(host(steps, scrolls: true));
      final gesture = await tester.startGesture(step(tester, 3));
      // It answers the finger at once.
      await tester.pump(frame);
      await tester.pump(frame);
      expect(up(tester), greaterThan(0));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, -4));
        await tester.pump(frame);
      }
      // Still held, and already on its way down.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(up(tester), 0);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
    });

    testWidgets('works with animations off', (tester) async {
      await tester.pumpWidget(host(steps, still: true));
      await tester.tapAt(step(tester, 4));
      await tester.pump();
      expect(changes, [4]);
      expect(at(tester), 1);
      final gesture = await tester.startGesture(step(tester, 4));
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(up(tester), 0);
      expect(shift(tester), 0);
      await gesture.up();
    });

    testWidgets('a screen reader can read it and step it', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(steps));
      final node = tester.getSemantics(find.byType(LiquidStepSlider));
      expect(
        node,
        matchesSemantics(
          isSlider: true,
          hasEnabledState: true,
          isEnabled: true,
          label: 'Vibration strength',
          value: 'Normal',
          increasedValue: 'Firm',
          decreasedValue: 'Light',
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
      node.owner!.performAction(node.id, SemanticsAction.increase);
      await tester.pumpAndSettle();
      expect(changes, [3]);
      handle.dispose();
    });
  });

  group('without steps', () {
    setUp(() {
      value = 4;
      max = 8;
    });

    testWidgets('the thumb stays under the finger, then settles on a number', (
      tester,
    ) async {
      await tester.pumpWidget(host(smooth));
      final gesture = await tester.startGesture(
        spot(tester, 0.5) + const Offset(10, 0),
      );
      await gesture.moveBy(const Offset(9, 0));
      await tester.pump(frame);
      final start = at(tester);
      expect(start, closeTo(0.5, 0.001));
      for (var i = 1; i <= 40; i++) {
        await gesture.moveBy(const Offset(1, 0));
        await tester.pump(frame);
        expect(at(tester), closeTo(start + i / (width - 37), 0.0001));
      }
      expect(changes, [5]);
      expect(up(tester), closeTo(1, 0.05));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(at(tester), 5 / 8);
      expect(up(tester), 0);
    });

    testWidgets('it is jelly: the tail trails, then it wobbles to rest', (
      tester,
    ) async {
      await tester.pumpWidget(host(smooth));
      final gesture = await tester.startGesture(spot(tester, 0.5));
      await gesture.moveBy(const Offset(9, 0));
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await gesture.moveBy(const Offset(8, 0));
        await tester.pump(frame);
      }
      expect(track(tester).stretch as double, greaterThan(0.12));
      expect(track(tester).lean as double, lessThan(-0.12));
      var swings = 0;
      var before = track(tester).stretch as double;
      for (var i = 0; i < 80; i++) {
        await tester.pump(frame);
        final now = track(tester).stretch as double;
        if (now * before < 0) swings++;
        if (now != 0) before = now;
      }
      expect(swings, greaterThanOrEqualTo(2));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(track(tester).stretch as double, 0);
      expect(track(tester).lean as double, 0);
    });

    for (final (end, side) in [(1.0, 1), (0.0, -1)]) {
      testWidgets('pulled past ${end == 1 ? 'the full' : 'the empty'} end, '
          'the track draws out and springs back', (tester) async {
        value = end == 1 ? 8 : 0;
        await tester.pumpWidget(
          host(() => smooth(start: Icons.remove, end: Icons.add)),
        );
        final box = tester.getRect(find.byType(LiquidSlider));
        final near = find.byIcon(end == 1 ? Icons.add : Icons.remove);
        final far = find.byIcon(end == 1 ? Icons.remove : Icons.add);
        final nearAt = tester.getCenter(near).dx;
        final farAt = tester.getCenter(far).dx;
        // The icon and the gap beside it, then the thumb stopped at the end.
        const thumb = 20 + 11 + 18.5;
        final gesture = await tester.startGesture(
          Offset(end == 1 ? box.right - thumb : box.left + thumb, box.top + 24),
        );
        await gesture.moveBy(Offset(9.0 * side, 0));
        for (var i = 0; i < 30; i++) {
          await gesture.moveBy(Offset(8.0 * side, 0));
          await tester.pump(frame);
        }
        expect(at(tester), end);
        final out = shift(tester) * side;
        expect(out, inExclusiveRange(10, LiquidSlider.defaultGive));
        // Both icons ride along, the far one less.
        expect((tester.getCenter(near).dx - nearAt) * side, closeTo(out, 0.01));
        final trailed = (tester.getCenter(far).dx - farAt) * side;
        expect(trailed, inExclusiveRange(0, out / 2));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(shift(tester), closeTo(0, 0.001));
        expect(tester.getCenter(near).dx, closeTo(nearAt, 0.1));
        expect(changes, isEmpty);
      });
    }

    testWidgets('it follows a value set before it was ever touched', (
      tester,
    ) async {
      value = 2;
      await tester.pumpWidget(host(smooth));
      rebuild(() => value = 6);
      await tester.pumpAndSettle();
      expect(at(tester), 0.75);
      rebuild(() => value = 2);
      await tester.pumpAndSettle();
      expect(at(tester), 0.25);
      expect(changes, isEmpty);
    });

    testWidgets('it follows a tap, and a value or a count set from outside', (
      tester,
    ) async {
      await tester.pumpWidget(host(smooth));
      await tester.tapAt(spot(tester, 1));
      await tester.pumpAndSettle();
      expect(changes, [8]);
      expect(at(tester), 1);
      // On the thumb itself: nothing to do.
      await tester.tapAt(spot(tester, 1) - const Offset(12, 0));
      await tester.pumpAndSettle();
      expect(changes, [8]);
      rebuild(() => value = 2);
      await tester.pumpAndSettle();
      expect(at(tester), 0.25);
      rebuild(() => max = 4);
      await tester.pumpAndSettle();
      expect(at(tester), 0.5);
      expect(changes, [8]);
    });

    testWidgets('with nothing to count it does not move', (tester) async {
      value = max = 0;
      await tester.pumpWidget(host(smooth));
      await tester.dragFrom(spot(tester, 0), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      expect(at(tester), 0);
      expect(up(tester), 0);
      expect(tester.takeException(), isNull);
    });
  });
}
