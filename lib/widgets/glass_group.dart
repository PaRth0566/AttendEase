import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_motion.dart';

/// What a [GlassPane] is made of.
@immutable
class GlassLook {
  const GlassLook({
    required this.fill,
    required this.edge,
    this.edgeWidth = 1,
    this.shadow = const Color(0x00000000),
  });

  final Color fill;
  final Color edge;
  final double edgeWidth;

  /// Clear for glass that lies in the page in place of standing on it.
  final Color shadow;

  static GlassLook lerp(GlassLook a, GlassLook b, double t) => GlassLook(
    fill: _mix(a.fill, b.fill, t),
    edge: _mix(a.edge, b.edge, t),
    edgeWidth: ui.lerpDouble(a.edgeWidth, b.edgeWidth, t)!,
    shadow: Color.lerp(a.shadow, b.shadow, t)!,
  );

  /// Each counts for as much as it covers. Mixed plainly, a faint white and a
  /// strong grey pass through a pane brighter than either.
  static Color _mix(Color a, Color b, double t) {
    final double alpha = ui.lerpDouble(a.a, b.a, t)!;
    if (alpha <= 0) return b.withValues(alpha: 0);
    double part(double x, double y) =>
        (ui.lerpDouble(x * a.a, y * b.a, t)! / alpha).clamp(0, 1);
    return Color.from(
      alpha: alpha.clamp(0, 1),
      red: part(a.r, b.r),
      green: part(a.g, b.g),
      blue: part(a.b, b.b),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GlassLook &&
      fill == other.fill &&
      edge == other.edge &&
      edgeWidth == other.edgeWidth &&
      shadow == other.shadow;

  @override
  int get hashCode => Object.hash(fill, edge, edgeWidth, shadow);
}

class _LookTween extends Tween<GlassLook> {
  _LookTween({super.end});

  @override
  GlassLook lerp(double t) => GlassLook.lerp(begin!, end!, t);
}

/// Buttons side by side. The glass of icon buttons runs together like drops of
/// water: press one and a neck of glass reaches for the next, pull it and the
/// neck thickens on that side and breaks on the other.
///
/// A button with words never joins, not even an icon button beside it. It gives
/// under the finger on its own, and stops short of touching its neighbours.
///
/// At rest they are all separate. Every [GlassPane] inside takes part, so the
/// app's own buttons need nothing but this around them. A row joins sideways,
/// and buttons one above the other join up and down.
///
/// It paints one outline and bends nothing behind it, so a list can have one on
/// every row.
class GlassGroup extends StatefulWidget {
  const GlassGroup({super.key, required this.child});

  final Widget child;

  static GlassGroupBox? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GroupScope>()?.box;

  @override
  State<GlassGroup> createState() => _GlassGroupState();
}

class _GlassGroupState extends State<GlassGroup> {
  final GlassGroupBox _box = GlassGroupBox();

  @override
  Widget build(BuildContext context) => kIsWeb
      ? widget.child
      : _GroupScope(
          box: _box,
          child: _GroupPaint(box: _box, child: widget.child),
        );
}

class _GroupScope extends InheritedWidget {
  const _GroupScope({required this.box, required super.child});

  final GlassGroupBox box;

  @override
  bool updateShouldNotify(_GroupScope oldWidget) => box != oldWidget.box;
}

/// One button of a [GlassGroup], as the finger has it. Kept by its `Jelly`.
class GlassBody {
  GlassBody({required this.joins});

  /// Whether it runs together with others that do. Only icon buttons.
  final bool joins;

  /// 0 at rest, 1 held.
  double held = 0;

  /// Where it is pulled, -1 to 1 each way.
  Offset pull = Offset.zero;

  /// The finger, on the screen.
  Offset touch = Offset.zero;

  /// How far a neighbour being pulled has drawn it along.
  ValueListenable<Offset> get tug => _tug;
  final ValueNotifier<Offset> _tug = ValueNotifier(Offset.zero);

  _RenderPane? _pane;
  Map<_Side, GlassBody> _next = const {};

  /// How near the next button is on a side where the two do not join, or are
  /// straight. Those must not touch: there is no way to tell one from the other
  /// once they do.
  final Map<_Side, double> _apart = {};

  /// The most it may be pulled [toward] somewhere, up to [most] each way, when
  /// being held already makes it larger by [swell] on every side.
  Offset reach(Offset toward, double most, Offset swell) {
    double along(_Side side) => math.min(
      most,
      math.max(
        0,
        ((_apart[side] ?? double.infinity) -
                (side.sideways ? swell.dx : swell.dy)) *
            0.5,
      ),
    );
    return Offset(
      along(toward.dx < 0 ? _Side.left : _Side.right),
      along(toward.dy < 0 ? _Side.top : _Side.bottom),
    );
  }

  bool get _drawn => _pane != null && _pane!.attached && _pane!.hasSize;
}

/// In the order an outline is walked, so that each is a quarter turn on.
enum _Side {
  top(Offset(0, -1)),
  right(Offset(1, 0)),
  bottom(Offset(0, 1)),
  left(Offset(-1, 0));

  const _Side(this.way);

  final Offset way;
  bool get sideways => this == left || this == right;
}

/// The buttons of one [GlassGroup].
class GlassGroupBox {
  final Set<GlassBody> _bodies = {};
  _RenderGroup? _render;

  /// Buttons further apart than this are not neighbours.
  static const double _farthest = 20;

  /// How far the next button comes to meet one at full stretch.
  static const double _tug = 3;

  /// Call as a finger lands on [body].
  void hold(GlassBody body) {
    _release(body);
    body._apart.clear();
    final Rect? me = _render?._rectOf(body);
    if (me == null) return;
    final next = <_Side, GlassBody>{};
    final gaps = <_Side, double>{};
    for (final other in _bodies) {
      if (other == body) continue;
      final Rect? it = _render!._rectOf(other);
      if (it == null) continue;
      final double across = math.min(me.right, it.right) -
          math.max(me.left, it.left);
      final double down = math.min(me.bottom, it.bottom) -
          math.max(me.top, it.top);
      final (_Side side, double gap) = down > 0 && across <= down
          ? it.center.dx < me.center.dx
                ? (_Side.left, me.left - it.right)
                : (_Side.right, it.left - me.right)
          : it.center.dy < me.center.dy
          ? (_Side.top, me.top - it.bottom)
          : (_Side.bottom, it.top - me.bottom);
      if ((side.sideways ? down : across) <= 0) continue;
      if (gap > _farthest || gap > (gaps[side] ?? double.infinity)) continue;
      next[side] = other;
      gaps[side] = gap;
    }
    next.removeWhere((side, other) {
      if (body.joins && other.joins) return false;
      body._apart[side] = math.max(0, gaps[side]!);
      return true;
    });
    // One way at a time. In a grid that is along the row.
    if (next.keys.any((side) => side.sideways)) {
      next.removeWhere((side, _) => !side.sideways);
    }
    body._next = next;
    for (final MapEntry(key: side, value: other) in next.entries) {
      if (!_Shape(me, body._pane!.radius).isRound(side) ||
          !_Shape(_render!._rectOf(other)!, other._pane!.radius).isRound(side)) {
        body._apart[side] = math.max(0, gaps[side]!);
      }
    }
  }

  /// Call as [body] moves.
  void moved(GlassBody body) {
    final double held = body.held.clamp(0, 1);
    for (final MapEntry(key: side, value: other) in body._next.entries) {
      if (body._apart.containsKey(side)) continue;
      final double toward = _along(body.pull, side.way);
      other._tug.value = side.way * -(math.max(0, toward) * held * _tug);
    }
    _render?.markNeedsPaint();
  }

  /// Call when [body] goes away.
  void leave(GlassBody body) {
    final next = body._next;
    body._next = const {};
    if (next.isEmpty) return;
    // Not now: the neighbours cannot rebuild while the tree is being taken down.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final other in next.values) {
        other._tug.value = Offset.zero;
      }
    });
  }

  void _release(GlassBody body) {
    for (final other in body._next.values) {
      other._tug.value = Offset.zero;
    }
    body._next = const {};
  }

  static double _along(Offset pull, Offset way) =>
      (pull.dx * way.dx + pull.dy * way.dy).clamp(-1.0, 1.0);

  /// How far [body] has joined the button on its [side], 0 to 1. A press alone
  /// starts a neck, a pull that way fills it out, and a pull the other way soon
  /// breaks it.
  static double _joined(GlassBody body, _Side side) {
    final double held = body.held.clamp(0, 1);
    final double toward = _along(body.pull, side.way);
    return held *
        (toward >= 0
            ? 0.5 + 0.5 * toward
            : 0.5 * math.max(0, 1 + 2.5 * toward));
  }
}

