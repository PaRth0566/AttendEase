import 'dart:ui' show PointerDeviceKind;

import 'package:attend_ease/screens/web/web_glass.dart';
import 'package:attend_ease/screens/web/web_late_theme.dart';
import 'package:attend_ease/screens/web/web_page_column.dart';
import 'package:attend_ease/screens/web/web_palette.dart';
import 'package:attend_ease/screens/web/web_pull_to_refresh.dart';
import 'package:attend_ease/screens/web/web_rendering.dart';
import 'package:attend_ease/screens/web/web_smooth_scroll.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('reduced motion can dispose an untouched bar', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: WebRendering(
          lightweight: true,
          child: GlassSurface(depth: GlassDepth.bar, child: SizedBox.expand()),
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  for (final depth in [GlassDepth.bar, GlassDepth.sheet]) {
    testWidgets('$depth retains input across resize and rendering changes', (
      tester,
    ) async {
      Widget page(bool lite, double width) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 700)),
          child: WebRendering(
            lightweight: lite,
            child: WebPullToRefresh(
              child: GlassSurface(depth: depth, child: const TextField()),
            ),
          ),
        ),
      );
      await tester.pumpWidget(page(false, 900));
      expect(find.byType(GlassBackdropFilter), findsOneWidget);
      final input = find.byType(TextField);
      await tester.enterText(input, 'draft');
      await tester.pumpWidget(page(true, 340));
      expect(find.byType(GlassBackdropFilter), findsNothing);
      expect(find.text('draft'), findsOneWidget);
      expect(MediaQuery.disableAnimationsOf(tester.element(input)), isTrue);
      await tester.pumpWidget(page(false, 900));
      expect(find.byType(GlassBackdropFilter), findsOneWidget);
      expect(find.text('draft'), findsOneWidget);
      expect(MediaQuery.disableAnimationsOf(tester.element(input)), isFalse);
    });
  }

  testWidgets(
    'lightweight wheel moves immediately and opposite notches cancel',
    (tester) async {
      late ScrollController controller;
      Widget page(bool lite) => MaterialApp(
        home: WebRendering(
          lightweight: lite,
          child: WebSmoothScroll(
            builder: (context, scroll) {
              controller = scroll;
              return ListView(
                controller: scroll,
                children: const [SizedBox(height: 3000)],
              );
            },
          ),
        ),
      );
      await tester.pumpWidget(page(true));
      controller.position.pointerScroll(100);
      expect(controller.offset, 100);
      await tester.pumpWidget(page(false));
      controller.position.pointerScroll(100);
      controller.position.pointerScroll(-100);
      await tester.pumpAndSettle();
      expect(controller.offset, 100);
    },
  );

  testWidgets('a gliding page leaves the resting cursor alone, then answers it', (
    tester,
  ) async {
    late ScrollController controller;
    final lit = <int>{}, tapped = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: WebSmoothScroll(
          builder: (context, scroll) {
            controller = scroll;
            return ListView.builder(
              controller: scroll,
              itemExtent: 40,
              itemCount: 200,
              itemBuilder: (context, i) => MouseRegion(
                onEnter: (_) => lit.add(i),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => tapped.add(i),
                ),
              ),
            );
          },
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(200, 220));
    await tester.pump();
    expect(lit, {5});

    for (var notch = 0; notch < 4; notch++) {
      controller.position.pointerScroll(100);
    }
    await tester.pump();
    while (controller.offset < 360) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(lit, {5}, reason: 'rows went past without lighting up');
    // It has all but stopped, so a click counts again.
    while (controller.offset < 375) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
    await tester.tapAt(const Offset(200, 100), kind: PointerDeviceKind.mouse);
    expect(tapped, hasLength(1));
    await tester.pumpAndSettle();
    expect(controller.offset, 400);
    expect(lit.intersection({6, 7, 8, 9, 10}), isEmpty);

    // A trackpad moves the page in fine steps, without a glide.
    lit.clear();
    for (var i = 0; i < 40; i++) {
      controller.position.pointerScroll(10);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.offset, 800);
    expect(lit, isEmpty);
    await tester.pump(const Duration(milliseconds: 91));
    await tester.pump();
    expect(lit, hasLength(1));
  });

  testWidgets('a long page shows its top first and fills in without gaps', (
    tester,
  ) async {
    WebPageBody.gradual = true;
    addTearDown(() => WebPageBody.gradual = false);
    Widget page(int parts) => MaterialApp(
      home: SingleChildScrollView(
        child: WebPageBody(
          children: [
            for (var i = 0; i < parts; i++) ...[
              Text('part $i'),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
    await tester.pumpWidget(page(8));
    expect(find.textContaining('part'), findsNWidgets(3));
    await tester.pump(const Duration(milliseconds: 81));
    expect(find.textContaining('part'), findsNWidgets(4));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 17));
    }
    expect(find.textContaining('part'), findsNWidgets(8));
    // Once whole it stays whole.
    await tester.pumpWidget(page(12));
    expect(find.textContaining('part'), findsNWidgets(12));
  });

  testWidgets('a new theme reaches what is in view first and the rest in turn', (
    tester,
  ) async {
    Widget page(Brightness brightness, {bool open = true}) => MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: ThemeData(brightness: brightness),
      home: TickerMode(
        enabled: open,
        child: SingleChildScrollView(
          child: Column(
            children: [
              for (var i = 0; i < 6; i++)
                WebLateTheme(child: SizedBox(key: ValueKey(i), height: 700)),
            ],
          ),
        ),
      ),
    );
    List<Brightness> seen() => [
      for (var i = 0; i < 6; i++)
        Theme.of(tester.element(find.byKey(ValueKey(i)))).brightness,
    ];
    const light = Brightness.light, dark = Brightness.dark;

    await tester.pumpWidget(page(light));
    await tester.pumpWidget(page(dark));
    // The window is 600 tall.
    expect(seen(), [dark, dark, light, light, light, light]);
    await tester.pump(const Duration(milliseconds: 521));
    expect(seen(), [dark, dark, dark, light, light, light]);
    // Changing back leaves nothing to catch up on.
    await tester.pumpWidget(page(light));
    expect(seen().skip(3), everyElement(light));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(seen(), everyElement(light));

    // A closed tab waits, and is right the moment it opens.
    await tester.pumpWidget(page(light, open: false));
    await tester.pumpWidget(page(dark, open: false));
    expect(seen(), everyElement(light));
    await tester.pumpWidget(page(dark));
    expect(seen().take(2), everyElement(dark));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
    expect(seen(), everyElement(dark));
  });

  testWidgets('the lens of a chosen button changes theme with the page', (
    tester,
  ) async {
    Widget page(Brightness brightness, int chosen) => MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: ThemeData(brightness: brightness),
      home: Center(
        child: GlassFlow(
          child: Builder(
            builder: (context) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 2; i++)
                  GlassFlowTarget(
                    selected: i == chosen,
                    color: WebPalette.of(context).accent,
                    builder: (_, {required filled}) =>
                        const SizedBox(width: 80, height: 40),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    Color tint() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<GlassLensPainter>()
        .single
        .tint!();

    await tester.pumpWidget(page(Brightness.light, 0));
    await tester.pumpAndSettle();
    expect(tint(), const WebPalette(Brightness.light).accent);
    await tester.pumpWidget(page(Brightness.dark, 0));
    expect(tint(), const WebPalette(Brightness.dark).accent);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('only the button a lens rests on is left out of the row', (
    tester,
  ) async {
    Widget page(int chosen) => MaterialApp(
      home: Center(
        child: GlassFlow(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 2; i++)
                GlassFlowTarget(
                  selected: i == chosen,
                  color: Colors.blue,
                  label: 'button $i',
                  labelStyle: const TextStyle(fontSize: 13),
                  builder: (_, {required filled}) => SizedBox(
                    width: 80,
                    height: 40,
                    child: CustomPaint(painter: _Count(drawn, i)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    Future<Set<int>> shown() async {
      drawn.clear();
      for (final box in tester.renderObjectList(find.byType(Row))) {
        box.markNeedsPaint();
      }
      await tester.pump(Duration.zero);
      return {...drawn};
    }

    await tester.pumpWidget(page(0));
    await tester.pumpAndSettle();
    expect(await shown(), {1});

    // The new choice stays in sight until the lens reaches it.
    drawn.clear();
    await tester.pumpWidget(page(1));
    expect(drawn, isNot(contains(0)));
    expect(await shown(), {0, 1});
    await tester.pump(const Duration(milliseconds: 60));
    expect(await shown(), {0, 1});
    await tester.pumpAndSettle();
    expect(await shown(), {0});
  });

  testWidgets('unlabeled target in a mixed GlassFlow stays visible at rest', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: GlassFlow(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlassFlowTarget(
                  selected: false,
                  color: Colors.blue,
                  label: 'labeled',
                  labelStyle: const TextStyle(fontSize: 13),
                  builder: (_, {required filled}) => SizedBox(
                    width: 80,
                    height: 40,
                    child: CustomPaint(painter: _Count(drawn, 0)),
                  ),
                ),
                GlassFlowTarget(
                  selected: true,
                  color: Colors.blue,
                  builder: (_, {required filled}) => SizedBox(
                    width: 80,
                    height: 40,
                    child: CustomPaint(painter: _Count(drawn, 1)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    drawn.clear();
    for (final box in tester.renderObjectList(find.byType(Row))) {
      box.markNeedsPaint();
    }
    await tester.pump(Duration.zero);
    expect(drawn, contains(1));
  });

  testWidgets('fine scroll at boundary keeps clicks live', (tester) async {
    late ScrollController controller;
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: WebSmoothScroll(
          builder: (context, scroll) {
            controller = scroll;
            return ListView.builder(
              controller: scroll,
              itemExtent: 40,
              itemCount: 200,
              itemBuilder: (context, i) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => tapped++,
              ),
            );
          },
        ),
      ),
    );
    controller.position.pointerScroll(-10);
    await tester.pump();
    await tester.tapAt(const Offset(200, 100), kind: PointerDeviceKind.mouse);
    expect(tapped, 1);
  });

  testWidgets('queued WebLateTheme updates on scroll, preview, and resets timer', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    Widget page(Brightness brightness, {bool open = true, bool? active}) =>
        MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: ThemeData(brightness: brightness),
          home: TickerMode(
            enabled: open,
            child: WebLateTheme(
              active: active,
              child: SingleChildScrollView(
                controller: scroll,
                child: Column(
                  children: [
                    for (var i = 0; i < 6; i++)
                      WebLateTheme(
                        child: SizedBox(key: ValueKey(i), height: 700),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
    List<Brightness> seen() => [
      for (var i = 0; i < 6; i++)
        Theme.of(tester.element(find.byKey(ValueKey(i)))).brightness,
    ];
    const light = Brightness.light, dark = Brightness.dark;

    // Scrolling into a below-the-fold section switches it before 520 ms.
    await tester.pumpWidget(page(light));
    await tester.pumpWidget(page(dark));
    expect(seen()[2], light);
    scroll.jumpTo(700);
    await tester.pump();
    expect(seen()[2], dark);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
    scroll.jumpTo(0);
    await tester.pump();

    // Toggling back and forth clears the old wait timer.
    await tester.pumpWidget(page(light));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpWidget(page(dark));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(page(light));
    await tester.pump(const Duration(milliseconds: 400));
    expect(seen().skip(2), everyElement(dark));
    await tester.pump(const Duration(milliseconds: 150));
    expect(seen()[2], light);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }

    // Active preview inside paused TickerMode updates visible nested children.
    await tester.pumpWidget(page(dark));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.pumpWidget(page(dark, open: false, active: false));
    await tester.pumpWidget(page(light, open: false, active: false));
    expect(seen(), everyElement(dark));
    await tester.pumpWidget(page(light, open: false, active: true));
    await tester.pump();
    expect(seen().take(2), everyElement(light));
    expect(seen().skip(2), everyElement(dark));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
  });
}

final drawn = <int>[];

class _Count extends CustomPainter {
  _Count(this.log, this.id);
  final List<int> log;
  final int id;

  @override
  void paint(Canvas canvas, Size size) => log.add(id);

  @override
  bool shouldRepaint(_Count old) => false;
}
