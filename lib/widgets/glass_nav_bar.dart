import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/widgets/shared/capsule_shadow.dart';

import '../theme/glass_nav_theme.dart';
import 'clear_glass.dart';
import 'glass_rim.dart';
import 'jelly_nav_bar.dart';

/// The Android app's bottom bar: a floating capsule of [GlassNavTheme] glass.
///
/// The selected tab rests on a quiet tint. Touch the bar, or change page, and
/// the tint lifts into a clear bubble that magnifies the tab under it, slides,
/// and settles again.
///
/// Phones that can bend light get [JellyNavBar]. The bar built here is for the
/// rest: same size, same colours, simpler glass.
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({
    super.key,
    required this.selectedIndex,
    required this.position,
    required this.onTabSelected,
    required this.iconBuilder,
  });

  static const List<String> labels = ['Dashboard', 'Calendar', 'Profile'];

  final int selectedIndex;

  /// Continuous page position, 0 for the first tab. It places the pill, so the
  /// pill tracks a page swipe frame for frame. Only the pill listens to it.
  final ValueListenable<double> position;
  final ValueChanged<int> onTabSelected;

  /// Draws the outline icon, or the [filled] one that shows inside the pill.
  final Widget Function(int index, {required bool filled}) iconBuilder;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final GlassQuality quality = GlassNavTheme.qualityOf(context);
    final bool bends = quality == GlassQuality.premium;
    if (bends && ClearGlass.isReady) {
      return JellyNavBar(
        labels: labels,
        selectedIndex: selectedIndex,
        position: position,
        onTabSelected: onTabSelected,
        iconBuilder: iconBuilder,
      );
    }
    final bool isDark = brightness == Brightness.dark;
    final Color unselected = GlassNavTheme.unselectedContent(brightness);

    final Widget bar = GlassTabBar.bottom(
      selectedIndex: selectedIndex,
      positionSource: position,
      onTabSelected: onTabSelected,
      settings: GlassNavTheme.materialOf(context),
      // Asked for by name because `GlassPage` publishes `standard` to everything
      // under it, and an inherited quality beats the bar's own default: without
      // this the bar is frosted on every device, however fast. It is still
      // capped by the app's `GlassAdaptiveScope`.
      quality: GlassQuality.premium,

      barHeight: GlassNavTheme.barHeight,
      barBorderRadius: GlassNavTheme.barRadius,
      horizontalPadding: GlassNavTheme.horizontalInset,
      verticalPadding: GlassNavTheme.verticalInset,
      iconSize: GlassNavTheme.iconSize,
      iconLabelSpacing: 3,

      indicatorColor: GlassNavTheme.selectionTint(brightness),
      indicatorSettings: GlassNavTheme.lifted(brightness),
      // The motion is only transforms, so every phone gets all of it. Without
      // the lens the pill draws its own edge, which costs no extra pass.
      liquidMotion: true,
      staticIndicator: !bends,
      magnification: 1.14,
      // The simplest glass has its edge drawn around it, which stays put.
      pressScale: quality == GlassQuality.minimal ? 1 : 1.025,
      indicatorPinchStrength: 0,
      // The metaball blend would stretch the pill toward the bar's ends.
      enableBlend: false,
      // Light gathers softly in the glass under the finger.
      interactionGlowColor: Colors.white.withValues(alpha: isDark ? 0.2 : 0.55),
      interactionGlowRadius: 2.4,

      // Cuts the plain icons away under the pill. `off` leaves them there, and
      // the magnified ones print over them as doubled labels.
      maskingQuality: MaskingQuality.high,

      selectedIconColor: GlassNavTheme.selectedIcon(brightness),
      selectedLabelColor: GlassNavTheme.selectedLabel(brightness),
      unselectedIconColor: unselected,
      unselectedLabelColor: unselected,
      labelFontSize: GlassNavTheme.labelSize,
      selectedLabelStyle: GlassNavTheme.labelStyle(selected: true),
      unselectedLabelStyle: GlassNavTheme.labelStyle(selected: false),

      // No glowColor on any tab: the package's halo is a coloured haze across
      // the bar.
      tabs: [
        for (final (index, label) in labels.indexed)
          GlassTab(
            icon: iconBuilder(index, filled: false),
            activeIcon: iconBuilder(index, filled: true),
            label: label,
            semanticLabel: label,
          ),
      ],
    );
    const EdgeInsets inset = EdgeInsets.symmetric(
      horizontal: GlassNavTheme.horizontalInset,
      vertical: GlassNavTheme.verticalInset,
    );
    return CustomPaint(
      painter: isDark
          ? null
          : const CapsuleShadowPainter(
              color: GlassNavTheme.shadow,
              inset: inset,
            ),
      foregroundPainter: quality == GlassQuality.minimal
          ? GlassRimPainter(brightness: brightness, inset: inset)
          : null,
      child: bar,
    );
  }
}