/// Ties a [GlassPane] to the `Jelly` that moves it.
class GlassBodyScope extends InheritedWidget {
  const GlassBodyScope({super.key, required this.body, required super.child});

  final GlassBody body;

  @override
  bool updateShouldNotify(GlassBodyScope oldWidget) => body != oldWidget.body;
}

/// A piece of painted glass, a capsule unless it has a [radius].
///
/// Inside a [GlassGroup] the group paints it, along with its neighbours.
class GlassPane extends StatelessWidget {
  const GlassPane({super.key, required this.look, this.radius});

  final GlassLook look;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final GlassBody? body = context
        .dependOnInheritedWidgetOfExactType<GlassBodyScope>()
        ?.body;
    final GlassGroupBox? group = body == null ? null : GlassGroup.maybeOf(context);
    return TweenAnimationBuilder<GlassLook>(
      tween: _LookTween(end: look),
      duration: AppMotion.duration(context, AppMotion.fast),
      builder: (context, look, _) =>
          _PaneBox(look: look, radius: radius, group: group, body: body),
    );
  }
}

class _PaneBox extends LeafRenderObjectWidget {
  const _PaneBox({
    required this.look,
    required this.radius,
    required this.group,
    required this.body,
  });

  final GlassLook look;
  final double? radius;
  final GlassGroupBox? group;
  final GlassBody? body;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPane(look, radius, group, body);

