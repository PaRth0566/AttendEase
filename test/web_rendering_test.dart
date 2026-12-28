import 'package:attend_ease/screens/web/web_glass.dart';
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
}
