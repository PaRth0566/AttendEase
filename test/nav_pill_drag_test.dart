// Regression: dragging the pill along the bar must move it.
//
// The AttendEase `alignmentOverride` patch drives the pill from RootScreen's
// PageController, and it was written as `alignmentOverride ?? tabXAlign` — so
// once RootScreen passes an override (which it always does), the override wins
// unconditionally and the bar's own drag gesture, which only ever writes
// `tabXAlign`, can no longer move the pill. The pill stayed frozen under the
// finger and only snapped at release.
//
// The fix gives an in-progress bar drag precedence over the override, handing
// control back once the page position has caught up to the released tab.
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_nav_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// The bar as RootScreen configures it, but in `off` masking mode so the pill
/// is a plain [AnimatedGlassIndicator] whose `alignment` is readable. The
/// override/drag precedence under test is shared by both masking modes.
Widget _harness({
  required double alignmentOverride,
  required ValueChanged<int> onTabSelected,
  Brightness brightness = Brightness.dark,
}) {
  final light = brightness == Brightness.light;
  return LiquidGlassWidgets.wrap(
    child: MaterialApp(
      theme: light ? AppTheme.lightTheme : AppTheme.darkTheme,
      home: AdaptiveLiquidGlassLayer(
        settings: GlassNavTheme.settings(brightness),
        child: Scaffold(
          extendBody: true,
          body: const SizedBox.expand(),
          bottomNavigationBar: GlassTabBar.bottom(
            selectedIndex: 0,
            alignmentOverride: alignmentOverride,
            onTabSelected: onTabSelected,
            settings: GlassNavTheme.settings(brightness),
            retainIndicatorTint: light,
            indicatorColor: light
                ? GlassNavTheme.selectionTint(brightness)
                : null,
            indicatorSettings: light
                ? GlassNavTheme.travellingPill(brightness)
                : null,
            barHeight: GlassNavTheme.barHeight,
            barBorderRadius: GlassNavTheme.barRadius,
            horizontalPadding: GlassNavTheme.horizontalInset,
            verticalPadding: GlassNavTheme.verticalInset,
            iconSize: GlassNavTheme.iconSize,
            maskingQuality: MaskingQuality.off,
            tabs: const [
              GlassTab(icon: Icon(Icons.dashboard), label: 'A'),
              GlassTab(icon: Icon(Icons.calendar_month), label: 'B'),
              GlassTab(icon: Icon(Icons.person), label: 'C'),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The pill's alignment, read off the keyed resting chip.
///
/// `.off` mode paints two indicators — the resting chip and, while the jelly
/// spring is up, the travelling lens — so a bare `AnimatedGlassIndicator` type
/// match plus `.first` would be silently order-dependent. Both carry the same
/// `alignment`, but the key says which one is meant. See
/// `bottom_nav_pill_test.dart` for why the chip exists.
double _pillX(WidgetTester tester) {
  final dynamic indicator = tester.widget(
    find.byKey(const Key('nav_selection_pill')),
  );
  return (indicator.alignment as Alignment).x;
}

void main() {
  testWidgets(
    'light pill keeps translucent color and its glass lens in motion',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          alignmentOverride: -1,
          onTabSelected: (_) {},
          brightness: Brightness.light,
        ),
      );
      await tester.pumpAndSettle();
      final bar = tester.getRect(find.byType(GlassTabBar));
      final finger = await tester.startGesture(
        Offset(bar.left + bar.width * .2, bar.center.dy),
      );
      await finger.moveBy(Offset(bar.width * .55, 0));
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      final tint = GlassNavTheme.selectionTint(Brightness.light);
      final pill = find.byKey(const Key('nav_selection_pill'));
      final fill = find.descendant(
        of: pill,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color == tint,
        ),
      );
      expect(fill, findsOneWidget);
      expect(
        find.ancestor(
          of: fill,
          matching: find.byWidgetPredicate(
            (widget) => widget is Opacity && widget.opacity == 1,
          ),
        ),
        findsOneWidget,
      );
      expect(tint.a, lessThan(.3));
      expect(
        tester
            .widgetList<AnimatedGlassIndicator>(
              find.byType(AnimatedGlassIndicator),
            )
            .any(
              (indicator) =>
                  indicator.paintGlass &&
                  indicator.thickness > .05 &&
                  indicator.settings!.glassColor.a < .3,
            ),
        isTrue,
      );
      expect(_pillX(tester), greaterThan(-.5));
      await finger.up();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('dragging the bar moves the pill off the override position', (
    tester,
  ) async {
    // Override pins the pill to tab 0 (alignment -1). A bar drag must still win.
    await tester.pumpWidget(
      _harness(alignmentOverride: -1, onTabSelected: (_) {}),
    );
    await tester.pumpAndSettle();

    final Rect bar = tester.getRect(find.byType(GlassTabBar));
    // Grab near the left (tab 0, where the pill is) and drag toward tab 2.
    final gesture = await tester.startGesture(
      Offset(bar.left + bar.width * 0.2, bar.center.dy),
    );
    await tester.pump();
    await gesture.moveBy(Offset(bar.width * 0.55, 0));
    // Successive frames so the pill's tracking spring can travel from the
    // override position toward the finger.
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(
      _pillX(tester),
      greaterThan(-0.5),
      reason: 'the pill should follow the finger, not stay pinned at -1',
    );

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('releasing a drag selects the dragged-to tab', (tester) async {
    int? selected;
    await tester.pumpWidget(
      _harness(alignmentOverride: -1, onTabSelected: (i) => selected = i),
    );
    await tester.pumpAndSettle();

    final Rect bar = tester.getRect(find.byType(GlassTabBar));
    await tester.dragFrom(
      Offset(bar.left + bar.width * 0.2, bar.center.dy),
      Offset(bar.width * 0.6, 0),
    );
    await tester.pumpAndSettle();

    expect(selected, isNotNull);
    expect(selected, greaterThan(0));
  });
}
