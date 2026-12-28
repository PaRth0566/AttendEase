import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

/// Gives a page a controller that glides on the mouse wheel.
///
/// A wheel sends whole notches of about 100 pixels, and Flutter jumps by each
/// one. Browsers ease between them, so a page here felt rougher than the web
/// around it. Trackpads and fingers already send fine movement and are left
/// alone.
class WebSmoothScroll extends StatefulWidget {
  const WebSmoothScroll({super.key, required this.builder});

  final Widget Function(BuildContext context, ScrollController controller)
  builder;

  @override
  State<WebSmoothScroll> createState() => _WebSmoothScrollState();
}

class _WebSmoothScrollState extends State<WebSmoothScroll> {
  bool _enabled = false;
  late final _controller = _GlideController(() => _enabled);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = !MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}

class _GlideController extends ScrollController {
  _GlideController(this.enabled);

  final bool Function() enabled;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _GlidePosition(
    enabled: enabled,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _GlidePosition extends ScrollPositionWithSingleContext {
  _GlidePosition({
    required this.enabled,
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  /// Anything finer than this comes from a trackpad.
  static const _notch = 40.0;
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 210,
    ratio: 1,
  );

  final bool Function() enabled;
  ScrollActivity? _glide;
  double _goal = 0;

  @override
  void pointerScroll(double delta) {
    if (delta.abs() < _notch || !enabled()) {
      super.pointerScroll(delta);
      return;
    }
    // Notches add up while the page is still on its way.
    final gliding = _glide != null && identical(activity, _glide);
    final goal = ((gliding ? _goal : pixels) + delta).clamp(
      minScrollExtent,
      maxScrollExtent,
    );
    if (goal == pixels) {
      if (gliding) goIdle();
      return;
    }
    if (gliding && goal == _goal) return;
    _goal = goal;
    final velocity = gliding ? activity!.velocity : 0.0;
    updateUserScrollDirection(
      delta > 0 ? ScrollDirection.reverse : ScrollDirection.forward,
    );
    final next = BallisticScrollActivity(
      this,
      ScrollSpringSimulation(_spring, pixels, goal, velocity),
      context.vsync,
      false,
    );
    beginActivity(next);
    _glide = next;
  }
}
