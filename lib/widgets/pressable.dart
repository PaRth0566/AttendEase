import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// A tappable surface that gives under the finger and springs back.
///
/// Every tappable card and tile goes through this, so the whole app shares one
/// feel. Honors reduced motion, which turns the movement off.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.borderRadius,
    this.enableFeedback = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final BorderRadius? borderRadius;
  final bool enableFeedback;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  /// 0 at rest, 1 pressed. It swings a little past rest on the way back.
  late final AnimationController _press = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );

  static final SpringDescription _down = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 160),
  );
  static final SpringDescription _up = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 420),
    bounce: 0.5,
  );

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _setPressed(bool value) {
    if (widget.onTap == null && widget.onLongPress == null) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    final double target = value ? 1 : 0;
    if (_press.value == target && !_press.isAnimating) return;
    _press.animateWith(
      SpringSimulation(
        value ? _down : _up,
        _press.value,
        target,
        _press.velocity,
        snapToEnd: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool interactive = widget.onTap != null || widget.onLongPress != null;

    return AnimatedBuilder(
      animation: _press,
      builder: (context, child) => Transform.scale(
        scale: 1 - (1 - widget.pressedScale) * _press.value,
        child: child,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: widget.borderRadius,
        clipBehavior: widget.borderRadius != null ? Clip.antiAlias : Clip.none,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onTapDown: interactive ? (_) => _setPressed(true) : null,
          onTapUp: interactive ? (_) => _setPressed(false) : null,
          onTapCancel: interactive ? () => _setPressed(false) : null,
          borderRadius: widget.borderRadius,
          enableFeedback: widget.enableFeedback,
          child: widget.child,
        ),
      ),
    );
  }
}
