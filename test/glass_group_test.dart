import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_button.dart';
import 'package:attend_ease/widgets/app_buttons.dart';
import 'package:attend_ease/widgets/glass_group.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const a = Icons.remove_rounded;
const b = Icons.add_rounded;

Widget icon(IconData icon, [VoidCallback? onPressed]) =>
    IconButton(onPressed: onPressed ?? () {}, icon: Icon(icon));

/// The glass of the button that shows [label], its words or its icon.
Rect glassOf(WidgetTester tester, Object label) {
  final box = tester.renderObject<RenderBox>(
    find.descendant(
      of: label is IconData
          ? find.widgetWithIcon(IconButton, label)
          : find.widgetWithText(OutlinedButton, label as String),
      matching: find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_PaneBox',
      ),
    ),
  );
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

void main() {
  final fill = GlassButtons.look(Brightness.light).fill;
  Widget app(Widget child) => MaterialApp(
    theme: AppTheme.lightTheme,
    home: Scaffold(body: Center(child: child)),
  );
  final group = find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == '_GroupPaint',
  );

  Widget row({VoidCallback? onA}) => GlassGroup(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [icon(a, onA), icon(b)],
    ),
  );

  testWidgets('two icon buttons are apart at rest and one while pressed', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(app(row(onA: () => taps++)));
    // Two capsules, and an outline that takes in both.
    expect(group, isNot(paints..path(color: fill)));
    expect(
      group,
      paints
        ..rrect()
        ..rrect(),
    );

    final finger = await tester.startGesture(tester.getCenter(find.byIcon(a)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final joined = glassOf(tester, a).expandToInclude(glassOf(tester, b));
    final origin = tester.getTopLeft(group);
    expect(
      group,
      paints..path(
        color: fill,
        includes: [
          glassOf(tester, a).center - origin,
          glassOf(tester, b).center - origin,
          joined.center - origin,
        ],
      ),
    );

    await finger.up();
    await tester.pumpAndSettle();
    expect(group, isNot(paints..path(color: fill)));
    expect(taps, 1);
  });

  testWidgets('the next one comes to meet a pull, and goes back', (
    tester,
  ) async {
    await tester.pumpWidget(app(row()));
    final rest = glassOf(tester, b);
    final finger = await tester.startGesture(tester.getCenter(find.byIcon(a)));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(seconds: 1));
    expect(glassOf(tester, b).left, lessThan(rest.left - 1));
    await finger.up();
    await tester.pumpAndSettle();
    expect(glassOf(tester, b).left, closeTo(rest.left, 0.01));
  });

  testWidgets('a neighbour goes back when the pulled button is taken away', (
    tester,
  ) async {
    var shown = true;
    late StateSetter set;
    await tester.pumpWidget(
      app(
        GlassGroup(
          child: StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return Row(
                spacing: 8,
                children: [
                  if (shown)
                    KeyedSubtree(key: const Key('a'), child: icon(a)),
                  KeyedSubtree(key: const Key('b'), child: icon(b)),
                ],
              );
            },
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(tester.getCenter(find.byIcon(a)));
    await finger.moveBy(const Offset(60, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    set(() => shown = false);
    await tester.pumpAndSettle();
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      glassOf(tester, b).center.dx,
      closeTo(tester.getCenter(find.byType(IconButton)).dx, 0.01),
    );
  });

  /// Presses [first], pulls it hard [toward] the next, and expects the glass of
  /// the two never to meet, nor the [second] to move.
  Future<void> staysApart(
    WidgetTester tester,
    Object first,
    Object second,
    Offset toward,
  ) async {
    final own = glassOf(tester, first);
    final rest = glassOf(tester, second);
    final finger = await tester.startGesture(own.center);
    for (var i = 0; i < 80; i++) {
      if (i >= 20 && i < 40) await finger.moveBy(toward);
      await tester.pump(const Duration(milliseconds: 16));
      expect(glassOf(tester, first).overlaps(rest), isFalse, reason: '$i');
      expect(glassOf(tester, second), rest);
      expect(group, isNot(paints..path(color: fill)));
    }
    // It gives under the finger all the same.
    expect(glassOf(tester, first).height, greaterThan(own.height));
    await finger.up();
    await tester.pumpAndSettle();
  }

  Widget words(String label) =>
      OutlinedButton(onPressed: () {}, child: Text(label));

  testWidgets('buttons with words side by side never join', (tester) async {
    for (final width in [120.0, 170.0, 300.0]) {
      await tester.pumpWidget(
        app(
          GlassGroup(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                SizedBox(width: width, child: words('A')),
                SizedBox(width: width, child: words('B')),
              ],
            ),
          ),
        ),
      );
      await staysApart(tester, 'A', 'B', const Offset(20, 0));
      await staysApart(tester, 'B', 'A', const Offset(-20, 0));
    }
  });

  testWidgets('a button with words gives like jelly, on a page that scrolls', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: GlassGroup(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [words('A'), words('B')],
            ),
          ),
        ),
      ),
    );
    final rest = glassOf(tester, 'A');
    final finger = await tester.startGesture(rest.center);
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(-8, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(seconds: 1));
    // Still swollen, stretched and leaning after the finger, far past a tap.
    final held = glassOf(tester, 'A');
    expect(held.height, greaterThan(rest.height * 1.05));
    expect(held.width, greaterThan(rest.width * 1.08));
    expect(held.center.dx, lessThan(rest.center.dx - 6));

    // It springs back past where it was, and settles.
    await finger.up();
    var least = held.height;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = glassOf(tester, 'A').height;
      if (now < least) least = now;
    }
    expect(least, lessThan(rest.height - 0.1));
    await tester.pumpAndSettle();
    expect(glassOf(tester, 'A').height, closeTo(rest.height, 0.01));
  });

  testWidgets('buttons with words one above the other never join', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        GlassGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [words('A'), words('B')],
          ),
        ),
      ),
    );
    await staysApart(tester, 'A', 'B', const Offset(0, 20));
  });

  testWidgets('an icon button does not join one with words', (tester) async {
    await tester.pumpWidget(
      app(
        GlassGroup(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              icon(a),
              OutlinedButton(
                onPressed: () {},
                style: GlassButtons.small(Brightness.light),
                child: const Text('B'),
              ),
            ],
          ),
        ),
      ),
    );
    await staysApart(tester, a, 'B', const Offset(20, 0));
    await staysApart(tester, 'B', a, const Offset(-20, 0));
  });

  testWidgets('dialog buttons are all glass, and stack where they do not fit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      app(
        AlertDialog(
          title: const Text('Title'),
          actions: dialogActions([
            TextButton(onPressed: () {}, child: const Text('Cancel')),
            FilledButton(
              onPressed: () {},
              child: const Text('Choose another PDF, please'),
            ),
          ]),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(GlassPane), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('Cancel')).dy,
      greaterThan(tester.getBottomLeft(find.textContaining('another')).dy),
    );
  });
}
