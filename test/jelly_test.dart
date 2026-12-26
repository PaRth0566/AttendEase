import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/glass_app_bar.dart';
import 'package:attend_ease/widgets/glass_disc.dart';
import 'package:attend_ease/widgets/jelly.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// How big [finder] is drawn, whatever is scaling it.
Size drawn(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  ).size;
}

void main() {
  final glass = find.descendant(
    of: find.byType(IconButton),
    matching: find.descendant(
      of: find.byType(GlassDisc),
      matching: find.byType(CustomPaint),
    ),
  );

  Widget app(Widget home, {ThemeData? theme}) =>
      MaterialApp(theme: theme ?? AppTheme.lightTheme, home: home);

  for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    testWidgets('an icon button swells, wobbles and settles '
        '(${theme.brightness.name})', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        app(
          theme: theme,
          Center(
            child: IconButton(
              onPressed: () => taps++,
              icon: const Icon(Icons.edit),
            ),
          ),
        ),
      );
      expect(drawn(tester, glass), const Size(40, 40));

      final finger = await tester.startGesture(
        tester.getCenter(find.byType(IconButton)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(drawn(tester, glass).width, greaterThan(44));

      await finger.up();
      var smallest = 40.0;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        smallest = smallest < drawn(tester, glass).width
            ? smallest
            : drawn(tester, glass).width;
      }
      expect(smallest, lessThan(39.5), reason: 'it swings past its own size');
      await tester.pumpAndSettle();
      expect(drawn(tester, glass).width, closeTo(40, 0.01));
      expect(taps, 1);
    });
  }

  testWidgets('pulled sideways it stretches, and neither taps nor turns the '
      'page', (tester) async {
    var taps = 0;
    final pages = PageController();
    addTearDown(pages.dispose);
    await tester.pumpWidget(
      app(
        PageView(
          controller: pages,
          children: [
            Center(
              child: IconButton(
                onPressed: () => taps++,
                icon: const Icon(Icons.edit),
              ),
            ),
            const SizedBox(),
          ],
        ),
      ),
    );
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(IconButton)),
    );
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(-8, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(milliseconds: 600));
    final size = drawn(tester, glass);
    expect(size.width, greaterThan(size.height + 4));
    await finger.up();
    await tester.pumpAndSettle();
    expect(pages.page, 0);
    expect(taps, 0);
  });

  testWidgets('it lets go when the finger scrolls the page', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      app(
        ListView(
          controller: scroll,
          children: [
            const SizedBox(height: 300),
            Center(
              child: IconButton(onPressed: () {}, icon: const Icon(Icons.edit)),
            ),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    );
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(IconButton)),
    );
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(seconds: 2));
    expect(scroll.offset, greaterThan(50));
    expect(drawn(tester, glass).width, closeTo(40, 0.1));
    await finger.up();
  });

  testWidgets('disabled, or with less motion asked for, it stays still', (
    tester,
  ) async {
    for (final (onPressed, still) in [(null, false), (() {}, true)]) {
      await tester.pumpWidget(
        app(
          MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: Center(
              child: IconButton(
                onPressed: onPressed,
                icon: const Icon(Icons.edit),
              ),
            ),
          ),
        ),
      );
      final finger = await tester.startGesture(
        tester.getCenter(find.byType(IconButton)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(drawn(tester, glass), const Size(40, 40));
      await finger.up();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('words alone give too', (tester) async {
    await tester.pumpWidget(
      app(
        Center(
          child: TextButton(onPressed: () {}, child: const Text('Cancel')),
        ),
      ),
    );
    final rest = drawn(tester, find.text('Cancel')).width;
    final finger = await tester.startGesture(
      tester.getCenter(find.text('Cancel')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(drawn(tester, find.text('Cancel')).width, greaterThan(rest * 1.03));
    await finger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a title bar button brings its own glass and gets no second', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        Scaffold(
          appBar: GlassAppBar(
            leading: BackButton(onPressed: () {}),
            title: const Text('Title'),
          ),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(BackButton),
        matching: find.byType(Jelly),
      ),
      findsNothing,
    );
  });
}
