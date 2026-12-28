import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'glass_drops.dart';
import 'glass_group.dart';

/// Makes a button give like jelly: it swells under the finger, stretches after
/// it, and wobbles as it is let go.
///
/// [round] is for icon buttons, and feels like the back arrow and the
/// dashboard's actions (`GlassDrop`): small enough to swell more and to stretch
/// any way it is pulled. Without it, the feel is that of "Add record".
///
/// Inside a [GlassGroup] a [round] one also runs together with the round ones
/// beside it.
///
/// The website keeps its own buttons, which stay still.
class Jelly extends StatefulWidget {
  const Jelly({
    super.key,
    this.round = false,
    this.enabled = true,
    this.glass,
    required this.child,
  });

  final bool round;
  final bool enabled;

  /// What stretches, behind [child], which then only swells. Without it, [child]
  /// brings its own surface and does both.
  final Widget? glass;
  final Widget child;

  @override
  State<Jelly> createState() => _JellyState();
}

class _JellyState extends State<Jelly> with SingleTickerProviderStateMixin {
  double get _swell => widget.round ? 0.12 : 0.06;

  /// How far it can be pulled. The finger never quite gets it there.
  double get _maxLean => widget.round ? 11 : 12;

  /// At full stretch: longer by this much sideways, or taller.
  static const double _longer = 0.05;
  static const double _taller = 0.1;

  /// The same for a round one: along the pull, and across it.
  static const double _roundLonger = 0.12;
  static const double _roundThinner = 0.06;

  /// About as wide as "Add record". A wider button grows by the same few points
  /// rather than the same share, or it would run off the screen.
  static const double _fullGive = 160;

  /// 0 at rest, 1 held. It passes both on the way.
  late final AnimationController _held = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  final ValueNotifier<Offset> _lean = ValueNotifier(Offset.zero);
  late final GlassBody _body = GlassBody(joins: widget.round);
  GlassGroupBox? _group;
  late final Listenable _motion = Listenable.merge([_held, _lean, _body.tug]);
  Offset _start = Offset.zero;
  bool _holding = false;

  /// A sideways pull that the page underneath can no longer take for a scroll.
  bool _pulling = false;
  double _give = 1;

  /// How far it may be pulled each way just now.
  Offset _limit = const Offset(1, 1);

  /// Whether a sideways pull is this button's to keep.
  bool get _keepsPull => widget.round || _group != null;

  @override
  void initState() {
    super.initState();
    _held.addListener(_tell);
    _lean.addListener(_tell);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // One without glass of its own has nothing to join.
    _group = widget.glass == null ? null : GlassGroup.maybeOf(context);
  }

  void _tell() {
    final GlassGroupBox? group = _group;
    if (group == null) return;
    _body
      ..held = _held.value
      ..pull = Offset(
        _lean.value.dx / math.max(1, _limit.dx),
        _lean.value.dy / math.max(1, _limit.dy),
      );
    group.moved(_body);
  }

  @override
  void dispose() {
    _group?.leave(_body);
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
    if (!widget.enabled) return;
    final double width = context.size?.width ?? 0;
    _give = width > _fullGive ? _fullGive / width : 1;
    _start = event.position;
    _lean.value = Offset.zero;
    _pulling = false;
    _holding = true;
    _body.touch = event.position;
    _group?.hold(_body);
    _springTo(1);
  }

  void _follow(PointerMoveEvent event) {
    if (!_holding || !mounted) return;
    // From where it landed, so that a tap off centre pulls nothing.
    final Offset pull = event.position - _start;
    // The finger is scrolling the page by now, not pressing the button.
    final double scrolled = _keepsPull ? pull.dy.abs() : pull.distance;
    if (!_pulling &&
        scrolled > kTouchSlop &&
        Scrollable.maybeOf(context) != null) {
      _letGo();
      return;
    }
    _body.touch = event.position;
    _limit = _group == null
        ? Offset(_maxLean, _maxLean)
        : _body.reach(
            pull,
            _maxLean * _give,
            (context.size ?? Size.zero).center(Offset.zero).scale(
              _swell * _give,
              _swell,
            ),
          );
    _lean.value = Offset(
      GlassJelly.resist(pull.dx, math.max(1, _limit.dx)),
      GlassJelly.resist(pull.dy, math.max(1, _limit.dy)),
    );
  }

  void _letGo() {
    // The finger may still be down when the button is taken away.
    if (!_holding || !mounted) return;
    _holding = false;
    _springTo(0);
  }

  Matrix4 _shape(double held) {
    final double swell = _swell * held;
    final Offset stretch = _lean.value * (held.clamp(0, 1) / _maxLean);
    if (!widget.round) {
      return Matrix4.diagonal3Values(
        1 + (swell + _longer * stretch.dx.abs()) * _give,
        1 + swell + _taller * stretch.dy.abs(),
        1,
      );
    }
    final double far = math.min(1, stretch.distance);
    final double way = stretch.direction;
    return Matrix4.rotationZ(way)
      ..multiply(
        Matrix4.diagonal3Values(
          1 + swell + _roundLonger * far,
          1 + swell - _roundThinner * far,
          1,
        ),
      )
      ..rotateZ(-way);
  }

  @override
  Widget build(BuildContext context) {
    final Widget? glass = widget.glass;
    if (kIsWeb && glass == null) return widget.child;
    final Widget child = _keepsPull && widget.enabled
        // Keeps a sideways pull from turning the page underneath. It also calls
        // off the tap, as pulling a button is not pressing it.
        ? GestureDetector(
            excludeFromSemantics: true,
            onHorizontalDragStart: (_) => _pulling = true,
            onHorizontalDragUpdate: (_) {},
            child: widget.child,
          )
        : widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _hold,
      onPointerMove: _follow,
      onPointerUp: (_) => _letGo(),
      onPointerCancel: (_) => _letGo(),
      child: AnimatedBuilder(
        animation: _motion,
        builder: (context, _) {
          final double held = _held.value;
          Widget stretched(Widget child) => Transform(
            alignment: Alignment.center,
            transform: _shape(held),
            child: child,
          );
          return Transform.translate(
            offset: _lean.value * held + _body.tug.value,
            child: glass == null
                ? stretched(child)
                : Stack(
                    fit: StackFit.passthrough,
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: GlassBodyScope(
                          body: _body,
                          child: stretched(glass),
                        ),
                      ),
                      Transform.scale(
                        scale: 1 + _swell * held * _give,
                        child: child,
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}
