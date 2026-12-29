import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'web_glass.dart';
import 'web_palette.dart';
import 'web_rendering.dart';

/// One value on a spring. Stepped by hand rather than through an
/// AnimationController because glass needs several of these pulling on the same
/// shape at once, each aimed somewhere new while it is still moving.
class _Spring {
  _Spring(this.value) : target = value;

  double value;
  double target;
  double velocity = 0;

  void snap(double to) {
    value = target = to;
    velocity = 0;
  }

  /// [damping] below 1 overshoots, and the lower it is the longer it wobbles.
  void step(double dt, double stiffness, double damping) {
    final drag = 2 * damping * math.sqrt(stiffness);
    velocity += (stiffness * (target - value) - drag * velocity) * dt;
    value += velocity * dt;
  }

  bool settled(double distance) =>
      (target - value).abs() < distance && velocity.abs() < distance * 20;
}

/// The two edges of a lens along one axis, each on its own spring. The one in
/// front is stiffer, so the lens draws out as it leaves and gathers itself as
/// it lands. Both are damped enough to arrive once, without rattling.
class _Flow {
  final start = _Spring(0), end = _Spring(0);
  bool _forward = true;

  double get length => end.value - start.value;
  double get rest => end.target - start.target;
  bool get settled => start.settled(0.12) && end.settled(0.12);

  /// How far it is drawn out, 0 to 1, signed by the way it is heading.
  double get pull {
    final drawn = (length / math.max(rest, 8) - 1) / 0.9;
    return drawn.clamp(0.0, 1.0) * (_forward ? 1 : -1);
  }

  double get calm =>
      (1 - (start.velocity.abs() + end.velocity.abs()) / 240).clamp(0.0, 1.0);

  /// Whether that moved either end.
  bool aim(double from, double to) {
    if (from == start.target && to == end.target) return false;
    if ((from + to - start.target - end.target).abs() > 0.5) {
      _forward = from + to > start.value + end.value;
    }
    start.target = from;
    end.target = to;
    return true;
  }

  /// [following] keeps it close to something already moving, like a finger.
  void step(double dt, {bool following = false}) {
    final front = following ? 1500.0 : 470.0;
    final back = following ? 620.0 : 215.0;
    start.step(dt, _forward ? back : front, _forward ? 0.72 : 0.86);
    end.step(dt, _forward ? front : back, _forward ? 0.86 : 0.72);
  }

  void snap() {
    start.snap(start.target);
    end.snap(end.target);
  }

  /// Keeps its volume: longer this way means thinner the other, and squashed
  /// means fatter.
  double get squeeze => math
      .pow(math.max(rest, 8) / math.max(length, 8), 0.3)
      .clamp(0.78, 1.07)
      .toDouble();
}