  @override
  void updateRenderObject(BuildContext context, _RenderPane renderObject) =>
      renderObject.update(look, radius, group, body);
}

class _RenderPane extends RenderBox {
  _RenderPane(this.look, this.radius, this.group, this.body);

  GlassLook look;
  double? radius;
  GlassGroupBox? group;
  GlassBody? body;

  void update(
    GlassLook look,
    double? radius,
    GlassGroupBox? group,
    GlassBody? body,
  ) {
    if (group != this.group || body != this.body) {
      if (attached) _leave();
      this.group = group;
      this.body = body;
      if (attached) _enter();
    } else if (look == this.look && radius == this.radius) {
      return;
    }
    this.look = look;
    this.radius = radius;
    markNeedsPaint();
    group?._render?.markNeedsPaint();
  }

  void _enter() {
    final GlassBody? body = this.body;
    if (group == null || body == null) return;
    body._pane = this;
    group!._bodies.add(body);
  }

  void _leave() {
    if (body?._pane != this) return;
    body!._pane = null;
    group?._bodies.remove(body);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _enter();
  }

  @override
  void detach() {
    _leave();
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (group != null) return;
    final shape = _Shape(offset & size, radius);
    _paintShadow(context.canvas, shape, Path()..addRRect(shape.rrect), look);
    _paintAlone(context.canvas, shape, look);
  }
}

class _GroupPaint extends SingleChildRenderObjectWidget {
  const _GroupPaint({required this.box, required super.child});

  final GlassGroupBox box;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGroup(box);
}

class _RenderGroup extends RenderProxyBox {
  _RenderGroup(this.box);

  final GlassGroupBox box;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    box._render = this;
  }

  @override
  void detach() {
    if (box._render == this) box._render = null;
    super.detach();
  }

  /// Where [body]'s glass is, with whatever is stretching it.
  Rect? _rectOf(GlassBody body) => !body._drawn
      ? null
      : MatrixUtils.transformRect(
          body._pane!.getTransformTo(this),
          Offset.zero & body._pane!.size,
        );

  @override
  void paint(PaintingContext context, Offset offset) {
    final Canvas canvas = context.canvas;
    final shapes = <GlassBody, _Shape>{
      for (final body in box._bodies)
        if (_rectOf(body) case final rect?)
          body: _Shape(rect.shift(offset), body._pane!.radius),
    };
    // Only one can have a finger on it. Another may still be letting go.
    GlassBody? held;
    for (final body in shapes.keys) {
      if (body._next.isEmpty || body.held < 0.02) continue;
      if (held == null || body.held > held.held) held = body;
    }
    final necks = <_Neck>[
      if (held != null)
        for (final MapEntry(key: side, value: other) in held._next.entries)
          if (shapes[other] case final shape?)
            ?_Neck.between(
              shapes[held]!,
              shape,
              side,
              GlassGroupBox._joined(held, side),
              globalToLocal(held.touch) + offset,
              other._pane!.look,
            ),
    ];
    final Path? joined = necks.isEmpty ? null : _outline(shapes[held]!, necks);
    final inOne = <_Shape>{
      if (joined != null) ...[
        shapes[held]!,
        for (final neck in necks) neck.other,
      ],
    };

    for (final MapEntry(key: body, value: shape) in shapes.entries) {
      _paintShadow(
        canvas,
        shape,
        inOne.contains(shape) ? joined! : (Path()..addRRect(shape.rrect)),
        body._pane!.look,
      );
    }
    for (final MapEntry(key: body, value: shape) in shapes.entries) {
      if (!inOne.contains(shape)) _paintAlone(canvas, shape, body._pane!.look);
    }
    if (joined != null) {
      _paintJoined(canvas, joined, shapes[held]!, held!._pane!.look, necks);
    }
    super.paint(context, offset);
  }
}

