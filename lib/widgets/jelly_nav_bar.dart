import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:liquid_glass_widgets/widgets/shared/capsule_shadow.dart';

import '../theme/glass_nav_theme.dart';
import 'clear_glass.dart';
import 'nav_bar_bud.dart';

/// The bar a phone gets when it can bend light: a capsule of [ClearGlass] with
/// a dark pill on the selected tab.
///
/// Touch it, or change page, and the pill lifts into clear glass, stretches as
/// it travels and wobbles as it lands. The bar swells a little under it and
/// springs back.
///
/// The motion is liquid_glass_easy's. AttendEase uses a patched copy, see
/// `third_party/liquid_glass_easy/README.attendease.md`.
class JellyNavBar extends StatelessWidget {
  const JellyNavBar({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.position,
    required this.onTabSelected,
    required this.iconBuilder,
  });

  final List<String> labels;
  final int selectedIndex;

  /// Continuous page position. The pill rides it through a page swipe.
  final ValueListenable<double> position;
  final ValueChanged<int> onTabSelected;
  final Widget Function(int index, {required bool filled}) iconBuilder;

  static const EdgeInsets _inset = EdgeInsets.symmetric(
    horizontal: GlassNavTheme.horizontalInset,
    vertical: GlassNavTheme.verticalInset,
  );

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Widget bar = LayoutBuilder(
      builder: (context, box) => LiquidGlassTabBar(
        selectedIndex: selectedIndex,
        positionSource: position,
        onChanged: onTabSelected,
        // Replays the icon.
        onReselected: onTabSelected,
        // The app has its own, which follows the student's settings.
        haptics: false,
        width: box.maxWidth - _inset.horizontal,
        height: GlassNavTheme.barHeight,
        margin: EdgeInsets.only(bottom: _inset.bottom),
        capsule: CustomPaint(
          // Glass has no body of its own on a white page.
          painter: brightness == Brightness.dark
              ? null
              : const CapsuleShadowPainter(color: GlassNavTheme.shadow),
          child: ClearGlass(
            bud: NavBarBud.maybeOf(context)?.glass,
            tint: GlassNavTheme.actionTint(brightness),
            child: const SizedBox.expand(),
          ),
        ),
        pillStyle: LiquidGlassTabPillStyle(
          color: GlassNavTheme.selectionTint(brightness),
        ),
        itemStyle: LiquidGlassTabItemStyle(
          selectedColor: GlassNavTheme.selectedIcon(brightness),
          unselectedColor: GlassNavTheme.unselectedContent(brightness),
          iconSize: GlassNavTheme.iconSize,
          labelFontSize: GlassNavTheme.labelSize,
          underGlassLabelFontSize: GlassNavTheme.labelSize,
        ),
        items: [
          for (final (index, label) in labels.indexed)
            LiquidGlassTabBarItem(
              label: label,
              iconBuilder: (_, glyph) => IconTheme(
                data: IconThemeData(color: glyph.color, size: glyph.size),
                child: iconBuilder(index, filled: glyph.selected),
              ),
            ),
        ],
      ),
    );
    return SizedBox(
      height: GlassNavTheme.barHeight + _inset.vertical,
      child: Stack(
        children: [
          // RootScreen has already kept the bar clear of the system's own.
          MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: ExcludeSemantics(child: bar),
          ),
          // The package reads raw touches, which a screen reader cannot send.
          Positioned.fill(
            child: Padding(
              padding: _inset,
              child: Row(
                children: [
                  for (final (index, label) in labels.indexed)
                    Expanded(
                      child: Semantics(
                        container: true,
                        button: true,
                        selected: index == selectedIndex,
                        label: label,
                        onTap: () => onTabSelected(index),
                        child: const SizedBox.expand(),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