/// Runs [step] in small, even slices of time, so the springs behave the same
/// at 30, 60 and 120 frames a second.
mixin _SpringTicker<T extends StatefulWidget> on State<T>
    implements TickerProvider {
  // Made on first use, so glass nobody touches never owns one.
  Ticker? _ticker;
  final frame = ValueNotifier(0);
  Duration _last = Duration.zero;

  void step(double dt);
  bool get settled;
  void snapAll();

  bool get still =>
      WebRendering.duration(context, const Duration(seconds: 1)) ==
      Duration.zero;

  bool get moving => _ticker?.isActive ?? false;
  bool get resting => settled && !moving;

  void wake() {
    if (still) {
      snapAll();
      frame.value++;
    } else if (!moving) {
      _last = Duration.zero;
      (_ticker ??= createTicker(_tick)).start();
    }
  }

  void _tick(Duration elapsed) {
    if (still) {
      snapAll();
      _ticker?.stop();
      frame.value++;
      return;
    }
    final seconds = math.min(
      (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond,
      0.05,
    );
    _last = elapsed;
    final slices = (seconds * 240).ceil();
    for (var i = 0; i < slices; i++) {
      step(seconds / slices);
    }
    if (settled) {
      snapAll();
      _ticker?.stop();
    }
    frame.value++;
  }

  @override
  void dispose() {
    _ticker?.dispose();
    frame.dispose();
    super.dispose();
  }
}

double _tanh(double x) {
  final e = math.exp(2 * x.clamp(-8.0, 8.0));
  return (e - 1) / (e + 1);
}

/// Makes a piece of glass give under the finger: it swells when pressed, leans
/// toward wherever it is dragged, and wobbles back into shape when let go.
class GlassPress extends StatefulWidget {
  const GlassPress({
    super.key,
    required this.child,
    this.swell = 0.05,
    this.lean = 4,
    this.enabled = true,
  });

  final Widget child;

  /// How much bigger it gets while held, as a share of its size.
  final double swell;

  /// The furthest it is pulled out of place, in pixels.
  final double lean;
  final bool enabled;

  @override
  State<GlassPress> createState() => _GlassPressState();
}

class _GlassPressState extends State<GlassPress>
    with SingleTickerProviderStateMixin, _SpringTicker {
  final _press = _Spring(0), _x = _Spring(0), _y = _Spring(0);
  Offset? _origin;
  double _swellX = 0, _swellY = 0;

  @override
  void step(double dt) {
    final held = _origin != null;
    _press.step(dt, held ? 700 : 380, held ? 0.62 : 0.34);
    for (final axis in [_x, _y]) {
      axis.step(dt, held ? 600 : 320, held ? 0.8 : 0.36);
    }
  }

  @override
  bool get settled =>
      _press.settled(0.02) && _x.settled(0.08) && _y.settled(0.08);

  @override
  void snapAll() {
    for (final spring in [_press, _x, _y]) {
      spring.snap(spring.target);
    }
  }

  void _down(PointerDownEvent event) {
    if (!widget.enabled || still) return;
    final size = context.size ?? Size.zero;
    if (size.isEmpty) return;
    // A share of a wide button would be a big jump, so cap it in pixels.
    _swellX = math.min(widget.swell, 7 / size.width);
    _swellY = math.min(widget.swell, 5 / size.height);
    _origin = event.position;
    _press.target = 1;
    wake();
  }

  void _move(PointerMoveEvent event) {
    final origin = _origin;
    if (origin == null) return;
    final by = event.position - origin;
    // That is the page being scrolled, not the glass being pulled.
    if (by.dy.abs() > 28) {
      _up();
      return;
    }
    _x.target = widget.lean * _tanh(by.dx / 90);
    _y.target = widget.lean * 0.6 * _tanh(by.dy / 60);
    wake();
  }

  void _up([PointerEvent? _]) {
    if (_origin == null) return;
    _origin = null;
    _press.target = _x.target = _y.target = 0;
    wake();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: AnimatedBuilder(
      animation: frame,
      child: widget.child,
      builder: (context, child) {
        // Pulled one way, it thins the other.
        final pullX = _x.value.abs() * 0.006, pullY = _y.value.abs() * 0.006;
        return Transform(
          alignment: Alignment.center,
          transformHitTests: false,
          transform: Matrix4.identity()
            ..translateByDouble(_x.value, _y.value, 0, 1)
            ..scaleByDouble(
              1 + _swellX * _press.value + pullX - pullY * 0.6,
              1 + _swellY * _press.value + pullY - pullX * 0.6,
              1,
              1,
            ),
          child: child,
        );
      },
    ),
  );
}

/// Where a lens is at this moment and what shape it is.
@immutable
class GlassLens {
  const GlassLens(
    this.rect, {
    this.radius = 999,
    this.pull = 0,
    this.zoom = 1,
    this.calm = 1,
  });

  final Rect rect;
  final double radius;

  /// How far it is drawn out along its path, -1 to 1. A round lens trails off
  /// behind like a drop.
  final double pull;

  /// How much it magnifies what is under it.
  final double zoom;

  /// 0 while it is moving fast, 1 at rest. The light inside its edge gathers
  /// as it comes to a stop.
  final double calm;

  /// The shape while it is not drawn out, which the graphics card can fill and
  /// outline without tracing it first. Null while it is a drop.
  RRect? get plain {
    final h = rect.height;
    if (radius < h / 2 || pull.abs() < 0.02 || rect.width < h) {
      return RRect.fromRectAndRadius(
        rect,
        Radius.circular(math.min(radius, rect.shortestSide / 2)),
      );
    }
    return null;
  }

  Path get path {
    if (plain case final plain?) return Path()..addRRect(plain);
    final h = rect.height, amount = pull.abs();
    // Two round ends, the trailing one smaller. The sides leave each end level
    // and swell from one to the other, so there is no corner anywhere.
    final front = h / 2, back = front * (1 - 0.36 * amount);
    final left = pull > 0 ? back : front, right = pull > 0 ? front : back;
    final y = rect.center.dy;
    final a = Offset(rect.left + left, y), b = Offset(rect.right - right, y);
    final middle = (a.dx + b.dx) / 2;
    return Path()
      ..moveTo(a.dx, y - left)
      ..cubicTo(middle, y - left, middle, y - right, b.dx, y - right)
      ..arcTo(
        Rect.fromCircle(center: b, radius: right),
        -math.pi / 2,
        math.pi,
        false,
      )
      ..cubicTo(middle, y + right, middle, y + left, a.dx, y + left)
      ..arcTo(
        Rect.fromCircle(center: a, radius: left),
        math.pi / 2,
        math.pi,
        false,
      )
      ..close();
  }
}

/// Paints [child] only inside the lens, magnified by it, or only outside it.
///
/// Together the two let a label change colour exactly where the glass passes
/// over it. The child keeps its own layer, so a moving lens moves a clip and
/// repaints nothing. Taps are unaffected.
class _LensWindow extends SingleChildRenderObjectWidget {
  _LensWindow({
    required this.frame,
    required this.lens,
    required this.inside,
    required Widget child,
  }) : super(child: RepaintBoundary(child: child));

  final Listenable frame;
  final GlassLens? Function() lens;
  final bool inside;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLensWindow(frame, lens, inside);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderLensWindow)
      ..lens = lens
      ..markNeedsPaint();
  }
}

