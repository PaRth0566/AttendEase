import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../theme/glass_nav_theme.dart';
import 'clear_glass.dart';

/// Round glass buttons that run together like drops of water when one is pulled
/// toward another, in the manner of Apple's `GlassEffectContainer`.
///
/// Left alone they are separate circles. Every `GlassCircle` inside takes part,
/// up to [ClearGlass.maxDrops] of them. Phones without [ClearGlass] keep plain
/// circles.
class GlassDrops extends StatefulWidget {
  const GlassDrops({super.key, required this.child});

  final Widget child;

  /// Whether [context] is inside one that is drawing its circles for them.
  static bool contains(BuildContext context) => _of(context) != null;

  static Set<GlassDropBox>? _of(BuildContext context, {bool listen = true}) =>
      (listen
              ? context.dependOnInheritedWidgetOfExactType<_Drops>()
              : context.getInheritedWidgetOfExactType<_Drops>())
          ?.boxes;

  @override
  State<GlassDrops> createState() => _GlassDropsState();
}

class _GlassDropsState extends State<GlassDrops> {
  final Set<GlassDropBox> _boxes = {};

  @override
  Widget build(BuildContext context) {
    if (!GlassNavTheme.isClear(context)) return widget.child;
    return ClearGlass(
      // The bar these sit in has already blurred the page.
      softens: false,
      drops: _boxes,
      child: _Drops(boxes: _boxes, child: widget.child),
    );
  }
}

class _Drops extends InheritedWidget {
  const _Drops({required this.boxes, required super.child});

  final Set<GlassDropBox> boxes;

  @override
  bool updateShouldNotify(_Drops oldWidget) => boxes != oldWidget.boxes;
}

/// How glass gives under a finger.
abstract final class GlassJelly {
  /// Loose enough to overshoot a few times before it rests.
  static const SpringDescription spring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 15,
  );

  /// Gives easily at first and less and less toward [limit].
  static double resist(double pull, double limit) =>
      pull.sign * limit * (1 - 1 / (pull.abs() * 0.8 / limit + 1));
}

/// One button of a [GlassDrops]. It swells under the finger, stretches after it
/// into the next button, and wobbles as it is let go.
class GlassDrop extends StatefulWidget {
  const GlassDrop({super.key, required this.size, required this.child});

  final double size;
  final Widget child;

  @override
  State<GlassDrop> createState() => _GlassDropState();
}

class _GlassDropState extends State<GlassDrop>
    with SingleTickerProviderStateMixin {
  static const double _swell = 0.12;

  /// How far it can be pulled. The finger never quite gets it there.
  static const double _maxLean = 11;

  /// Less up and down, where the app bar would cut the glass off.
  static const double _maxLeanY = 3;

  /// How far the next button comes to meet one at full stretch.
  static const double _tug = 3;

  /// At full stretch: longer by this much, and thinner by less.
  static const double _longer = 0.12;
  static const double _thinner = 0.06;

  /// 0 at rest, 1 held. It passes both on the way.
  late final AnimationController _held = AnimationController.unbounded(
    vsync: this,
    value: 0,
  )..addListener(_tugNext);

  /// Where the finger has pulled it.
  final ValueNotifier<Offset> _lean = ValueNotifier(Offset.zero);

  /// How far a neighbour being pulled has drawn it along.
  final ValueNotifier<double> _tugged = ValueNotifier(0);

  late final Listenable _motion = Listenable.merge([_held, _lean, _tugged]);

  Offset _start = Offset.zero;
  _GlassDropState? _left;
  _GlassDropState? _right;

  /// How far it is pulled sideways, -1 to 1.
  double get _stretch => _held.value.clamp(0, 1) * _lean.value.dx / _maxLean;

  @override
  void initState() {
    super.initState();
    _lean.addListener(_tugNext);
  }

  @override
  void dispose() {
    _held.dispose();
    _lean.dispose();
    _tugged.dispose();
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
    _findNeighbours();
    _springTo(1);
  }

  void _follow(PointerMoveEvent event) {
    // From where it landed, so that a tap off centre pulls nothing.
    final Offset pull = event.position - _start;
    _lean.value = Offset(
      GlassJelly.resist(pull.dx, _maxLean),
      GlassJelly.resist(pull.dy, _maxLeanY),
    );
  }

  void _findNeighbours() {
    _left = _right = null;
    final double x = _centre;
    for (final box in GlassDrops._of(context, listen: false)!) {
      final _GlassDropState other = (box as _RenderDropBox).drop;
      if (other == this || !other.mounted) continue;
      final double gap = other._centre - x;
      if (gap < 0 && (_left == null || other._centre > _left!._centre)) {
        _left = other;
      }
      if (gap > 0 && (_right == null || other._centre < _right!._centre)) {
        _right = other;
      }
    }
  }

  double get _centre {
    final RenderBox box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero)).dx;
  }

  /// The button it is pulled toward leans in to meet it.
  void _tugNext() {
    final double stretch = _stretch;
    if (_left?.mounted ?? false) {
      _left!._tugged.value = stretch < 0 ? -stretch * _tug : 0;
    }
    if (_right?.mounted ?? false) {
      _right!._tugged.value = stretch > 0 ? -stretch * _tug : 0;
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _hold,
    onPointerMove: _follow,
    onPointerUp: (_) => _springTo(0),
    onPointerCancel: (_) => _springTo(0),
    child: AnimatedBuilder(
      animation: _motion,
      builder: (context, child) {
        final double held = _held.value;
        final double swell = 1 + _swell * held;
        final double stretch = _stretch.abs();
        return Transform.translate(
          offset: _lean.value * held + Offset(_tugged.value, 0),
          child: Stack(
            alignment: Alignment.center,
            children: [
              // The glass stretches. What is on it only swells.
              Transform.scale(
                scaleX: swell + _longer * stretch,
                scaleY: swell - _thinner * stretch,
                child: _DropBox(
                  drop: this,
                  boxes: GlassDrops._of(context)!,
                  stretch: stretch,
                  child: SizedBox.square(dimension: widget.size),
                ),
              ),
              Transform.scale(scale: swell, child: child),
            ],
          ),
        );
      },
      child: SizedBox.square(
        dimension: widget.size,
        // Keeps a sideways pull from turning the page underneath. It also calls
        // off the tap, as pulling a button is not pressing it.
        child: GestureDetector(
          excludeFromSemantics: true,
          onHorizontalDragUpdate: (_) {},
          child: Center(child: widget.child),
        ),
      ),
    ),
  );
}

/// Tells the glass where the drop is.
class _DropBox extends SingleChildRenderObjectWidget {
  const _DropBox({
    required this.drop,
    required this.boxes,
    required this.stretch,
    required super.child,
  });

  final _GlassDropState drop;
  final Set<GlassDropBox> boxes;
  final double stretch;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDropBox(drop, boxes)..stretch = stretch;

  // The glass reads it afresh every frame, so there is nothing to repaint.
  @override
  void updateRenderObject(BuildContext context, _RenderDropBox renderObject) =>
      renderObject.stretch = stretch;
}

class _RenderDropBox extends RenderProxyBox with GlassDropBox {
  _RenderDropBox(this.drop, this.boxes);

  final _GlassDropState drop;
  final Set<GlassDropBox> boxes;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    boxes.add(this);
  }

  @override
  void detach() {
    boxes.remove(this);
    super.detach();
  }
}
