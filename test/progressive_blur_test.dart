// The blur behind a page's title: strongest at the top, gone at the foot, with
// no line where it ends, and never in the way of the title or a touch.
//
// These run without shaders, so what is drawn here is the layered fallback.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_surface.dart';
import 'package:attend_ease/widgets/device_glass_scope.dart';
import 'package:attend_ease/widgets/progressive_blur.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

final _blurs = find.descendant(
  of: find.byType(ProgressiveBlur),
  matching: find.byType(BackdropFilter),
);

class _Page extends StatelessWidget {
  const _Page({this.onBack, this.onAction, this.onRow, this.row});

  final VoidCallback? onBack;
  final VoidCallback? onAction;
  final ValueChanged<int>? onRow;

  /// Paints every row this colour, edge to edge.
  final Color? row;

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      flexibleSpace: const GlassTopBar(),
      leading: BackButton(onPressed: onBack ?? () {}),
      title: const Text('Page'),
      actions: [
        IconButton(onPressed: onAction ?? () {}, icon: const Icon(Icons.sync)),
      ],
    ),
    body: SingleChildScrollView(
      padding: EdgeInsets.only(top: GlassTopBar.inset(context)),
      child: Column(
        children: [
          for (var i = 0; i < 30; i++)
            GestureDetector(
              onTap: () => onRow?.call(i),
              child: Container(
                key: ValueKey(i),
                height: 60,
                width: double.infinity,
                color: row ?? Colors.primaries[i % Colors.primaries.length],
              ),
            ),
        ],
      ),
    ),
  );
}

