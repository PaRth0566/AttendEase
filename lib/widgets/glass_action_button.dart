import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/widgets/shared/capsule_shadow.dart';

import '../services/haptics.dart';
import '../theme/glass_nav_theme.dart';
import 'clear_glass.dart';
import 'glass_drops.dart';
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
    this.bud,
    this.shown = 1,
  });

  /// What it grows out of. Only [ClearGlass] can.
  final GlassBud? bud;

  /// How far it has grown, 0 to 1. The label and the shadow come last.
  final double shown;

  final IconData icon;

  /// Sentence case, like the nav's tab labels. Doubles as the semantic label.
  final String label;

  final VoidCallback onPressed;

  double get _late => ((shown - 0.55) / 0.35).clamp(0, 1);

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
    final bool clear = GlassNavTheme.isClear(context);

    // GlassButton lays its content out in a bare Align, which has no
    // widthFactor and so grows to whatever width it is offered. A null width
    // therefore *fills* rather than hugs, and in a Scaffold's FAB slot the
    // offer is the whole screen — which is how this ended up a full-width
    // slab. IntrinsicWidth hands it a tight constraint so it wraps the label.
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: IntrinsicWidth(
        child: CustomPaint(
          painter: clear || brightness == Brightness.dark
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
                  bud: bud,
                  opacity: _late,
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
    required this.bud,
    required this.opacity,
    required this.child,
  });

  final GlassBud? bud;

  /// Of everything on the glass, not of the glass.
  final double opacity;

  final String label;
  final VoidCallback onPressed;
  final Widget child;

  @override
  State<_ClearGlassButton> createState() => _ClearGlassButtonState();
}

class _ClearGlassButtonState extends State<_ClearGlassButton>
    with SingleTickerProviderStateMixin {
  static const double _swell = 0.06;

  /// How far it can be pulled. The finger never quite gets it there.
  static const double _maxLean = 12;

  /// At full stretch: longer by this much sideways, or taller.
  static const double _longer = 0.05;
  static const double _taller = 0.1;

  /// How far it reaches for the bar below when pulled all the way down.
  static const double _reach = 24;

  /// 0 at rest, 1 held. It passes both on the way.
  late final AnimationController _held = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  final ValueNotifier<Offset> _lean = ValueNotifier(Offset.zero);
  late final Listenable _motion = Listenable.merge([_held, _lean]);
  Offset _start = Offset.zero;

  @override
  void dispose() {
    widget.bud?.pull = 0;
    _held.dispose();
    _lean.dispose();
    super.dispose();
  }

  void _springTo(double target) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _held.animateWith(
      SpringSimulation(GlassJelly.spring, _held.value, target, _held.velocity),
    );
  }

  void _hold(PointerDownEvent event) {
    _start = event.position;
    _lean.value = Offset.zero;
    _springTo(1);
  }

  void _follow(PointerMoveEvent event) {
    // From where it landed, so that a tap off centre pulls nothing.
    final Offset pull = event.position - _start;
    _lean.value = Offset(
      GlassJelly.resist(pull.dx, _maxLean),
      GlassJelly.resist(pull.dy, _maxLean),
    );
  }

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
    child: Listener(
      onPointerDown: _hold,
      onPointerMove: _follow,
      onPointerUp: (_) => _springTo(0),
      onPointerCancel: (_) => _springTo(0),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: SizedBox(
          height: GlassNavTheme.actionHeight,
          child: AnimatedBuilder(
            animation: _motion,
            child: widget.child,
            builder: (context, child) {
              final double held = _held.value;
              final double swell = 1 + _swell * held;
              final Offset stretch =
                  _lean.value * (held.clamp(0, 1) / _maxLean);
              widget.bud?.pull = _reach * math.max(0, stretch.dy);
              return Transform.translate(
                offset: _lean.value * held,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // The glass stretches. What is on it only swells.
                    Positioned.fill(
                      child: Transform.scale(
                        scaleX: swell + _longer * stretch.dx.abs(),
                        scaleY: swell + _taller * stretch.dy.abs(),
                        // The tint would show where the button ends and the
                        // neck begins.
                        child: _glass(
                          context,
                          tinted: 1 - math.max(0, stretch.dy),
                        ),
                      ),
                    ),
                    Transform.scale(
                      scale: swell,
                      child: Opacity(opacity: widget.opacity, child: child),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    ),
  );

  Widget _glass(BuildContext context, {required double tinted}) {
    final Brightness brightness = Theme.of(context).brightness;
    final Color tint = GlassNavTheme.actionTint(brightness);
    const Color shadow = GlassNavTheme.shadow;
    return CustomPaint(
      painter: brightness == Brightness.dark
          ? null
          : CapsuleShadowPainter(
              color: shadow.withValues(alpha: shadow.a * widget.opacity),
            ),
      child: ClearGlass(
        bud: widget.bud,
        isBud: true,
        child: Padding(
          // Leaves the bright edge of the glass untouched.
          padding: const EdgeInsets.all(1),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: tint.withValues(alpha: tint.a * widget.opacity * tinted),
            ),
          ),
        ),
      ),
    );
  }
}
