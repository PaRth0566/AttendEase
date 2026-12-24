import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/widgets/shared/capsule_shadow.dart';

import '../services/haptics.dart';
import '../theme/glass_nav_theme.dart';
import 'clear_glass.dart';
import 'glass_rim.dart';

/// A floating action pill cut from the same glass as the bottom nav bar.
///
/// ## The idea: a tab that floated up out of the bar
///
/// Everything that identifies the bar is reused rather than approximated —
/// [ClearGlass] where the bar has it and [GlassNavTheme.actionMaterialOf] on the
/// rest, a fully-round radius, the nav's label treatment, and the same accent
/// ink the selected tab uses. The pill is shorter than the bar and shares its
/// right edge, so it reads as a member of that family sitting above it rather
/// than a control that happens to be nearby.
///
/// The one thing deliberately *not* borrowed is the selected tab's tint. The
/// bar's own thesis is that everything is glass and contrast comes from the
/// ink, so tinting this would make it a different material — the accent
/// colour on the icon and label is what marks it as the actionable one.
///
/// Must be rendered inside an [AdaptiveLiquidGlassLayer] (the app shell
/// provides one) so the glass has a backdrop to refract.
class GlassActionButton extends StatelessWidget {
  const GlassActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;

  /// Sentence case, like the nav's tab labels. Doubles as the semantic label.
  final String label;

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Color ink = GlassNavTheme.selectedIcon(brightness);

    final Widget content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: GlassNavTheme.iconSize, color: ink),
          const SizedBox(width: 10),
          // Flexible, not bare Text: the 280px cap above clips a long
          // label otherwise instead of ellipsizing it.
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GlassNavTheme.labelStyle(
                selected: true,
              ).copyWith(fontSize: GlassNavTheme.actionLabelSize, color: ink),
            ),
          ),
        ],
      ),
    );

    // The same test GlassNavBar makes, so the two always wear the same glass.
    final bool clear =
        GlassNavTheme.qualityOf(context) == GlassQuality.premium &&
        ClearGlass.isReady;

    // GlassButton lays its content out in a bare Align, which has no
    // widthFactor and so grows to whatever width it is offered. A null width
    // therefore *fills* rather than hugs, and in a Scaffold's FAB slot the
    // offer is the whole screen — which is how this ended up a full-width
    // slab. IntrinsicWidth hands it a tight constraint so it wraps the label.
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: IntrinsicWidth(
        child: CustomPaint(
          painter: brightness == Brightness.dark
              ? null
              : const CapsuleShadowPainter(color: GlassNavTheme.shadow),
          foregroundPainter:
              GlassNavTheme.qualityOf(context) == GlassQuality.minimal
              ? GlassRimPainter(brightness: brightness)
              : null,
          child: clear
              ? _ClearGlassButton(
                  label: label,
                  onPressed: onPressed,
                  child: content,
                )
              : GlassButton.custom(
                  onTap: () {
                    Haptics.tap();
                    onPressed();
                  },
                  label: label,
                  height: GlassNavTheme.actionHeight,
                  shape: const LiquidRoundedSuperellipse(
                    borderRadius: GlassNavTheme.actionRadius,
                  ),
                  settings: GlassNavTheme.actionMaterialOf(context),
                  quality: GlassQuality.premium,
                  useOwnLayer: true,
                  // Matches the bar, where the jelly deform and press bounce
                  // are both off. A little scale is kept because this pill has
                  // no selected/unselected state to change on press — without
                  // it there is no feedback at all.
                  stretch: 0,
                  interactionScale: 1.03,
                  child: content,
                ),
        ),
      ),
    );
  }
}

/// The pill on phones whose nav bar is [ClearGlass].
class _ClearGlassButton extends StatefulWidget {
  const _ClearGlassButton({
    required this.label,
    required this.onPressed,
    required this.child,
  });

  final String label;
  final VoidCallback onPressed;
  final Widget child;

  @override
  State<_ClearGlassButton> createState() => _ClearGlassButtonState();
}

class _ClearGlassButtonState extends State<_ClearGlassButton> {
  bool _pressed = false;

  void _press(bool pressed) => setState(() => _pressed = pressed);

  void _tap() {
    Haptics.tap();
    widget.onPressed();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: widget.label,
    onTap: _tap,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _tap,
      onTapDown: (_) => _press(true),
      onTapUp: (_) => _press(false),
      onTapCancel: () => _press(false),
      child: AnimatedScale(
        scale: _pressed ? 1.03 : 1,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: SizedBox(
          height: GlassNavTheme.actionHeight,
          child: ClearGlass(
            child: Padding(
              // Leaves the bright edge of the glass untouched.
              padding: const EdgeInsets.all(1),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: const StadiumBorder(),
                  color: GlassNavTheme.actionTint(Theme.of(context).brightness),
                ),
                child: Center(child: widget.child),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