void main() {
  tearDown(() => ProgressiveBlur.debugShaderSupported = null);

  Future<void> open(
    WidgetTester tester,
    Widget page, {
    ThemeData? theme,
    MediaQueryData Function(MediaQueryData)? media,
  }) async {
    tester.view.padding = FakeViewPadding(top: 24 * tester.view.devicePixelRatio);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: (media ?? (data) => data)(MediaQuery.of(context)),
          child: child!,
        ),
        home: page,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> scroll(WidgetTester tester, double by) async {
    await tester.drag(find.byType(Scrollable).first, Offset(0, -by));
    await tester.pumpAndSettle();
  }

  test('the blur only ever fades on the way down, and starts and ends flat', () {
    double at(double y) => ProgressiveBlur.falloff(y, 0.4);
    expect(at(0), 1);
    expect(at(0.4), 1);
    expect(at(1), 0);
    for (var i = 0; i < 100; i++) {
      expect(at((i + 1) / 100), lessThanOrEqualTo(at(i / 100)));
    }
    expect(at(0.41), greaterThan(0.999));
    expect(at(0.99), lessThan(0.001));
  });

  test('the blur halves at a steady pace, so the page never snaps into focus', () {
    double at(double y) => ProgressiveBlur.blurFalloff(y, 0.4);
    expect(at(0), 1);
    expect(at(0.4), 1);
    expect(at(1), 0);
    for (var i = 0; i < 100; i++) {
      expect(at((i + 1) / 100), lessThanOrEqualTo(at(i / 100)));
    }
    // From a sixth of the blur to a twenty-fourth: soft to almost sharp.
    double where(double left) =>
        [for (var i = 0; i <= 1000; i++) i / 1000].firstWhere((y) => at(y) <= left);
    expect(where(1 / 24) - where(1 / 6), greaterThan(0.15));
  });

  testWidgets('draws nothing at the top of a page, then blurs what scrolls '
      'under the title', (tester) async {
    await open(tester, const _Page());
    expect(_blurs, findsNothing);
    await scroll(tester, 200);
    expect(_blurs, findsNWidgets(ProgressiveBlur.layerCount));
    await scroll(tester, -400);
    expect(_blurs, findsNothing);
  });

  testWidgets('the first row starts right under the bar', (tester) async {
    await open(tester, const _Page());
    expect(tester.getTopLeft(find.byKey(const ValueKey(0))).dy, 24 + 56);
    expect(tester.getSize(find.byType(AppBar)).height, 24 + 56);
  });

  testWidgets('the header buttons and the rows under the blur take touches', (
    tester,
  ) async {
    var back = 0;
    var action = 0;
    int? row;
    await open(
      tester,
      _Page(
        onBack: () => back++,
        onAction: () => action++,
        onRow: (i) => row = i,
      ),
    );
    await scroll(tester, 200);
    await tester.tap(find.byType(BackButton));
    await tester.tap(find.byIcon(Icons.sync));
    // Just below the bar, where the blur is still fading out.
    await tester.tapAt(const Offset(200, 24 + 56 + 10));
    expect(back, 1);
    expect(action, 1);
    expect(row, isNotNull);
  });

  for (final shaders in [true, false]) {
    testWidgets('Android 12 fades the page out instead, '
        '${shaders ? 'with' : 'without'} shaders', (tester) async {
      ProgressiveBlur.debugShaderSupported = shaders;
      await open(
        tester,
        const DeviceGlassScope(androidVersion: 32, child: _Page()),
      );
      await scroll(tester, 200);
      expect(find.byType(ProgressiveBlur), findsNothing);
    });
  }

  testWidgets('Android 13 blurs the page, even without shaders', (
    tester,
  ) async {
    await open(
      tester,
      const DeviceGlassScope(androidVersion: 33, child: _Page()),
    );
    await scroll(tester, 200);
    expect(_blurs, findsNWidgets(ProgressiveBlur.layerCount));
  });

  testWidgets('high contrast hides the page instead of blurring it', (
    tester,
  ) async {
    await open(
      tester,
      const _Page(),
      media: (data) => data.copyWith(highContrast: true),
    );
    await scroll(tester, 200);
    expect(find.byType(ProgressiveBlur), findsNothing);
  });

  testWidgets('asked for less motion, the blur does not ramp', (tester) async {
    await open(
      tester,
      const _Page(),
      media: (data) => data.copyWith(disableAnimations: true),
    );
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(4);
    await tester.pump();
    expect(
      tester.widget<ProgressiveBlur>(find.byType(ProgressiveBlur)).strength,
      1,
    );
  });

  /// The screen's pixels, one per logical pixel.
  Future<({ByteData bytes, int width})> pixels(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byType(RepaintBoundary).first,
        );
        final image = await boundary.toImage();
        final bytes = (await image.toByteData())!;
        final result = (bytes: bytes, width: image.width);
        image.dispose();
        return result;
      }))!;

  int red(({ByteData bytes, int width}) shot, int x, int y) =>
      shot.bytes.getUint8((y * shot.width + x) * 4);

  testWidgets('blurs the top, leaves the foot alone, with no line between', (
    tester,
  ) async {
    // Black and white columns: sideways contrast is what a blur takes away.
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          child: Stack(
            children: [
              Row(
                children: [
                  for (var i = 0; i < 100; i++)
                    Expanded(
                      child: ColoredBox(
                        color: i.isEven ? Colors.black : Colors.white,
                        child: const SizedBox.expand(),
                      ),
                    ),
                ],
              ),
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 200,
                child: ProgressiveBlur(sigma: 16, solidUntil: 0.3),
              ),
            ],
          ),
        ),
      ),
    );
    final shot = await pixels(tester);
    // The middle of a black column and of the white one beside it.
    double contrast(int y) =>
        (red(shot, 412, y) - red(shot, 404, y)).abs() / 255;
    expect(contrast(10), lessThan(0.02));
    expect(contrast(198), greaterThan(0.98));
    expect(contrast(220), 1);
    for (var y = 0; y < 220; y++) {
      expect((contrast(y + 1) - contrast(y)).abs(), lessThan(0.08), reason: '$y');
    }
  });

  for (final (name, theme, worst) in [
    ('light', AppTheme.lightTheme, Colors.black),
    ('dark', AppTheme.darkTheme, Colors.white),
  ]) {
    testWidgets('$name: no row of the header stands out as a line', (
      tester,
    ) async {
      await open(tester, _Page(row: worst), theme: theme);
      await scroll(tester, 200);
      final shot = await pixels(tester);
      for (var y = 0; y < 220; y++) {
        expect(
          (red(shot, 400, y + 1) - red(shot, 400, y)).abs(),
          lessThanOrEqualTo(5),
          reason: 'row $y',
        );
      }
    });
  }

  for (final (name, theme, worst) in [
    ('light', AppTheme.lightTheme, Colors.black),
    ('dark', AppTheme.darkTheme, Colors.white),
  ]) {
    testWidgets('$name: the title stays readable over the worst page', (
      tester,
    ) async {
      await open(tester, _Page(row: worst), theme: theme);
      await scroll(tester, 200);
      final shot = await pixels(tester);
      final Rect title = tester.getRect(find.text('Page'));
      final double ink = theme.appBarTheme.titleTextStyle!.color!
          .computeLuminance();
      var lowest = double.infinity;
      for (var y = title.top.ceil(); y < title.bottom.floor(); y++) {
        // Beside the title, clear of the buttons.
        final at = (y * shot.width + 400) * 4;
        final double behind = Color.fromARGB(
          255,
          shot.bytes.getUint8(at),
          shot.bytes.getUint8(at + 1),
          shot.bytes.getUint8(at + 2),
        ).computeLuminance();
        lowest = math.min(
          lowest,
          (math.max(ink, behind) + 0.05) / (math.min(ink, behind) + 0.05),
        );
      }
      expect(lowest, greaterThanOrEqualTo(4.5));
    });
  }
}