/// A capsule, or a rectangle with round corners.
class _Shape {
  _Shape(this.rect, double? radius)
    : radius = math.min(radius ?? double.infinity, rect.shortestSide / 2);

  final Rect rect;
  final double radius;

  late final RRect rrect = RRect.fromRectAndRadius(
    rect,
    Radius.circular(radius),
  );

  /// Whether the end facing [side] is a half circle.
  bool isRound(_Side side) =>
      (side.sideways ? rect.height : rect.width) - radius * 2 < 0.5;
}

/// What is between the button held and the [other] on its [side].
class _Neck {
  _Neck._(this.other, this.side, this.look, {this.round, this.flat});

  final _Shape other;
  final _Side side;
  final GlassLook look;

  /// Between two half circles: the radius of its hollow sides.
  final double? round;

  /// Between two straight edges: where it is along them, and half its width.
  final (double at, double half)? flat;

  /// Null where the two do not reach each other.
  static _Neck? between(
    _Shape a,
    _Shape b,
    _Side side,
    double joined,
    Offset touch,
    GlassLook look,
  ) {
    if (joined <= 0) return null;
    if (a.isRound(side) && b.isRound(side)) {
      final (_, c1) = _end(a, side);
      final (_, c2) = _end(b, side, facing: true);
      final double d = (c2 - c1).distance / 2;
      final double r = (a.radius + b.radius) / 2;
      // Where they overlap, the neck cannot be thinner than that.
      final double overlap = math.sqrt(math.max(0, r * r - d * d));
      final double half = math.max(r * 0.85 * joined, overlap + 0.5);
      if (half >= r - 0.5 || d < 1) return null;
      final double hollow =
          (d * d + half * half - r * r) / (2 * (r - half));
      final sides = _hollows(c1, a.radius, c2, b.radius, hollow);
      return sides == null ? null : _Neck._(b, side, look, round: hollow);
    }
    if (a.isRound(side) || b.isRound(side)) return null;
    // Along the edge, whichever way it runs.
    double from(_Shape s) =>
        (side.sideways ? s.rect.top : s.rect.left) + s.radius;
    double to(_Shape s) =>
        (side.sideways ? s.rect.bottom : s.rect.right) - s.radius;
    final double gap = switch (side) {
      _Side.top => a.rect.top - b.rect.bottom,
      _Side.right => b.rect.left - a.rect.right,
      _Side.bottom => b.rect.top - a.rect.bottom,
      _Side.left => a.rect.left - b.rect.right,
    };
    if (gap < 0.5) return null;
    final double first = math.max(from(a), from(b));
    final double last = math.min(to(a), to(b));
    final double half = math.min(26 * joined, (last - first - gap) / 2);
    if (half <= 0.2) return null;
    final double room = half + gap / 2;
    return _Neck._(
      b,
      side,
      look,
      flat: (
        (side.sideways ? touch.dy : touch.dx).clamp(first + room, last - room),
        half,
      ),
    );
  }

  /// The radius and centre of the half circle at one end of [s].
  static (double, Offset) _end(_Shape s, _Side side, {bool facing = false}) {
    final Offset way = facing ? -side.way : side.way;
    final Offset c = s.rect.center;
    return (
      s.radius,
      Offset(
        c.dx + way.dx * (s.rect.width / 2 - s.radius),
        c.dy + way.dy * (s.rect.height / 2 - s.radius),
      ),
    );
  }

