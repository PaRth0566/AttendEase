import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../theme/glass_nav_theme.dart';
import 'clear_glass.dart';
import 'glass_action_button.dart';

/// What the nav bar, the Calendar page and the "Add record" button share, so
/// that the button can grow out of the bar like a drop of water.
///
/// Only there while the bar is [ClearGlass]. Elsewhere Calendar shows the button
/// by itself.
class NavBarBud extends InheritedWidget {
  const NavBarBud({
    super.key,
    required this.glass,
    required this.onAddRecord,
    required super.child,
  });

  final GlassBud glass;

  /// Set by Calendar. Null on a day that cannot have a record added.
  final ValueNotifier<VoidCallback?> onAddRecord;

  static NavBarBud? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NavBarBud>();

  @override
  bool updateShouldNotify(NavBarBud oldWidget) =>
      glass != oldWidget.glass || onAddRecord != oldWidget.onAddRecord;
}

/// The "Add record" button on its way out of the nav bar, at rest above it, or
/// on its way back in.
///
/// Lay it out where it rests, [GlassNavTheme.actionGap] above the bar.
class NavBarBudButton extends StatefulWidget {
  const NavBarBudButton({
    super.key,
    required this.glass,
    required this.onPressed,
  });

  final GlassBud glass;

  /// Null sends it back into the bar.
  final VoidCallback? onPressed;

  @override
  State<NavBarBudButton> createState() => _NavBarBudButtonState();
}

class _NavBarBudButtonState extends State<NavBarBudButton>
    with SingleTickerProviderStateMixin {
  /// Rises a little too far and settles.
  static const SpringDescription _out = SpringDescription(
    mass: 1,
    stiffness: 150,
    damping: 16,
  );

  /// Straight back in. A bounce would push it out again.
  static const SpringDescription _in = SpringDescription(
    mass: 1,
    stiffness: 210,
    damping: 29,
  );

  /// From its resting place down to the middle of the bar.
  static const double _travel =
      GlassNavTheme.actionGap +
      (GlassNavTheme.actionHeight + GlassNavTheme.barHeight) / 2;

  /// The longest neck. It has to be about twice the gap it spans, and breaks
  /// shortly before the button arrives.
  static const double _reach = 28;

  /// 0 inside the bar, 1 at rest above it.
  late final AnimationController _grown = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );

  bool get _wanted => widget.onPressed != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _go();
  }

  @override
  void didUpdateWidget(NavBarBudButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.onPressed == null) != (widget.onPressed == null)) _go();
  }

  @override
  void dispose() {
    widget.glass.reach = 0;
    _grown.dispose();
    super.dispose();
  }

  void _go() {
    final double target = _wanted ? 1 : 0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _grown.value = target;
      return;
    }
    if (_grown.value == target && !_grown.isAnimating) return;
    _grown.animateWith(
      SpringSimulation(
        _wanted ? _out : _in,
        _grown.value,
        target,
        _grown.velocity,
        snapToEnd: true,
      ),
    );
  }

  static double _reachAt(double grown) {
    if (grown >= 0.94) return 0;
    // Never quite 0 before it is out, or it would show inside the bar as a
    // second piece of glass.
    return math.max(
      0.01,
      _reach *
          (grown / 0.2).clamp(0.0, 1.0) *
          ((0.94 - grown) / 0.15).clamp(0.0, 1.0),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _grown,
    builder: (context, _) {
      final double grown = _grown.value;
      widget.glass.reach = _reachAt(grown);
      final VoidCallback? onPressed = widget.onPressed;
      if (onPressed == null && grown <= 0.001) return const SizedBox.shrink();
      return IgnorePointer(
        ignoring: onPressed == null,
        child: ExcludeSemantics(
          excluding: onPressed == null,
          child: Transform.translate(
            offset: Offset(0, _travel * (1 - grown)),
            child: Transform.scale(
              // It leaves a little smaller and fills out on the way.
              scale: 0.7 + 0.3 * grown.clamp(0.0, 1.0),
              child: GlassActionButton(
                icon: Icons.add_rounded,
                label: 'Add record',
                bud: widget.glass,
                shown: grown,
                onPressed: onPressed ?? () {},
              ),
            ),
          ),
        ),
      );
    },
  );
}
