// The bar for phones that can bend light. Tests cannot run its shaders, so the
// pill is driven through the package's own bar, without the glass, and the
// widget around it is checked on the package's plain fallback.
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/jelly_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
// ignore: implementation_imports
import 'package:liquid_glass_easy/src/widgets/components/bottom_nav_bar/liquid_glass_animated_nav_bar.dart';
// ignore: implementation_imports
import 'package:liquid_glass_easy/src/widgets/components/bottom_nav_bar/liquid_glass_nav_bar_layout.dart';

const _labels = ['Dashboard', 'Calendar', 'Profile'];
const double _tab = (384 - 8) / 3;

/// Stands in for RootScreen: a page position, and the tab it has settled on.
class _Host extends StatefulWidget {
  const _Host(this.position);

  final ValueNotifier<double> position;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int selected = 0;

  void select(int index) => setState(() => selected = index);

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(
        width: 448,
        height: 90,
        child: LiquidGlassAnimatedNavBar(
          body: const SizedBox.expand(),
          selectedIndex: selected,
          onChanged: select,
          positionSource: widget.position,
          capsule: const SizedBox.expand(),
          barLiteGlass: true,
          pillLiteGlass: true,
          sampleBackground: false,
          layout: const LiquidGlassTabBarLayout(
            itemCount: 3,
            width: 384,
            height: 62,
            bottomMargin: 14,
            padding: 4,
          ),
          items: [
            for (final label in _labels)
              LiquidGlassTabBarItem(icon: Icons.circle, label: label),
          ],
        ),
      ),
    ),
  );
}

void main() {
  late ValueNotifier<double> position;
  setUp(() => position = ValueNotifier(0));
  tearDown(() => position.dispose());

  /// Which tab the middle of the pill is over, as a fraction.
  double pillAt(WidgetTester tester) {
    final Rect pill = tester.getRect(
      find.byKey(const ValueKey('lg-nav-pill-under')),
    );
    final double left = tester
        .getRect(find.byType(LiquidGlassAnimatedNavBar))
        .left;
    return (pill.center.dx - left - 36 - _tab / 2) / _tab;
  }

  // Without Impeller the package keeps re-reading the page behind it, so there
  // is always another frame to wait for.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 90; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> slide(
    WidgetTester tester,
    double from,
    double to, {
    void Function(double at)? onFrame,
  }) async {
    for (var i = 1; i <= 20; i++) {
      position.value = from + (to - from) * i / 20;
      await tester.pump(const Duration(milliseconds: 16));
      onFrame?.call(position.value);
    }
  }

  testWidgets('the pill rides a page swipe, there and back', (tester) async {
    await tester.pumpWidget(_Host(position));
    await settle(tester);
    expect(pillAt(tester), closeTo(0, 0.01));

    final host = tester.state<_HostState>(find.byType(_Host));
    await slide(
      tester,
      0,
      1,
      onFrame: (at) {
        // PageView names the new page halfway across.
        if (at >= 0.5 && host.selected == 0) host.select(1);
        expect(pillAt(tester), closeTo(at, 0.08));
      },
    );
    await settle(tester);
    expect(pillAt(tester), closeTo(1, 0.01));

    // Let go early, and the page goes back where it was.
    await slide(tester, 1, 1.3);
    expect(pillAt(tester), greaterThan(1.2));
    await slide(tester, 1.3, 1);
    await settle(tester);
    expect(pillAt(tester), closeTo(1, 0.01));
    expect(host.selected, 1);
  });

  testWidgets('after a tap the page follows, and does not pull the pill back', (
    tester,
  ) async {
    await tester.pumpWidget(_Host(position));
    await settle(tester);
    final Rect bar = tester.getRect(find.byType(LiquidGlassAnimatedNavBar));
    await tester.tapAt(Offset(bar.left + 36 + _tab * 2.5, bar.center.dy));
    expect(tester.state<_HostState>(find.byType(_Host)).selected, 2);

    var furthest = 0.0;
    await slide(
      tester,
      0,
      2,
      onFrame: (at) {
        final double pill = pillAt(tester);
        expect(pill, greaterThan(furthest - 0.1), reason: 'it only goes on');
        if (pill > furthest) furthest = pill;
      },
    );
    await settle(tester);
    expect(pillAt(tester), closeTo(2, 0.01));

    // The next swipe has the pill again.
    await slide(tester, 2, 1.6);
    expect(pillAt(tester), closeTo(1.6, 0.08));
    await slide(tester, 1.6, 2);
    await settle(tester);
  });

  testWidgets('a change of tab with no slide still moves the pill', (
    tester,
  ) async {
    await tester.pumpWidget(_Host(position));
    await settle(tester);
    // "Remove animations" jumps the page.
    position.value = 2;
    tester.state<_HostState>(find.byType(_Host)).select(2);
    await settle(tester);
    expect(pillAt(tester), closeTo(2, 0.01));

    await slide(tester, 2, 1.5);
    expect(pillAt(tester), closeTo(1.5, 0.08));
    await slide(tester, 1.5, 2);
    await settle(tester);
  });

  testWidgets('a finger on the bar takes the pill from a sliding page', (
    tester,
  ) async {
    await tester.pumpWidget(_Host(position));
    await settle(tester);
    await slide(tester, 0, 0.4);
    final Rect bar = tester.getRect(find.byType(LiquidGlassAnimatedNavBar));
    await tester.tapAt(Offset(bar.left + 36 + _tab * 2.5, bar.center.dy));
    await slide(tester, 0.4, 2);
    await settle(tester);
    expect(pillAt(tester), closeTo(2, 0.01));
  });

  testWidgets('a screen reader finds three buttons it can press', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final taps = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          bottomNavigationBar: JellyNavBar(
            labels: _labels,
            selectedIndex: 1,
            position: position,
            onTabSelected: taps.add,
            iconBuilder: (_, {required filled}) => const Icon(Icons.circle),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final (index, label) in _labels.indexed) {
      final node = find.bySemanticsLabel(label);
      expect(node, findsOneWidget);
      expect(
        tester.getSemantics(node),
        isSemantics(
          label: label,
          isButton: true,
          isSelected: index == 1,
          hasTapAction: true,
        ),
      );
      tester.semantics.tap(find.semantics.byLabel(label));
    }
    expect(taps, [0, 1, 2]);
    handle.dispose();
  });
}