  /// The centres of the two circles of radius [f] that touch both others, to
  /// the left and the right of the way from the first to the second.
  static (Offset, Offset)? _hollows(
    Offset c1,
    double r1,
    Offset c2,
    double r2,
    double f,
  ) {
    if (f <= 0) return null;
    final Offset way = c2 - c1;
    final double d = way.distance;
    final double x =
        (d * d + (r1 + f) * (r1 + f) - (r2 + f) * (r2 + f)) / (2 * d);
    final double h2 = (r1 + f) * (r1 + f) - x * x;
    // They would overlap: the neck has broken.
    if (h2 <= f * f) return null;
    final Offset along = way / d;
    final Offset right = Offset(-along.dy, along.dx);
    final Offset foot = c1 + along * x;
    final double h = math.sqrt(h2);
    return (foot - right * h, foot + right * h);
  }
}

/// [a] and everything its [necks] join it to, as one line walked clockwise.
///
/// Each side is walked as if it were the top one, and turned into place.
Path _outline(_Shape a, List<_Neck> necks) {
  const double quarter = math.pi / 2;
  final Path path = Path();
  final Offset c = a.rect.center;
  final double r = a.radius;
  var started = false;

  _Neck? neckOn(int side) => necks
      .where((neck) => neck.side.index == side % 4)
      .firstOrNull;
  // How much of the corner after a side is walked with it, a half circle being
  // walked in one go.
  double share(int side) => neckOn(side)?.round != null
      ? quarter
      : neckOn(side + 1)?.round != null
      ? 0
      : quarter / 2;

  for (var k = 0; k < 4; k++) {
    final double turn = k * quarter;
    Offset place(Offset p) => c + switch (k) {
      0 => p,
      1 => Offset(-p.dy, p.dx),
      2 => -p,
      _ => Offset(p.dy, -p.dx),
    };
    Offset unplace(Offset p) {
      final Offset q = p - c;
      return switch (k) {
        0 => q,
        1 => Offset(q.dy, -q.dx),
        2 => -q,
        _ => Offset(-q.dy, q.dx),
      };
    }

    void arc(Offset centre, double radius, double from, double sweep) {
      path.arcTo(
        Rect.fromCircle(center: place(centre), radius: radius),
        from + turn,
        sweep,
        !started,
      );
      started = true;
    }

    void line(double x, double y) {
      final Offset p = place(Offset(x, y));
      path.lineTo(p.dx, p.dy);
    }

    final bool flipped = k.isOdd;
    final double w = (flipped ? a.rect.height : a.rect.width) / 2;
    final double h = (flipped ? a.rect.width : a.rect.height) / 2;
    final Offset leftCorner = Offset(r - w, r - h);
    final Offset rightCorner = Offset(w - r, r - h);
    final double before = quarter - share(k + 3);
    final double after = share(k);
    final _Neck? neck = neckOn(k);
    if (neck == null) {
      arc(leftCorner, r, -quarter - before, before);
      arc(rightCorner, r, -quarter, after);
      continue;
    }

    final Rect it = Rect.fromPoints(
      unplace(neck.other.rect.topLeft),
      unplace(neck.other.rect.bottomRight),
    );
    final double ir = neck.other.radius;
    // Round the other one, from the bottom of its left side to the bottom of
    // its right side.
    void around() {
      arc(Offset(it.left + ir, it.top + ir), ir, math.pi, quarter);
      arc(Offset(it.right - ir, it.top + ir), ir, -quarter, quarter);
    }

    if (neck.round case final double hollow) {
      final Offset c1 = Offset(0, r - h);
      final Offset c2 = Offset(it.center.dx, it.bottom - ir);
      final sides = _Neck._hollows(c1, r, c2, ir, hollow)!;
      final (Offset left, Offset right) = sides;
      double sweep(double from, double to, {required bool clockwise}) {
        final double s = (to - from) % (2 * math.pi);
        return clockwise ? s : s - 2 * math.pi;
      }

      void bend(Offset centre, Offset from, Offset to) {
        final double start = (from - centre).direction;
        arc(
          centre,
          hollow,
          start,
          sweep(start, (to - centre).direction, clockwise: false),
        );
      }

      arc(c1, r, math.pi, sweep(math.pi, (left - c1).direction, clockwise: true));
      bend(left, c1, c2);
      final double enter = (left - c2).direction;
      arc(c2, ir, enter, sweep(enter, math.pi, clockwise: true));
      around();
      arc(c2, ir, 0, sweep(0, (right - c2).direction, clockwise: true));
      bend(right, c2, c1);
      final double leave = (right - c1).direction;
      arc(c1, r, leave, sweep(leave, 0, clockwise: true));
    } else {
      final (double at, double half) = neck.flat!;
      final Offset centre = neck.side.sideways
          ? Offset(a.rect.center.dx, at)
          : Offset(at, a.rect.center.dy);
      final double x = unplace(centre).dx;
      final double gap = -h - it.bottom;
      final double f = gap / 2;
      final double middle = -h - f;
      arc(leftCorner, r, -quarter - before, before);
      arc(Offset(x - half - f, middle), f, quarter, -math.pi);
      arc(Offset(it.left + ir, it.bottom - ir), ir, quarter, quarter);
      around();
      arc(Offset(it.right - ir, it.bottom - ir), ir, 0, quarter);
      line(x + half + f, it.bottom);
      arc(Offset(x + half + f, middle), f, -quarter, -math.pi);
      arc(rightCorner, r, -quarter, after);
    }
  }
  return path..close();
}