class _RenderLensWindow extends RenderProxyBox {
  _RenderLensWindow(this.frame, this.lens, this.inside);

  final Listenable frame;
  GlassLens? Function() lens;
  final bool inside;
  final _clip = LayerHandle<ContainerLayer>();

  @override
  bool get isRepaintBoundary => true;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    frame.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    frame.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final lens = this.lens();
    if (lens == null) {
      _clip.layer = null;
      if (!inside) super.paint(context, offset);
      return;
    }
    // Room for focus rings, shadows and a pressed button's swell.
    final bounds = (Offset.zero & size).inflate(60);
    void window(PaintingContext context, Offset offset) {
      if (!inside || lens.zoom == 1) {
        super.paint(context, offset);
        return;
      }
      final at = lens.rect.center;
      context.pushTransform(
        needsCompositing,
        offset,
        Matrix4.identity()
          ..translateByDouble(
            at.dx * (1 - lens.zoom),
            at.dy * (1 - lens.zoom),
            0,
            1,
          )
          ..scaleByDouble(lens.zoom, lens.zoom, 1, 1),
        super.paint,
      );
    }

    final old = _clip.layer;
    // The rim of the lens covers this edge, and a soft one would have to be
    // worked out on the processor for every frame.
    if (inside) {
      if (lens.plain case final plain?) {
        _clip.layer = context.pushClipRRect(
          needsCompositing,
          offset,
          bounds,
          plain,
          window,
          clipBehavior: Clip.hardEdge,
          oldLayer: old is ClipRRectLayer ? old : null,
        );
        return;
      }
    }
    _clip.layer = context.pushClipPath(
      needsCompositing,
      offset,
      bounds,
      inside
          ? lens.path
          : (Path()
              ..fillType = PathFillType.evenOdd
              ..addRect(bounds)
              ..addPath(lens.path, Offset.zero)),
      window,
      clipBehavior: Clip.hardEdge,
      oldLayer: old is ClipPathLayer ? old : null,
    );
  }
}

/// Leaves out the button a lens has come to rest on.
///
/// Cutting a hole for the lens in the whole row is only worth it in flight. The
/// browser does it on the processor, again for every frame the page scrolls.
class _UnderLens extends SingleChildRenderObjectWidget {
  const _UnderLens({
    required this.frame,
    required this.covered,
    required Widget child,
  }) : super(child: child);

  final Listenable frame;
  final bool Function() covered;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderUnderLens(frame, covered);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderUnderLens)
      ..covered = covered
      .._check();
  }
}

class _RenderUnderLens extends RenderProxyBox {
  _RenderUnderLens(this.frame, this.covered);

  final Listenable frame;
  bool Function() covered;
  bool _left = false;

  void _check() {
    if (covered() != _left) markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    frame.addListener(_check);
  }

  @override
  void detach() {
    frame.removeListener(_check);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _left = covered();
    if (!_left) super.paint(context, offset);
  }
}

/// A label the lens draws itself while it covers the button.
class GlassLitLabel {
  GlassLitLabel(this.rect, this.painter);

  final Rect rect;
  final TextPainter painter;
}

/// The glass of the lens. Everything about its motion comes through [lens] and
/// [repaint], so nothing is rebuilt while it moves.
class GlassLensPainter extends CustomPainter {
  GlassLensPainter({
    required this.lens,
    required Listenable repaint,
    required this.palette,
    this.tint,
    this.labels,
  }) : super(repaint: repaint);

  final GlassLens? Function() lens;
  final WebPalette palette;

  /// Null is clear glass. A colour tints it and edges it.
  final Color Function()? tint;
  final Iterable<GlassLitLabel> Function()? labels;

  /// The first lens of each kind also draws itself once as a stretched drop,
  /// too faint to see. The graphics card compiles a program per kind of
  /// drawing, and otherwise that would hold up the first tap.
  static final _primed = <(bool, bool)>{};

