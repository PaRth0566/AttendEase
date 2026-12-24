import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_nav_theme.dart';
import 'package:attend_ease/widgets/glass_nav_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/widgets/shared/drop_placement.dart';
import 'package:liquid_glass_widgets/utils/draggable_indicator_physics.dart';
import 'package:liquid_glass_widgets/widgets/surfaces/shared/tab_bar_bottom_internal.dart';

const _icons = [
  (Icons.dashboard_outlined, Icons.dashboard_rounded),
  (Icons.calendar_month_outlined, Icons.calendar_month_rounded),
  (Icons.person_outline_rounded, Icons.person_rounded),
];

/// The bar under the same page root RootScreen gives it. RootScreen itself
/// pulls in three database-backed tab screens.
Widget _harness({
  required int selectedIndex,
  required ValueChanged<int> onTabSelected,
  ValueListenable<double>? position,
  Brightness brightness = Brightness.light,
  VoidCallback? onBuildIcon,
}) {
  return LiquidGlassWidgets.wrap(
    child: MaterialApp(
      theme: brightness == Brightness.dark
          ? AppTheme.darkTheme
          : AppTheme.lightTheme,
      home: Builder(
        builder: (context) => GlassPage(
          settings: GlassNavTheme.materialOf(context),
          child: Scaffold(
            extendBody: true,
            body: ListView(
              children: List.generate(
                30,
                (i) => ListTile(title: Text('row $i')),
              ),
            ),
            bottomNavigationBar: GlassNavBar(
              selectedIndex: selectedIndex,
              position:
                  position ??
                  AlwaysStoppedAnimation(selectedIndex.toDouble()),
              onTabSelected: onTabSelected,
              iconBuilder: (i, {required filled}) => Builder(
                builder: (_) {
                  onBuildIcon?.call();
                  return Icon(filled ? _icons[i].$2 : _icons[i].$1);
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// How far the pill is stretched, as (width, height) factors.
({double x, double y}) _pillScale(WidgetTester tester) {
  final transform = DraggableIndicatorPhysics.buildDropTransform(
    tester
        .widget<AnimatedGlassIndicator>(
          find.byKey(const Key('nav_selection_pill')),
        )
        .dropStretch!,
  );
  return (x: transform.entry(0, 0), y: transform.entry(1, 1));
}

/// A page slide from Dashboard to Calendar, driven the way RootScreen does.
class _Slide extends StatefulWidget {
  const _Slide();

  @override
  State<_Slide> createState() => _SlideState();
}

class _SlideState extends State<_Slide> with SingleTickerProviderStateMixin {
  late final _page = AnimationController.unbounded(vsync: this, value: 0);

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _page,
    builder: (context, _) => _harness(
      selectedIndex: _page.value.round(),
      position: _page,
      onTabSelected: (i) => _page.animateTo(
        i.toDouble(),
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOutCubicEmphasized,
      ),
    ),
  );
}

void main() {
  // The bar cross-fades between selected and unselected variants, so a label
  // can be mounted once or twice depending on the tab. That count is package
  // internals — assert only that each label is present.

  testWidgets('glass nav bar renders all three tabs without throwing',
      (tester) async {
    await tester.pumpWidget(_harness(selectedIndex: 0, onTabSelected: (_) {}));
    await tester.pumpAndSettle();

    expect(find.text('Dashboard'), findsWidgets);
    expect(find.text('Calendar'), findsWidgets);
    expect(find.text('Profile'), findsWidgets);
    expect(find.byIcon(Icons.dashboard_rounded), findsOneWidget);
    expect(find.byIcon(Icons.dashboard_outlined), findsOneWidget);
    // The shader pipeline compiling and painting is the real risk here.
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders in dark theme too', (tester) async {
    await tester.pumpWidget(_harness(
      selectedIndex: 2,
      onTabSelected: (_) {},
      brightness: Brightness.dark,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Profile'), findsWidgets);
    expect(find.byIcon(Icons.person_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a tab reports its index', (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(
      _harness(selectedIndex: 0, onTabSelected: taps.add),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Calendar').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Profile').first);
    await tester.pumpAndSettle();

    expect(taps, [1, 2]);
  });

  testWidgets('the page root does not hold the bar down to frosted glass', (
    tester,
  ) async {
    // GlassPage publishes `standard` to everything below it, and an inherited
    // quality beats the bar's own default. That kept the lens off on every
    // phone while the bar looked correctly configured.
    await tester.pumpWidget(_harness(selectedIndex: 0, onTabSelected: (_) {}));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TabIndicator>(find.byType(TabIndicator)).quality,
      GlassQuality.premium,
    );
  });

  testWidgets('the pill moves like a drop: it stretches, wobbles, settles', (
    tester,
  ) async {
    await tester.pumpWidget(const _Slide());
    await tester.pumpAndSettle();
    expect(_pillScale(tester).x, closeTo(1, 0.001));

    await tester.tap(find.text('Calendar').first);
    var widest = 1.0;
    var narrowest = 1.0;
    for (var frame = 0; frame < 90; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      final scale = _pillScale(tester);
      expect(scale.x * scale.y, closeTo(1, 0.001), reason: 'water keeps volume');
      // Any flatter and the icon stands proud of the pill.
      expect(scale.y, greaterThan(0.75));
      if (scale.x > widest) widest = scale.x;
      // Only the swing back counts, not the start.
      if (widest > 1.05 && scale.x < narrowest) narrowest = scale.x;
    }

    expect(widest, greaterThan(1.05), reason: 'it draws out along its path');
    expect(narrowest, lessThan(0.995), reason: 'it swings back past round');
    await tester.pumpAndSettle();
    expect(_pillScale(tester).x, closeTo(1, 0.001));
  });

  testWidgets('a page swipe moves the pill and rebuilds nothing else', (
    tester,
  ) async {
    final position = ValueNotifier<double>(0);
    addTearDown(position.dispose);
    var iconBuilds = 0;
    await tester.pumpWidget(
      _harness(
        selectedIndex: 0,
        onTabSelected: (_) {},
        position: position,
        onBuildIcon: () => iconBuilds++,
      ),
    );
    await tester.pumpAndSettle();

    // Lift the pill first. The first frame it reaches a tab, that tab's icon
    // is built once.
    position.value = 0.2;
    await tester.pumpAndSettle();
    iconBuilds = 0;

    final chip = find.descendant(
      of: find.byKey(const Key('nav_selection_pill')),
      matching: find.byType(LensMotion),
    );
    final before = tester.getTopLeft(chip).dx;
    final size = tester.renderObject<RenderBox>(chip).size;
    for (var step = 1; step <= 20; step++) {
      position.value = 0.2 + step * 0.01;
      await tester.pump(const Duration(milliseconds: 16));
      // A new size would have the lens re-rasterise its shape every frame.
      expect(tester.renderObject<RenderBox>(chip).size, size);
    }

    expect(iconBuilds, 0);
    expect(tester.getTopLeft(chip).dx, greaterThan(before + 10));
  });

  testWidgets('extendBody reports the bar height as body bottom padding',
      (tester) async {
    late double bottomPadding;
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: AdaptiveLiquidGlassLayer(
            child: Scaffold(
              extendBody: true,
              body: Builder(builder: (context) {
                bottomPadding = MediaQuery.paddingOf(context).bottom;
                return const SizedBox.shrink();
              }),
              bottomNavigationBar: GlassTabBar.bottom(
                selectedIndex: 0,
                onTabSelected: (_) {},
                tabs: const [
                  GlassTab(icon: Icon(Icons.home), label: 'A'),
                  GlassTab(icon: Icon(Icons.search), label: 'B'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // This is what the three tab screens add to their scroll padding, so if it
    // ever came back as zero their last row would sit under the glass.
    expect(bottomPadding, greaterThan(0));
  });
}
