import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_button.dart';
import 'package:attend_ease/widgets/app_buttons.dart';
import 'package:attend_ease/widgets/glass_group.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Rect glassOf(WidgetTester tester, String label) {
  final box = tester.renderObject<RenderBox>(
    find.descendant(
      of: find.widgetWithText(OutlinedButton, label),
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

  Widget row({VoidCallback? onA, bool b = true}) => GlassGroup(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        OutlinedButton(onPressed: onA ?? () {}, child: const Text('A')),
        if (b) OutlinedButton(onPressed: () {}, child: const Text('B')),
      ],
    ),
  );

  testWidgets('two buttons are apart at rest and one while pressed', (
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

    final finger = await tester.startGesture(tester.getCenter(find.text('A')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final joined = glassOf(tester, 'A').expandToInclude(glassOf(tester, 'B'));
    final origin = tester.getTopLeft(group);
    expect(
      group,
      paints..path(
        color: fill,
        includes: [
          glassOf(tester, 'A').center - origin,
          glassOf(tester, 'B').center - origin,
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
    final rest = glassOf(tester, 'B');
    final finger = await tester.startGesture(tester.getCenter(find.text('A')));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(seconds: 1));
    expect(glassOf(tester, 'B').left, lessThan(rest.left - 1));
    await finger.up();
    await tester.pumpAndSettle();
    expect(glassOf(tester, 'B').left, closeTo(rest.left, 0.01));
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
                    OutlinedButton(
                      key: const Key('a'),
                      onPressed: () {},
                      child: const Text('A'),
                    ),
                  OutlinedButton(
                    key: const Key('b'),
                    onPressed: () {},
                    child: const Text('B'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(tester.getCenter(find.text('A')));
    await finger.moveBy(const Offset(60, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    set(() => shown = false);
    await tester.pumpAndSettle();
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(glassOf(tester, 'B').left, closeTo(0, 0.01));
  });

  testWidgets('stacked buttons join and never overlap, however hard the pull', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        GlassGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              OutlinedButton(onPressed: () {}, child: const Text('A')),
              OutlinedButton(onPressed: () {}, child: const Text('B')),
            ],
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(tester.getCenter(find.text('A')));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(seconds: 1));
    expect(
      glassOf(tester, 'A').bottom,
      lessThan(glassOf(tester, 'B').top - 0.5),
    );
    expect(group, paints..path(color: fill));
    await finger.up();
    await tester.pumpAndSettle();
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
