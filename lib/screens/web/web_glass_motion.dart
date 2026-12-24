import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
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
/// front is stiffer, so the lens stretches as it leaves and squashes as it
/// lands.
class _Flow {
  final start = _Spring(0), end = _Spring(0);
  bool _forward = true;

  double get length => end.value - start.value;
  double get rest => end.target - start.target;
  bool get settled => start.settled(0.05) && end.settled(0.05);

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
    final front = following ? 1500.0 : 560.0;
    final back = following ? 560.0 : 210.0;
    start.step(dt, _forward ? back : front, _forward ? 0.6 : 0.7);
    end.step(dt, _forward ? front : back, _forward ? 0.7 : 0.6);
  }

  void snap() {
    start.snap(start.target);
    end.snap(end.target);
  }

  /// Keeps its volume: longer this way means thinner the other, and squashed
  /// means fatter.
  double get squeeze => math
      .pow(math.max(rest, 8) / math.max(length, 8), 0.42)
      .clamp(0.72, 1.07)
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
      _press.settled(0.002) && _x.settled(0.02) && _y.settled(0.02);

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
  final _chosen = <_GlassFlowTargetState>{};
  Color _from = Colors.transparent, _to = Colors.transparent;
  bool _ready = false, _queued = false, _snapNext = false;

  @override
  void step(double dt) {
    _across.step(dt);
    _down.step(dt);
    _tint.step(dt, 220, 1);
  }

  @override
  bool get settled => _across.settled && _down.settled && _tint.settled(0.005);

  @override
  void snapAll() {
    _across.snap();
    _down.snap();
    _tint.snap(1);
  }

  void _choose(_GlassFlowTargetState target, {required bool chosen}) {
    chosen ? _chosen.add(target) : _chosen.remove(target);
    _measure();
  }

  /// Reads where the chosen button is, once this frame has laid it out.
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
    // One lens cannot sit on two buttons, so they draw their own fill.
    final target = _chosen.length == 1 ? _chosen.first : null;
    final box = target?.context.findRenderObject() as RenderBox?;
    final group = context.findRenderObject() as RenderBox?;
    if (box == null || group == null || !box.hasSize || !group.hasSize) {
      if (_ready) setState(() => _ready = false);
      return;
    }
    final at = box.localToGlobal(Offset.zero, ancestor: group);
    final movedX = _across.aim(at.dx, at.dx + box.size.width);
    final movedY = _down.aim(at.dy, at.dy + box.size.height);
    final color = target!.widget.color;
    final recolored = color != _to;
    if (recolored) {
      _from = Color.lerp(_from, _to, _tint.value.clamp(0.0, 1.0))!;
      _to = color;
      _tint
        ..value = 0
        ..velocity = 0
        ..target = 1;
    }
    if (!_ready || _snapNext) {
      _from = _to;
      snapAll();
      if (!_ready) {
        setState(() => _ready = true);
      } else {
        frame.value++;
      }
    } else if (movedX || movedY || recolored) {
      wake();
    }
    _snapNext = false;
  }

  @override
  Widget build(BuildContext context) {
    final palette = WebPalette.of(context);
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
            child: SizeChangedLayoutNotifier(child: widget.child),
          ),
          if (_ready)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: frame,
                  builder: (context, _) => CustomPaint(
                    painter: GlassLensPainter(
                      rect: Rect.fromCenter(
                        center: Offset(
                          (_across.start.value + _across.end.value) / 2,
                          (_down.start.value + _down.end.value) / 2,
                        ),
                        width: math.max(_across.length, 8) * _down.squeeze,
                        height: math.max(_down.length, 8) * _across.squeeze,
                      ),
                      radius: widget.radius,
                      color: Color.lerp(
                        _from,
                        _to,
                        _tint.value.clamp(0.0, 1.0),
                      )!,
                      palette: palette,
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
  });

  final bool selected;
  final Color color;

  /// [filled] is whether the button should draw its own selected look, which
  /// it does whenever there is no lens to do it.
  final Widget Function(BuildContext context, {required bool filled}) builder;

  @override
  State<GlassFlowTarget> createState() => _GlassFlowTargetState();
}

class _GlassFlowTargetState extends State<GlassFlowTarget> {
  _GlassFlowState? _flow;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final flow = context.dependOnInheritedWidgetOfExactType<_FlowScope>()?.flow;
    if (flow != _flow) {
      _flow?._choose(this, chosen: false);
      _flow = flow;
      if (widget.selected) flow?._choose(this, chosen: true);
    }
  }

  @override
  void didUpdateWidget(GlassFlowTarget old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected || old.color != widget.color) {
      _flow?._choose(this, chosen: widget.selected);
    }
  }

  @override
  void dispose() {
    _flow?._choose(this, chosen: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final carried =
        context.dependOnInheritedWidgetOfExactType<_FlowScope>()?.ready ??
        false;
    return widget.builder(context, filled: widget.selected && !carried);
  }
}

/// Tinted glass laid over the buttons, so their labels show through as it
/// passes.
class GlassLensPainter extends CustomPainter {
  const GlassLensPainter({
    required this.rect,
    required this.radius,
    required this.color,
    required this.palette,
  });

