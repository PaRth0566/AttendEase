// The website's glass is see-through, so nothing guarantees its text a
// background. These hold it readable over the worst thing that can scroll
// underneath, and pin how the sliding lens answers taps and drags.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:attend_ease/screens/web/web_glass.dart';
import 'package:attend_ease/screens/web/web_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double _contrast(Color a, Color b) {
  final x = _luminance(a), y = _luminance(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Every pixel of [child] laid over [behind], away from its edges.
Future<List<Color>> _pixels(
  WidgetTester tester,
  Brightness brightness,
  Widget Function(Widget pane) behind,
  GlassDepth depth,
) async {
  const size = Size(400, 300);
  final key = GlobalKey();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: behind(
          Padding(
            padding: const EdgeInsets.all(20),
            child: GlassSurface(depth: depth, child: const SizedBox.expand()),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final data = (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return bytes;
  }))!;
  final rgba = data.buffer.asUint8List(0, data.lengthInBytes);
  Color at(Uint8List b, int x, int y) {
    final i = (y * size.width.toInt() + x) * 4;
    return Color.fromARGB(255, b[i], b[i + 1], b[i + 2]);
  }

  return [
    for (var y = 45; y < 255; y += 10)
      for (var x = 45; x < 355; x += 10) at(rgba, x, y),
  ];
}

void main() {
  for (final brightness in Brightness.values) {
    final p = WebPalette(brightness);
    final name = brightness.name;

    testWidgets('$name: every text colour is readable on a card', (
      tester,
    ) async {
      final pixels = await _pixels(
        tester,
        brightness,
        (pane) => GlassBackdrop(child: pane),
        GlassDepth.card,
      );
      for (final (label, color) in [
        ('ink', p.ink),
        ('muted', p.muted),
        ('faint', p.faint),
        ('accent', p.accent),
        ('good', p.good),
        ('warn', p.warn),
        ('bad', p.bad),
      ]) {
        final worst = pixels.map((bg) => _contrast(color, bg)).reduce(math.min);
        expect(worst, greaterThanOrEqualTo(4.5), reason: label);
      }
    });

    testWidgets('$name: every text colour is readable on the bare page', (
      tester,
    ) async {
      final pixels = await _pixels(
        tester,
        brightness,
        (_) => const GlassBackdrop(child: SizedBox.expand()),
        GlassDepth.card,
      );
      for (final color in [p.ink, p.muted, p.accent, p.good, p.warn, p.bad]) {
        final worst = pixels.map((bg) => _contrast(color, bg)).reduce(math.min);
        expect(worst, greaterThanOrEqualTo(4.5), reason: '$color');
      }
    });

    testWidgets('$name: tab labels survive a solid button underneath', (
      tester,
    ) async {
      for (final behind in [p.accent, p.bad, p.paper]) {
        final pixels = await _pixels(
          tester,
          brightness,
          (pane) => ColoredBox(color: behind, child: pane),
          GlassDepth.bar,
        );
        final worst = pixels.map((bg) => _contrast(p.ink, bg)).reduce(math.min);
        expect(worst, greaterThanOrEqualTo(4.5), reason: '$behind');
      }
    });
  }

  Widget tabs({
    required int selected,
    required ValueChanged<int> onSelect,
    double? position,
  }) => MaterialApp(
    home: Center(
      child: Material(
        child: SizedBox(
          width: 300,
          child: GlassTabs(
            count: 3,
            height: 50,
            selectedIndex: selected,
            position: position,
            onSelect: onSelect,
            itemBuilder: (_, i, {required lit}) => Center(
              child: GlassLabel('tab $i', lit: lit, style: const TextStyle()),
            ),
          ),
        ),
      ),
    ),
  );

  /// Where the lens of the only [group] on screen is right now.
  Rect lensIn(WidgetTester tester, Type group) {
    final paint = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is GlassLensPainter,
    );
    final painter = tester.widget<CustomPaint>(paint).painter!;
    return (painter as GlassLensPainter).lens()!.rect.shift(
      tester.getTopLeft(find.byType(group)),
    );
  }

  Rect lens(WidgetTester tester) => lensIn(tester, GlassTabs);

  testWidgets('the lens travels to a tapped tab and can be dragged to one', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (_, setState) => tabs(
          selected: selected,
          onSelect: (i) => setState(() => selected = i),
        ),
      ),
    );
    await tester.tap(find.text('tab 2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final passing = lens(tester).center.dx;
    expect(passing, greaterThan(tester.getCenter(find.text('tab 0')).dx));
    expect(passing, lessThan(tester.getCenter(find.text('tab 2')).dx));
    await tester.pumpAndSettle();
    expect(selected, 2);
    expect(
      lens(tester).center.dx,
      closeTo(tester.getCenter(find.text('tab 2')).dx, 0.5),
    );

    await tester.drag(find.text('tab 2'), const Offset(-110, 0));
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(
      lens(tester).center.dx,
      closeTo(tester.getCenter(find.text('tab 1')).dx, 0.5),
    );

    // Let go before the half-way point: it returns and selects nothing.
    await tester.drag(find.text('tab 1'), const Offset(35, 0));
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(
      lens(tester).center.dx,
      closeTo(tester.getCenter(find.text('tab 1')).dx, 0.5),
    );
  });

  testWidgets('the lens follows a page being swiped', (tester) async {
    await tester.pumpWidget(tabs(selected: 0, onSelect: (_) {}, position: 0.5));
    final half =
        (tester.getCenter(find.text('tab 0')).dx +
            tester.getCenter(find.text('tab 1')).dx) /
        2;
    expect(lens(tester).center.dx, closeTo(half, 0.5));
  });

  testWidgets('the lens stretches on its way, squashes on landing, settles', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (_, setState) => tabs(
          selected: selected,
          onSelect: (i) => setState(() => selected = i),
        ),
      ),
    );
    final rest = lens(tester).size.width;
    await tester.tap(find.text('tab 2'));
    await tester.pump();
    final widths = <double>[];
    for (var i = 0; i < 90; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      widths.add(lens(tester).size.width);
    }
    final longest = widths.reduce(math.max);
    final landed = widths.sublist(widths.indexOf(longest));
    expect(longest, greaterThan(rest * 1.35));
    expect(landed.reduce(math.min), inInclusiveRange(rest * 0.75, rest * 0.98));
    // No jump between two frames bigger than a fast edge can cover.
    for (var i = 1; i < widths.length; i++) {
      expect((widths[i] - widths[i - 1]).abs(), lessThan(rest * 0.45));
    }
    await tester.pumpAndSettle();
    expect(lens(tester).size.width, closeTo(rest, 0.01));
  });

  testWidgets('pulled past the last tab, the lens squashes against the end', (
    tester,
  ) async {
    await tester.pumpWidget(tabs(selected: 2, onSelect: (_) {}));
    final before = lens(tester);
    final touch = await tester.startGesture(lens(tester).center);
    for (var i = 0; i < 10; i++) {
      await touch.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(lens(tester).size.width, lessThan(before.width - 5));
    await touch.up();
    await tester.pumpAndSettle();
    expect(lens(tester).left, closeTo(before.left, 0.5));
  });

  testWidgets('glass swells under a press and springs back past its size', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: GlassPress(
            child: GestureDetector(
              onTap: () => taps++,
              child: const ColoredBox(
                color: Colors.blue,
                child: SizedBox(width: 100, height: 40),
              ),
            ),
          ),
        ),
      ),
    );
    double width() => tester.getRect(find.byType(ColoredBox).last).width;
    final touch = await tester.startGesture(
      tester.getCenter(find.byType(GlassPress)),
    );
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(width(), greaterThan(103));
    await touch.up();
    var least = double.infinity;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      least = math.min(least, width());
    }
    expect(least, lessThan(99.5));
    await tester.pumpAndSettle();
    expect(width(), 100);
    expect(taps, 1);
  });

  testWidgets('with animations off, nothing stretches', (tester) async {
    var selected = 0;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (_, setState) => MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Material(
              child: Align(
                child: GlassTabs(
                  count: 3,
                  height: 50,
                  widths: const [100, 100, 100],
                  selectedIndex: selected,
                  onSelect: (i) => setState(() => selected = i),
                  itemBuilder: (_, i, {required lit}) => Center(
                    child: GlassLabel(
                      'tab $i',
                      lit: lit,
                      style: const TextStyle(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('tab 2'));
    await tester.pump();
    expect(lens(tester).size.width, 100);
    expect(
      lens(tester).center.dx,
      closeTo(tester.getCenter(find.text('tab 2')).dx, 0.01),
    );
  });

  testWidgets('the pill flows from one button to another in its row', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (_, setState) => GlassFlow(
                child: WebControlGrid(
                  minItemWidth: 100,
                  singleRow: true,
                  children: [
                    for (var i = 0; i < 3; i++)
                      WebChoiceChip(
                        label: 'choice $i',
                        selected: selected == i,
                        onSelected: (_) => setState(() => selected = i),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Rect pill() => lensIn(tester, GlassFlow);

    Rect chip(int i) => tester.getRect(find.byType(WebChoiceChip).at(i));
    void matches(int i) {
      expect(pill().left, closeTo(chip(i).left, 0.5));
      expect(pill().right, closeTo(chip(i).right, 0.5));
      expect(pill().height, closeTo(chip(i).height, 0.5));
    }

    matches(0);
    await tester.tap(find.text('choice 2'));
    await tester.pump();
    var longest = 0.0;
    var last = pill().center.dx;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      longest = math.max(longest, pill().width);
      expect(pill().center.dx, greaterThanOrEqualTo(last - 0.5));
      last = pill().center.dx;
    }
    expect(longest, greaterThan(chip(0).width * 1.3));
    await tester.pumpAndSettle();
    matches(2);
  });

  testWidgets('buttons that allow several picks each keep their own fill', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WebControlGrid(
            minItemWidth: 100,
            children: [
              for (var i = 0; i < 2; i++)
                WebChoiceChip(
                  label: 'choice $i',
                  selected: true,
                  onSelected: (_) {},
                ),
            ],
          ),
        ),
      ),
    );
    const p = WebPalette(Brightness.light);
    for (final chip in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip))) {
      expect(chip.selectedColor, p.accentSoft);
      expect(chip.side!.color, p.accent);
    }
  });
}