  @override
  void paint(Canvas canvas, Size size) {
    final lens = this.lens();
    if (lens == null) return;
    if (_primed.add((tint == null, palette.dark))) {
      canvas.saveLayer(null, Paint()..color = const Color(0x02000000));
      _draw(
        canvas,
        GlassLens(
          lens.rect.inflate(1),
          radius: lens.radius,
          pull: 0.6,
          zoom: 1.03,
        ),
      );
      canvas.restore();
    }
    _draw(canvas, lens);
  }

  void _draw(Canvas canvas, GlassLens lens) {
    final rect = lens.rect, plain = lens.plain;
    final path = plain == null ? lens.path : null;
    void shape(Paint paint, [double inset = 0]) {
      if (plain != null) {
        canvas.drawRRect(plain.deflate(inset), paint);
      } else {
        canvas.drawPath(path!, paint);
      }
    }

    final color = tint?.call();
    Color white(double light, double dark) =>
        Colors.white.withValues(alpha: palette.mix(light, dark));
    Paint line(double width, Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;

    if (color == null && !palette.dark) {
      // A rounded rectangle blurs in one cheap step, whatever its size.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(1).shift(const Offset(0, 3)),
          Radius.circular(rect.height / 2),
        ),
        Paint()
          ..color = const Color(0x2623251F)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    }

    shape(
      color == null
          ? (Paint()
              ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, [
                white(0.98, 0.25),
                white(0.80, 0.12),
              ]))
          : (Paint()..color = color.withValues(alpha: palette.mix(0.10, 0.18))),
    );

    if (labels case final labels?) {
      canvas.save();
      plain != null
          ? canvas.clipRRect(plain, doAntiAlias: false)
          : canvas.clipPath(path!, doAntiAlias: false);
      for (final label in labels()) {
        if (!label.rect.overlaps(rect)) continue;
        final text = label.painter;
        final fit = math.min(1.0, (label.rect.width - 12) / text.width);
        canvas
          ..save()
          ..translate(rect.center.dx, rect.center.dy)
          ..scale(lens.zoom)
          ..translate(
            label.rect.center.dx - rect.center.dx,
            label.rect.center.dy - rect.center.dy,
          )
          ..scale(fit);
        text.paint(canvas, Offset(-text.width / 2, -text.height / 2));
        canvas.restore();
      }
      canvas.restore();
    }

    // Light gathered inside the edge. Only while it is whole: tracing a drop
    // costs the most, and in flight there is no time to see it.
    if (plain != null && lens.calm > 0) {
      final glow = palette.mix(0.55, 0.10) * lens.calm;
      for (final (width, share) in const [
        (4.5, 0.18),
        (3.0, 0.3),
        (1.7, 0.5),
      ]) {
        shape(
          line(width, Colors.white.withValues(alpha: glow * share)),
          width / 2,
        );
      }
    }
    Paint rim(double strength) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = ui.Gradient.linear(
        rect.topLeft,
        rect.bottomRight,
        [
          white(strength, 0.5 * strength),
          white(0.35 * strength, 0.06 * strength),
          white(0.9 * strength, 0.3 * strength),
        ],
        const [0, 0.5, 1],
      );
    if (color == null && palette.dark) {
      // Dark glass is all rim, so it keeps it in flight.
      shape(rim(1), plain == null ? 0 : 0.5);
      return;
    }
    shape(line(color == null ? 1 : 1.3, color ?? const Color(0x1A23251F)));
    if (plain != null && lens.calm > 0) shape(rim(lens.calm), 1.3);
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(GlassLensPainter old) => old.palette != palette;
}

/// A group of buttons sharing one lens: choosing another makes it flow across
/// to it, along the row or down to the next. Each button is wrapped in a
/// [GlassFlowTarget].
class GlassFlow extends StatefulWidget {
  const GlassFlow({super.key, required this.child, this.radius = 999});

  final Widget child;
  final double radius;

  @override
  State<GlassFlow> createState() => _GlassFlowState();
}