void _paintAlone(Canvas canvas, _Shape shape, GlassLook look) => canvas
  ..drawRRect(shape.rrect, Paint()..color = look.fill)
  ..drawRRect(
    shape.rrect.deflate(look.edgeWidth / 2),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = look.edgeWidth
      ..color = look.edge,
  );

/// One surface. Where a pressed-in pane meets a raised one, their colours run
/// into each other along the neck.
void _paintJoined(
  Canvas canvas,
  Path path,
  _Shape held,
  GlassLook look,
  List<_Neck> necks,
) {
  final Paint fill = Paint()..color = look.fill;
  final Paint edge = Paint()
    ..style = PaintingStyle.stroke
    // Half of it is cut off.
    ..strokeWidth = look.edgeWidth * 2
    ..color = look.edge;
  if (necks.any((neck) => neck.look != look)) {
    final bool sideways = necks.first.side.sideways;
    (double, double) span(_Shape s) => sideways
        ? (s.rect.left, s.rect.right)
        : (s.rect.top, s.rect.bottom);
    final (double heldFrom, double heldTo) = span(held);
    // A little way into each, or it would show as a line across the neck.
    double into(_Shape s) => s.radius * 0.6;
    final stops = <(double, GlassLook)>[
      (heldFrom + into(held), look),
      (heldTo - into(held), look),
    ];
    for (final neck in necks) {
      final (double from, double to) = span(neck.other);
      if (neck.side == _Side.left || neck.side == _Side.top) {
        stops.insertAll(0, [
          (from, neck.look),
          (math.min(to, heldFrom) - into(neck.other), neck.look),
        ]);
      } else {
        stops.addAll([
          (math.max(from, heldTo) + into(neck.other), neck.look),
          (to, neck.look),
        ]);
      }
    }
    for (var i = stops.length - 1; i > 0; i--) {
      final (double from, GlassLook a) = stops[i - 1];
      final (double to, GlassLook b) = stops[i];
      if (a == b) continue;
      stops.insertAll(i, [
        for (final t in const [0.25, 0.5, 0.75])
          (ui.lerpDouble(from, to, t)!, GlassLook.lerp(a, b, t)),
      ]);
    }
    final double first = stops.first.$1;
    final double length = stops.last.$1 - first;
    Shader run(Color Function(GlassLook) colour) => ui.Gradient.linear(
      sideways ? Offset(first, 0) : Offset(0, first),
      sideways ? Offset(first + length, 0) : Offset(0, first + length),
      [for (final (_, look) in stops) colour(look)],
      [for (final (at, _) in stops) ((at - first) / length).clamp(0, 1)],
    );
    fill
      ..color = const Color(0xFF000000)
      ..shader = run((look) => look.fill);
    edge
      ..color = const Color(0xFF000000)
      ..shader = run((look) => look.edge);
  }
  canvas
    ..drawPath(path, fill)
    ..save()
    ..clipPath(path)
    ..drawPath(path, edge)
    ..restore();
}

/// Falls around the glass and never under it, where the glass would show it.
/// [glass] is all of it, joined or not.
void _paintShadow(Canvas canvas, _Shape shape, Path glass, GlassLook look) {
  if (look.shadow.a == 0) return;
  const double blur = 14;
  canvas
    ..save()
    ..clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(glass.getBounds().inflate(blur * 2 + 4))
        ..addPath(glass, Offset.zero),
    )
    ..drawRRect(
      shape.rrect.shift(const Offset(0, 4)),
      Paint()
        ..color = look.shadow
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          Shadow.convertRadiusToSigma(blur),
        ),
    )
    ..restore();
}