  final Rect rect;
  final double radius;
  final Color color;
  final WebPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(
      rect,
      Radius.circular(math.min(radius, rect.shortestSide / 2)),
    );
    Color white(double light, double dark) =>
        Colors.white.withValues(alpha: palette.mix(light, dark));
    canvas
      ..drawRRect(
        shape,
        Paint()..color = color.withValues(alpha: palette.mix(0.10, 0.18)),
      )
      ..save()
      ..clipRRect(shape)
      ..drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = white(0.8, 0.14)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      )
      ..restore()
      ..drawRRect(
        shape.deflate(0.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = color,
      )
      ..drawRRect(
        shape.deflate(1.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..shader = ui.Gradient.linear(
            rect.topLeft,
            rect.bottomRight,
            [white(0.9, 0.4), white(0.2, 0.04), white(0.7, 0.24)],
            const [0, 0.5, 1],
          ),
      );
  }

  @override
  bool shouldRepaint(GlassLensPainter old) =>
      old.rect != rect ||
      old.radius != radius ||
      old.color != color ||
      old.palette != palette;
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
    this.height,
    this.widths,
    this.position,
    this.semanticLabels,
  });

  final int count;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  /// [emphasis] is how much of the item the lens covers, 0 to 1.
  final Widget Function(BuildContext context, int index, double emphasis)
  itemBuilder;

  /// Null takes the height of the items.
  final double? height;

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
  final _lens = _Flow(), _press = _Spring(0);
  List<double> _widths = const [];
  double? _finger;

  double get _aim =>
      _finger ?? widget.position ?? widget.selectedIndex.toDouble();

  @override
  void step(double dt) {
    _lens.step(dt, following: _finger != null || widget.position != null);
    _press.step(dt, _finger == null ? 360 : 700, _finger == null ? 0.4 : 0.7);
  }

  @override
  bool get settled => _lens.settled && _press.settled(0.004);

  @override
  void snapAll() {
    _lens.snap();
    _press.snap(_press.target);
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
    final resized = !_sameWidths(widths);
    _widths = widths;
    final (start, end) = _edgesAt(_aim);
    final changed = _lens.aim(start, end);
    if (resized) {
      snapAll();
    } else if (changed) {
      if (still) {
        snapAll();
      } else {
        wake();
      }
    }
  }

  bool _sameWidths(List<double> widths) {
    if (widths.length != _widths.length) return false;
    for (var i = 0; i < widths.length; i++) {
      if (widths[i] != _widths[i]) return false;
    }
    return true;
  }

  void _drag(DragUpdateDetails details, double tabWidth) {
    final ltr = Directionality.of(context) == TextDirection.ltr;
    final by = details.delta.dx / tabWidth * (ltr ? 1 : -1);
    setState(
      () => _finger = ((_finger ?? _aim) + by).clamp(
        -1.0,
        widget.count.toDouble(),
      ),
    );
  }

  void _drop() {
    final at = _finger;
    if (at == null) return;
    setState(() => _finger = null);
    final target = at.round().clamp(0, widget.count - 1);
    if (target != widget.selectedIndex) widget.onSelect(target);
  }

  void _hold(bool held) {
    if (still) return;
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
    final total = widths.fold(0.0, (sum, width) => sum + width);
    return Listener(
      onPointerDown: (_) => _hold(true),
      onPointerUp: (_) => _hold(false),
      onPointerCancel: (_) => _hold(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onHorizontalDragUpdate: (d) => _drag(d, total / widget.count),
        onHorizontalDragEnd: (_) => _drop(),
        onHorizontalDragCancel: _drop,
        child: SizedBox(
          width: total,
          height: widget.height,
          child: AnimatedBuilder(
            animation: frame,
            builder: (context, _) => _paint(context, widths),
          ),
        ),
      ),
    );
  }

  Widget _paint(BuildContext context, List<double> widths) {
    final p = WebPalette.of(context);
    // The ends of the bar are walls: an overshoot squashes against them.
    final total = widths.fold(0.0, (sum, width) => sum + width);
    final start = math.max(_lens.start.value, -1.5);
    final width = math.max(math.min(_lens.end.value, total + 1.5) - start, 8.0);
    final tall = _lens.squeeze + 0.07 * _press.value;
    final wide = 1 + math.min(0.07, 6 / width) * _press.value;

    var left = 0.0;
    final cells = <Widget>[];
    for (var i = 0; i < widget.count; i++) {
      final covered =
          math.min(start + width, left + widths[i]) - math.max(start, left);
      final emphasis = (covered / widths[i]).clamp(0.0, 1.0);
      left += widths[i];
      cells.add(
        SizedBox(
          width: widths[i],
          height: widget.height,
          child: Semantics(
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
                // What is under the lens is magnified by it.
                child: Transform.scale(
                  scale: 1 + (0.03 + 0.05 * _press.value) * emphasis,
                  child: widget.itemBuilder(context, i, emphasis),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        PositionedDirectional(
          start: start,
          width: width,
          top: 0,
          bottom: 0,
          child: IgnorePointer(
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.diagonal3Values(wide, tall, 1),
              child: const GlassSurface(
                depth: GlassDepth.pill,
                radius: BorderRadius.all(Radius.circular(999)),
                child: SizedBox.expand(),
              ),
            ),
          ),
        ),
        Row(mainAxisSize: MainAxisSize.min, children: cells),
      ],
    );
  }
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
                itemBuilder: (context, i, emphasis) => Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 0),
                    child: Text(
                      options[i],
                      textAlign: TextAlign.center,
                      style: _style(
                        Color.lerp(p.muted, p.accent, emphasis)!,
                        compact: compact,
                      ),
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
                itemBuilder: (context, i, emphasis) {
                  final color = Color.lerp(p.ink, p.accent, emphasis)!;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconTheme(
                        data: IconThemeData(size: 22, color: color),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Opacity(
                              opacity: 1 - emphasis,
                              child: iconBuilder(i, filled: false),
                            ),
                            Opacity(
                              opacity: emphasis,
                              child: iconBuilder(i, filled: true),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            labels[i],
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