class _GlassFlowState extends State<GlassFlow>
    with SingleTickerProviderStateMixin, _SpringTicker {
  final _across = _Flow(), _down = _Flow();
  final _tint = _Spring(1);
  final _targets = <_GlassFlowTargetState>{};
  final _labels = <_GlassFlowTargetState, GlassLitLabel>{};
  Color _from = Colors.transparent, _to = Colors.transparent;
  bool _ready = false, _queued = false, _snapNext = false;
  Brightness? _brightness;
  bool _rethemed = false;

  @override
  void step(double dt) {
    _across.step(dt);
    _down.step(dt);
    _tint.step(dt, 260, 1);
  }

  @override
  bool get settled => _across.settled && _down.settled && _tint.settled(0.005);

  @override
  void snapAll() {
    _across.snap();
    _down.snap();
    _tint.snap(1);
  }

  /// The button the lens is on, or on its way to. The choice itself changes a
  /// frame earlier, while the lens still stands over the last one.
  _GlassFlowTargetState? _over;

  /// Whether the lens stands still over [target] and draws its label.
  bool _covers(_GlassFlowTargetState target) =>
      _ready && resting && _over == target && _labels.containsKey(target);

  GlassLens? _lens() {
    if (!_ready) return null;
    final width = math.max(_across.length, 8) * _down.squeeze;
    final height = math.max(_down.length, 8) * _across.squeeze;
    // Heading for another row it stays a plain capsule; a drop would lean.
    final level = _down.pull.abs() < 0.05;
    return GlassLens(
      Rect.fromCenter(
        center: Offset(
          (_across.start.value + _across.end.value) / 2,
          (_down.start.value + _down.end.value) / 2,
        ),
        width: width,
        height: height,
      ),
      radius: widget.radius,
      pull: level ? _across.pull : 0,
      zoom: 1 + 0.06 * _across.pull.abs(),
      calm: math.min(_across.calm, _down.calm),
    );
  }

  Color _color() => Color.lerp(_from, _to, _tint.value.clamp(0.0, 1.0))!;

  /// Reads where the buttons are, once this frame has laid them out.
  void _measure({bool snap = false}) {
    _snapNext = _snapNext || snap;
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) _aim();
    });
  }

  void _aim() {
    final group = context.findRenderObject() as RenderBox?;
    Rect? place(_GlassFlowTargetState target) {
      if (!target.mounted || group == null || !group.hasSize) return null;
      final box = target.context.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) return null;
      return box.localToGlobal(Offset.zero, ancestor: group) & box.size;
    }

    for (final label in _labels.values) {
      label.painter.dispose();
    }
    _labels.clear();
    _rethemed = false;
    for (final target in _targets) {
      final text = target.widget.label;
      final at = text == null ? null : place(target);
      if (at == null) continue;
      _labels[target] = GlassLitLabel(
        at,
        TextPainter(
          text: target._span,
          textAlign: TextAlign.center,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(),
      );
    }

    // One lens cannot sit on two buttons, so they draw their own fill.
    final chosen = _targets.where((target) => target.widget.selected);
    final target = chosen.length == 1 ? chosen.first : null;
    final at = target == null ? null : place(target);
    if (at == null) {
      if (_ready) {
        setState(() => _ready = false);
        frame.value++;
      }
      return;
    }
    _over = target;
    final movedX = _across.aim(at.left, at.right);
    final movedY = _down.aim(at.top, at.bottom);
    final color = target!.widget.color;
    final recolored = color != _to;
    if (recolored) {
      _from = _color();
      _to = color;
      _tint
        ..value = 0
        ..velocity = 0
        ..target = 1;
    }
    if (!_ready || _snapNext) {
      _from = _to;
      snapAll();
      if (!_ready) setState(() => _ready = true);
      frame.value++;
    } else if (movedX || movedY || recolored) {
      wake();
    } else {
      frame.value++;
    }
    _snapNext = false;
  }

  /// A new theme is not a new choice: the lens takes [target]'s colour with the
  /// rest of the page, not a frame later and easing.
  void _retheme(_GlassFlowTargetState target) {
    if (!_rethemed) return;
    _labels[target]?.painter
      ?..text = target._span
      ..layout();
    if (!target.widget.selected) return;
    _from = _to = target.widget.color;
    _tint.snap(1);
  }

  @override
  void dispose() {
    for (final label in _labels.values) {
      label.painter.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lit = _targets.any((target) => target.widget.label != null);
    final brightness = WebPalette.of(context).brightness;
    _rethemed |= _brightness != null && _brightness != brightness;
    _brightness = brightness;
    return _FlowScope(
      flow: this,
      ready: _ready,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.passthrough,
        children: [
          NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              // The window was resized; the choice did not change.
              _measure(snap: true);
              return false;
            },
            // Where the lens draws the label itself, the button underneath is
            // left out. Otherwise the lens is tinted glass over the top.
            child: _LensWindow(
              frame: frame,
              lens: () => lit && !resting ? _lens() : null,
              inside: false,
              child: SizeChangedLayoutNotifier(child: widget.child),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: GlassLensPainter(
                    lens: _lens,
                    repaint: frame,
                    palette: WebPalette.of(context),
                    tint: _color,
                    labels: () => _labels.values,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FlowScope extends InheritedWidget {
  const _FlowScope({
    required this.flow,
    required this.ready,
    required super.child,
  });

  final _GlassFlowState flow;
  final bool ready;

  @override
  bool updateShouldNotify(_FlowScope old) =>
      old.ready != ready || old.flow != flow;
}

/// One button in a [GlassFlow].
class GlassFlowTarget extends StatefulWidget {
  const GlassFlowTarget({
    super.key,
    required this.selected,
    required this.color,
    required this.builder,
    this.label,
    this.labelStyle,
  });

  final bool selected;
  final Color color;

  /// Text in the middle of the button. The lens draws it in [color] as it
  /// passes over, so it lights up along the edge of the glass.
  final String? label;
  final TextStyle? labelStyle;

  /// [filled] is whether the button should draw its own selected look, which
  /// it does whenever there is no lens to do it.
  final Widget Function(BuildContext context, {required bool filled}) builder;

  @override
  State<GlassFlowTarget> createState() => _GlassFlowTargetState();
}

class _GlassFlowTargetState extends State<GlassFlowTarget> {
  _GlassFlowState? _flow;

  TextSpan get _span => TextSpan(
    text: widget.label,
    style: widget.labelStyle?.copyWith(color: widget.color),
  );

  @override
  void didUpdateWidget(GlassFlowTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.color != widget.color) _flow?._retheme(this);
  }

  void _leave() {
    _flow
      ?.._targets.remove(this)
      .._measure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final flow = context.dependOnInheritedWidgetOfExactType<_FlowScope>()?.flow;
    if (flow != _flow) {
      _leave();
      _flow = flow?.._targets.add(this);
    }
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _flow?._measure();
    final carried =
        context.dependOnInheritedWidgetOfExactType<_FlowScope>()?.ready ??
        false;
    final button = widget.builder(context, filled: widget.selected && !carried);
    final flow = _flow;
    if (flow == null) return button;
    return _UnderLens(
      frame: flow.frame,
      covered: () => flow._covers(this),
      child: button,
    );
  }
}

/// Tabs with a glass lens that flows to the selected one, and that can be
/// dragged along the bar.
class GlassTabs extends StatefulWidget {
  const GlassTabs({
    super.key,
    required this.count,
    required this.selectedIndex,
    required this.onSelect,
    required this.itemBuilder,
    required this.height,
    this.widths,
    this.position,
    this.semanticLabels,
  });

  final int count;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  /// Builds an item twice: as it looks on the bar, and [lit] as it looks
  /// through the lens. Use [GlassLabel] for its text.
  final Widget Function(BuildContext context, int index, {required bool lit})
  itemBuilder;
  final double height;

  /// Null shares the available width equally.
  final List<double>? widths;

  /// Where the lens is headed when something else moves it, such as a page
  /// being swiped. Null sends it to [selectedIndex].
  final double? position;
  final List<String>? semanticLabels;

  @override
  State<GlassTabs> createState() => _GlassTabsState();
}

class _GlassTabsState extends State<GlassTabs>
    with SingleTickerProviderStateMixin, _SpringTicker {
  final _flow = _Flow(), _press = _Spring(0);
  List<double> _widths = const [];
  double? _finger;

  double get _aim =>
      _finger ?? widget.position ?? widget.selectedIndex.toDouble();
  double get _total => _widths.fold(0.0, (sum, width) => sum + width);

  @override
  void step(double dt) {
    _flow.step(dt, following: _finger != null || widget.position != null);
    _press.step(
      dt,
      _press.target == 1 ? 620 : 300,
      _press.target == 1 ? 0.8 : 0.5,
    );
  }

  @override
  bool get settled => _flow.settled && _press.settled(0.02);

  @override
  void snapAll() {
    _flow.snap();
    _press.snap(_press.target);
  }

  /// Whether the lens stands still, exactly over the selected tab.
  bool get _home =>
      resting &&
      _finger == null &&
      _press.target == 0 &&
      _aim == widget.selectedIndex;

  GlassLens _lens() {
    // The ends of the bar are walls: an overshoot squashes against them.
    final total = _total;
    var start = math.max(_flow.start.value, -1.5);
    final width = math.max(math.min(_flow.end.value, total + 1.5) - start, 8.0);
    var pull = _flow.pull;
    if (Directionality.of(context) == TextDirection.rtl) {
      start = total - start - width;
      pull = -pull;
    }
    return GlassLens(
      Rect.fromCenter(
        center: Offset(start + width / 2, widget.height / 2),
        width: width + math.min(0.06 * width, 6) * _press.value,
        height: widget.height * (_flow.squeeze + 0.06 * _press.value),
      ),
      pull: pull,
      zoom: 1 + 0.06 * pull.abs() + 0.05 * _press.value,
      calm: _flow.calm,
    );
  }

  /// The resting edges of the lens at a fractional tab position.
  (double, double) _edgesAt(double at) {
    final last = widget.count - 1;
    final inside = at.clamp(0.0, last.toDouble());
    final from = math.min(inside.floor(), math.max(0, last - 1));
    final between = inside - from;
    var start = 0.0;
    for (var i = 0; i < from; i++) {
      start += _widths[i];
    }
    final width = _widths[from];
    final next = from < last ? _widths[from + 1] : width;
    start += width * between;
    var end = start + width + (next - width) * between;
    // Pushed past the last tab, it squashes against the end of the bar.
    final past = (at - inside) * width;
    if (past > 0) start += 18 * _tanh(past / 90);
    if (past < 0) end += 18 * _tanh(past / 90);
    return (start, end);
  }

  void _retarget(List<double> widths) {
    final resized = !listEquals(widths, _widths);
    _widths = widths;
    final (start, end) = _edgesAt(_aim);
    final changed = _flow.aim(start, end);
    if (resized || (changed && still)) {
      snapAll();
    } else if (changed) {
      wake();
    }
  }

  void _drag(DragUpdateDetails details) {
    final ltr = Directionality.of(context) == TextDirection.ltr;
    final by = details.delta.dx / (_total / widget.count) * (ltr ? 1 : -1);
    _finger = ((_finger ?? _aim) + by).clamp(-1.0, widget.count.toDouble());
    final (start, end) = _edgesAt(_finger!);
    if (_flow.aim(start, end)) wake();
  }

  void _drop() {
    final at = _finger;
    if (at == null) return;
    setState(() => _finger = null);
    final target = at.round().clamp(0, widget.count - 1);
    if (target != widget.selectedIndex) widget.onSelect(target);
  }

  void _hold(bool held) {
    if (still && held) return;
    _press.target = held ? 1 : 0;
    wake();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.widths case final widths?) return _build(context, widths);
    return LayoutBuilder(
      builder: (context, constraints) => _build(
        context,
        List.filled(widget.count, constraints.maxWidth / widget.count),
      ),
    );
  }

  Widget _build(BuildContext context, List<double> widths) {
    _retarget(widths);
    final p = WebPalette.of(context);
    Widget row({required bool lit}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < widget.count; i++)
          SizedBox(
            width: widths[i],
            height: widget.height,
            child: lit
                ? widget.itemBuilder(context, i, lit: true)
                : _UnderLens(
                    frame: frame,
                    covered: () => _home && i == widget.selectedIndex,
                    child: _button(context, p, i),
                  ),
          ),
      ],
    );
    return Listener(
      onPointerDown: (_) => _hold(true),
      onPointerUp: (_) => _hold(false),
      onPointerCancel: (_) => _hold(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onHorizontalDragUpdate: _drag,
        onHorizontalDragEnd: (_) => _drop(),
        onHorizontalDragCancel: _drop,
        child: SizedBox(
          width: _total,
          height: widget.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              _LensWindow(
                frame: frame,
                lens: () => _home ? null : _lens(),
                inside: false,
                child: row(lit: false),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: GlassLensPainter(
                        lens: _lens,
                        repaint: frame,
                        palette: p,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: _LensWindow(
                      frame: frame,
                      lens: _lens,
                      inside: true,
                      child: row(lit: true),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _button(BuildContext context, WebPalette p, int i) => Semantics(
    key: widget.semanticLabels == null
        ? null
        : ValueKey(widget.semanticLabels![i]),
    button: true,
    selected: i == widget.selectedIndex,
    label: widget.semanticLabels?[i],
    onTap: () => widget.onSelect(i),
    child: ExcludeSemantics(
      child: InkWell(
        customBorder: const StadiumBorder(),
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: i == widget.selectedIndex
            ? Colors.transparent
            : p.ink.withValues(alpha: 0.05),
        focusColor: p.accentSoft,
        onTap: () => widget.onSelect(i),
        child: widget.itemBuilder(context, i, lit: false),
      ),
    ),
  );
}

/// The text of a tab. The copy seen through the lens is decoration, so only
/// the plain one counts as text on the page.
class GlassLabel extends StatelessWidget {
  const GlassLabel(
    this.text, {
    super.key,
    required this.style,
    required this.lit,
    this.wrap = false,
  });

  final String text;
  final TextStyle style;
  final bool lit;
  final bool wrap;

  @override
  Widget build(BuildContext context) => lit
      ? RichText(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textAlign: TextAlign.center,
          softWrap: wrap,
          textScaler: MediaQuery.textScalerOf(context),
        )
      : Text(text, textAlign: TextAlign.center, softWrap: wrap, style: style);
}

/// Eases [child] in, and its height along with it, whenever [id] changes. For
/// what a row of buttons switches between, so the page under the lens moves as
/// smoothly as the lens does.
class GlassReveal extends StatefulWidget {
  const GlassReveal({super.key, required this.id, required this.child});

  final Object? id;
  final Widget child;

  @override
  State<GlassReveal> createState() => _GlassRevealState();
}

class _GlassRevealState extends State<GlassReveal>
    with SingleTickerProviderStateMixin {
  late final _in = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 320),
  );
  late final _ease = CurvedAnimation(parent: _in, curve: Curves.easeOutCubic);

  @override
  void didUpdateWidget(GlassReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id == widget.id) return;
    if (WebRendering.duration(context, _in.duration!) == Duration.zero) {
      _in.value = 1;
    } else {
      _in.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ease.dispose();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: WebRendering.duration(context, const Duration(milliseconds: 280)),
    curve: Curves.easeOutCubic,
    alignment: Alignment.topCenter,
    clipBehavior: Clip.none,
    child: AnimatedBuilder(
      animation: _ease,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) => Opacity(
        opacity: 0.15 + 0.85 * _ease.value,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - _ease.value)),
          child: child,
        ),
      ),
    ),
  );
}

/// A small switch between views: a sunken track with the same flowing lens as
/// the navigation.
class GlassSegments extends StatelessWidget {
  const GlassSegments({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  final List<String> options;
  final int selected;
  final ValueChanged<int> onSelect;

  static const _track = 3.0;

  static TextStyle _style(Color color, {required bool compact}) => TextStyle(
    fontFamily: 'Inter',
    fontSize: compact ? 12 : 13,
    fontWeight: FontWeight.w600,
    color: color,
  );

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final natural = [
      for (final option in options)
        TextPainter.computeWidth(
              text: TextSpan(
                text: option,
                style: _style(p.ink, compact: false),
              ),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            ).ceilToDouble() +
            28,
    ];
    final needed = natural.fold(2 * _track, (sum, width) => sum + width);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < needed;
        final widths = compact
            ? List.filled(
                options.length,
                (constraints.maxWidth - 2 * _track) / options.length,
              )
            : natural;
        // Squeezed onto a phone, the labels wrap and the track grows to fit.
        var height = 36.0;
        if (compact) {
          height = 44;
          for (final option in options) {
            final text = TextPainter(
              text: TextSpan(text: option, style: _style(p.ink, compact: true)),
              textAlign: TextAlign.center,
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout(maxWidth: math.max(widths.first - 10, 1));
            height = math.max(height, text.height.ceilToDouble() + 12);
            text.dispose();
          }
        }
        return DecoratedBox(
          decoration: ShapeDecoration(
            color: p.sunken,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(height > 50 ? 22 : 999),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(_track),
            child: Material(
              type: MaterialType.transparency,
              child: GlassTabs(
                count: options.length,
                selectedIndex: selected,
                onSelect: onSelect,
                height: height,
                widths: widths,
                semanticLabels: options,
                itemBuilder: (context, i, {required lit}) => Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 0),
                    child: GlassLabel(
                      options[i],
                      lit: lit,
                      wrap: true,
                      style: _style(lit ? p.accent : p.muted, compact: compact),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The floating bottom bar, shared by the website and the signed-in web app.
class GlassDock extends StatelessWidget {
  const GlassDock({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelect,
    required this.iconBuilder,
    this.dockKey,
    this.position,
    this.height = 60,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final double? position;
  final Key? dockKey;

  /// Draws the outline icon, or the [filled] one that shows under the lens.
  final Widget Function(int index, {required bool filled}) iconBuilder;

  final double height;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return GlassPress(
      swell: 0.02,
      lean: 9,
      child: GlassSurface(
        depth: GlassDepth.bar,
        radius: BorderRadius.circular(height / 2),
        child: Material(
          key: dockKey,
          type: MaterialType.transparency,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: GlassTabs(
                count: labels.length,
                selectedIndex: selectedIndex,
                position: position,
                onSelect: onSelect,
                height: height - 8,
                semanticLabels: labels,
                itemBuilder: (context, i, {required lit}) {
                  final color = lit ? p.accent : p.ink;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconTheme(
                        data: IconThemeData(size: 22, color: color),
                        child: iconBuilder(i, filled: lit),
                      ),
                      const SizedBox(height: 3),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: GlassLabel(
                            labels[i],
                            lit: lit,
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 11,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
