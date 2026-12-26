import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import 'glass_drops.dart' show GlassJelly;
import 'slider_motion.dart';

/// A slider for a count from 0 to [max]. The thumb goes wherever the finger
/// does, and settles on the nearest whole number once let go. See
/// [_LiquidTrack] for how it looks.
///
/// With nothing to count it is dimmed and does not move.
class LiquidSlider extends StatelessWidget {
  const LiquidSlider({
    super.key,
    required this.value,
    required this.max,
    required this.onChanged,
    required this.semanticLabel,
    required this.semanticValue,
    this.startIcon,
    this.endIcon,
    this.give = defaultGive,
  }) : assert(value >= 0 && value <= max);

  /// What [give] is unless it is set.
  static const double defaultGive = 18;

  /// How far the lens reaches past an end of the track it rests at.
  static const double overhang = 13;

  final int value;
  final int max;

  /// Called as the count under the thumb changes, all through a drag.
  final ValueChanged<int> onChanged;
  final String semanticLabel;

  /// What a screen reader says for a count.
  final String Function(int value) semanticValue;

  /// Symbols at either end, such as a quiet and a loud speaker.
  final IconData? startIcon;
  final IconData? endIcon;

  /// The furthest an end can be pulled out. The slider draws up to this and
  /// [overhang] past its own box, so leave that much room beside it wherever
  /// something would cut it off.
  final double give;

  @override
  Widget build(BuildContext context) => _LiquidTrack(
    value: value,
    max: max,
    stepped: false,
    give: give,
    startIcon: startIcon,
    endIcon: endIcon,
    onChanged: onChanged,
    semanticLabel: semanticLabel,
    semanticValue: semanticValue,
  );
}

/// A [LiquidSlider] that only stops on its steps, with the name of each under
/// it.
///
/// The thumb never follows the finger between steps: it springs to the next one
/// as the finger gets there.
class LiquidStepSlider extends StatelessWidget {
  const LiquidStepSlider({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    required this.semanticLabel,
    this.give = LiquidSlider.defaultGive,
  }) : assert(labels.length > 1);

  /// The steps, from the empty end of the track to the full one.
  final List<String> labels;
  final int index;

  /// Called at every step the finger reaches, not only where it lets go.
  final ValueChanged<int> onChanged;
  final String semanticLabel;

  /// See [LiquidSlider.give].
  final double give;

  /// The middle of the thumb at [step], in a slider this wide.
  static double stopAt(int step, int steps, double width) =>
      _LiquidTrackPainter.inset +
      (width - 2 * _LiquidTrackPainter.inset) * step / (steps - 1);

  @override
  Widget build(BuildContext context) => _LiquidTrack(
    value: index,
    max: labels.length - 1,
    stepped: true,
    give: give,
    onChanged: onChanged,
    semanticLabel: semanticLabel,
    semanticValue: (step) => labels[step],
    below: (width) => _labels(context, width),
  );

  /// Each name centred under its stop.
  Widget _labels(BuildContext context, double width) {
    final ThemeData theme = Theme.of(context);
    final int steps = labels.length;
    final double slot = (width - 2 * _LiquidTrackPainter.inset) / (steps - 1);
    final TextStyle style = theme.textTheme.bodySmall ?? const TextStyle();
    return SizedBox(
      width: width,
      height: MediaQuery.textScalerOf(context).scale(18),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final (step, label) in labels.indexed)
            Positioned(
              left: stopAt(step, steps, width) - slot / 2,
              width: slot,
              top: 0,
              bottom: 0,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AnimatedDefaultTextStyle(
                    duration: AppMotion.duration(context, AppMotion.fast),
                    style: step == index
                        ? style.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          )
                        : style,
                    maxLines: 1,
                    child: Text(label),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A thin track and a solid white pill of a thumb.
///
/// Touched, the thumb swells into a clear lens. The track runs through it, and
/// bends up and down along the inside of its rim. Pulled past an end, the track
/// comes along: it draws out and gets thinner, the far end trails after it, and
/// the icon there is knocked aside.
///
/// The lens is jelly too: its tail trails as it moves, it squashes as it stops,
/// and it wobbles to rest. See [SliderJelly].
class _LiquidTrack extends StatefulWidget {
  const _LiquidTrack({
    required this.value,
    required this.max,
    required this.stepped,
    required this.give,
    required this.onChanged,
    required this.semanticLabel,
    required this.semanticValue,
    this.startIcon,
    this.endIcon,
    this.below,
  });

  final int value;
  final int max;

  /// Whether the thumb keeps to whole values while it is dragged.
  final bool stepped;
  final double give;
  final ValueChanged<int> onChanged;
  final String semanticLabel;
  final String Function(int value) semanticValue;
  final IconData? startIcon;
  final IconData? endIcon;

  /// Goes under the track, and can be tapped as part of it.
  final Widget Function(double width)? below;

  @override
  State<_LiquidTrack> createState() => _LiquidTrackState();
}

class _LiquidTrackState extends State<_LiquidTrack>
    with TickerProviderStateMixin {
  // The springs were fitted to a recording of the slider this one is made after.

  /// Between steps, and to a tap. Across in about a tenth of a second.
  static const SpringDescription _slide = SpringDescription(
    mass: 1,
    stiffness: 520,
    damping: 29,
  );

  /// Up into a lens, a touch too large at first.
  static const SpringDescription _lift = SpringDescription(
    mass: 1,
    stiffness: 551,
    damping: 29.3,
  );

  /// Back down into a pill.
  static const SpringDescription _settle = SpringDescription(
    mass: 1,
    stiffness: 157.5,
    damping: 18.2,
  );

  /// A pulled end let go.
  static const SpringDescription _snapBack = SpringDescription(
    mass: 1,
    stiffness: 110.5,
    damping: 12.6,
  );

  /// An icon that the lens has run into, and how fast it sets off.
  static const SpringDescription _bounce = SpringDescription(
    mass: 1,
    stiffness: 121,
    damping: 5.9,
  );
  static const double _knock = 4;

  /// The bounce of being touched or let go, in lengths a second.
  static const double _touchKick = 2;

  /// How far off its step the finger must be before the thumb leaves, in steps.
  /// Over half, so a finger resting between two does not rattle them.
  static const double _hold = 0.6;

  /// How far a slide of its own can carry the thumb past an end.
  static const double _overrun = 6.5;

  static const double _iconSize = 20;
  static const double _iconGap = 11;

  static ui.FragmentProgram? _program;

  /// Without it, and until it is there, the lens is painted flat.
  ui.FragmentShader? _shader;

  /// Where the thumb is, as a value.
  late final SliderSpring _at = SliderSpring(
    this,
    _slide,
    widget.value.toDouble(),
  );

  /// How far the lens is up. A little over 1 on the way.
  late final SliderSpring _up = SliderSpring(this, _lift, 0);

  /// How far an end is pulled out, in points. Under 0, to the left.
  late final SliderSpring _pull = SliderSpring(
    this,
    _snapBack,
    0,
    tolerance: 0.05,
  );

  /// How much larger than at rest the icons are.
  late final SliderSpring _startIcon = SliderSpring(this, _bounce, 0);
  late final SliderSpring _endIcon = SliderSpring(this, _bounce, 0);

  late final SliderJelly _jelly = SliderJelly(
    this,
    () =>
        (widget.max == 0 ? 0 : _at.value / widget.max * _travel) + _pull.value,
  );

  late final Listenable _motion = Listenable.merge([_at, _up, _pull, _jelly]);

  /// The value the thumb is on, or on its way to.
  late int _value;
  bool _held = false;
  bool _dragging = false;
  Offset _landed = Offset.zero;

  /// Let go before the lens was up. It gets there first.
  bool _dropWhenUp = false;
  double _width = 0;

  /// From the finger to the middle of the thumb it took hold of, in values.
  double _grip = 0;

  /// Whether the thumb is under the finger, rather than on its way there.
  bool _caught = false;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  /// How far the middle of the thumb can go.
  double get _travel => math.max(1, _width - 2 * _LiquidTrackPainter.inset);

  /// How far along the track the thumb is, from 0 to 1.
  double get _along =>
      widget.max == 0 ? 0 : (_at.value / widget.max).clamp(0, 1).toDouble();

  /// How far an end is out, whether pulled or run past.
  double get _shift {
    if (widget.max == 0) return 0;
    final double past = (_at.value / widget.max - _along) * _travel;
    return _pull.value + (past == 0 ? 0 : GlassJelly.resist(past, _overrun));
  }

  @override
  void initState() {
    super.initState();
    // Not where it is declared: first read there after a change, it would take
    // the new value for the old one, and the thumb would stay put.
    _value = widget.value;
    _at.addListener(_wobble);
    _pull.addListener(_wobble);
    _up.addListener(() {
      if (_dropWhenUp && _up.value >= 1) _drop();
    });
    unawaited(_loadShader());
  }

  void _wobble() {
    if (!_still) _jelly.wake();
  }

  Future<void> _loadShader() async {
    try {
      final ui.FragmentProgram program = _program ??=
          await ui.FragmentProgram.fromAsset('shaders/liquid_slider.frag');
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (error) {
      debugPrint('Slider shader unavailable: $error');
    }
  }

  @override
  void didUpdateWidget(_LiquidTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.max != oldWidget.max) {
      _value = widget.value;
      _at.jumpTo(_value.toDouble());
      _pull.jumpTo(0);
      _jelly.rest();
    } else if (!_held && widget.value != _value) {
      _value = widget.value;
      _moveTo(_value.toDouble());
    }
  }

  @override
  void dispose() {
    _jelly.dispose();
    for (final spring in [_at, _up, _pull, _startIcon, _endIcon]) {
      spring.dispose();
    }
    _shader?.dispose();
    super.dispose();
  }

  void _moveTo(double target) =>
      _still ? _at.jumpTo(target) : _at.springTo(target);

  void _land(PointerDownEvent event) {
    _landed = event.position;
    _dragging = false;
    _press();
  }

  /// Off up or down: the finger is scrolling the page.
  void _stray(PointerMoveEvent event) {
    if (!_dragging && (event.position - _landed).dy.abs() > kTouchSlop) {
      _release(finish: false);
    }
  }

  void _press() {
    if (_held) return;
    _held = true;
    _dropWhenUp = false;
    if (_still) return;
    _jelly.kick(_touchKick);
    _up.springTo(1, spring: _lift);
  }

  /// Lets the lens down. A quick tap lets go before it is up, so it [finish]es
  /// lifting first.
  void _release({bool finish = true}) {
    if (!_held) return;
    _held = false;
    if (finish && _up.value < 1 && _up.target == 1) {
      _dropWhenUp = true;
    } else {
      _drop();
    }
  }

  void _drop() {
    _dropWhenUp = false;
    if (_up.target == 0) return;
    _jelly.kick(-_touchKick);
    _up.springTo(0, spring: _settle);
  }

  /// Where the finger is, as a value. Past either end too.
  double _under(double x) =>
      (x - _LiquidTrackPainter.inset) / _travel * widget.max;

  double _points(double values) => values / widget.max * _travel;

  int _nearest(double value) => value.round().clamp(0, widget.max);

  void _report(int value) {
    if (value == _value) return;
    _value = value;
    widget.onChanged(value);
  }

  /// Springs to [value] in one go.
  void _goTo(int value) {
    if (value == _value) return;
    _moveTo(value.toDouble());
    _report(value);
  }

  void _tap(TapUpDetails details) {
    final double finger = _under(details.localPosition.dx);
    // A tap on the thumb of a long count is not a request for the next number.
    final bool onThumb =
        !widget.stepped &&
        _points(finger - _at.value).abs() < _LiquidTrackPainter.inset;
    if (!onThumb) _goTo(_nearest(finger));
  }

  void _dragStart(DragStartDetails details) {
    _dragging = true;
    _press();
    _grip = _at.value - _under(details.localPosition.dx);
    _caught = _points(_grip).abs() < _LiquidTrackPainter.lensReach;
    if (!_caught) _grip = 0;
    _follow(details.localPosition.dx);
  }

  void _drag(DragUpdateDetails details) {
    // The thumb has got to where the finger last was: from here it is held.
    _caught |= _points(_at.value - _at.target).abs() < 2;
    _follow(details.localPosition.dx);
  }

  void _follow(double x) {
    final double finger = _under(x) + _grip;
    final double on = finger.clamp(0, widget.max).toDouble();
    _pullTo(_points(finger - on));
    if (widget.stepped) {
      if ((finger - _value).abs() > _hold) _goTo(_nearest(finger));
      return;
    }
    if (_caught) {
      _at.jumpTo(on);
    } else {
      _moveTo(on);
    }
    _report(_nearest(on));
  }

  /// The finger is this far past an end, or 0. Under 0, the left one.
  void _pullTo(double past) {
    if (_still) return;
    if (past != 0 && _pull.target == 0) {
      final SliderSpring icon = past < 0 ? _startIcon : _endIcon;
      if (icon.value.abs() < 0.05) icon.kick(_knock);
    }
    // Half as far as the finger to begin with, and less and less.
    final double out =
        past.sign *
        widget.give *
        (1 - 1 / (past.abs() * 0.5 / math.max(1, widget.give) + 1));
    if (_caught) {
      _pull.jumpTo(out);
    } else {
      _pull.springTo(out, spring: _slide);
    }
  }

  void _dragEnd() {
    _moveTo(_value.toDouble());
    _pull.springTo(0, spring: _snapBack);
  }

  @override
  Widget build(BuildContext context) {
    final int value = widget.value;
    final int max = widget.max;
    final bool enabled = max > 0;
    return Semantics(
      slider: true,
      enabled: enabled,
      label: widget.semanticLabel,
      value: widget.semanticValue(value),
      increasedValue: value < max ? widget.semanticValue(value + 1) : null,
      decreasedValue: value > 0 ? widget.semanticValue(value - 1) : null,
      onIncrease: value < max ? () => _goTo(value + 1) : null,
      onDecrease: value > 0 ? () => _goTo(value - 1) : null,
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.startIcon case final IconData icon) ...[
              _icon(icon, _startIcon, atStart: true),
              const SizedBox(width: _iconGap),
            ],
            Expanded(child: _track(context, enabled: enabled)),
            if (widget.endIcon case final IconData icon) ...[
              const SizedBox(width: _iconGap),
              _icon(icon, _endIcon, atStart: false),
            ],
          ],
        ),
      ),
    );
  }

  Widget _icon(IconData icon, SliderSpring bounce, {required bool atStart}) =>
      SizedBox(
        width: _iconSize,
        height: kMinInteractiveDimension,
        child: AnimatedBuilder(
          animation: Listenable.merge([_at, _pull, bounce]),
          builder: (context, child) {
            final (double left, double right) = _LiquidTrackPainter.ends(
              _shift,
            );
            return Transform.translate(
              offset: Offset(atStart ? left : right, 0),
              child: Transform.scale(scale: 1 + bounce.value, child: child),
            );
          },
          child: Icon(
            icon,
            size: _iconSize,
            color: Theme.of(context).textTheme.bodyMedium?.color,
          ),
        ),
      );

  Widget _track(BuildContext context, {required bool enabled}) {
    final ThemeData theme = Theme.of(context);
    final double pixel = 1 / MediaQuery.devicePixelRatioOf(context);
    return MediaQuery(
      // Taken up sooner than the page's own sideways swipe.
      data: MediaQuery.of(
        context,
      ).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 8)),
      // The lens answers the finger as it lands. A gesture would first wait to
      // see whether the page is being scrolled.
      child: Listener(
        onPointerDown: enabled ? _land : null,
        onPointerMove: enabled ? _stray : null,
        onPointerUp: enabled ? (_) => _release() : null,
        onPointerCancel: enabled ? (_) => _release(finish: false) : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: enabled ? _tap : null,
          onHorizontalDragStart: enabled ? _dragStart : null,
          onHorizontalDragUpdate: enabled ? _drag : null,
          onHorizontalDragEnd: enabled ? (_) => _dragEnd() : null,
          child: LayoutBuilder(
            builder: (context, box) {
              _width = box.maxWidth;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Opacity(
                    opacity: enabled ? 1 : 0.5,
                    child: SizedBox(
                      width: _width,
                      height: kMinInteractiveDimension,
                      child: RepaintBoundary(
                        child: AnimatedBuilder(
                          animation: _motion,
                          builder: (context, _) => CustomPaint(
                            painter: _LiquidTrackPainter(
                              shader: _shader,
                              at: _along,
                              shift: _shift,
                              stops: widget.stepped ? widget.max + 1 : 0,
                              up: _up.value,
                              stretch: _jelly.stretch,
                              lean: _jelly.lean,
                              pixel: pixel,
                              dark: theme.brightness == Brightness.dark,
                              accent: theme.colorScheme.primary,
                              page:
                                  theme.cardTheme.color ??
                                  theme.colorScheme.surface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  ?widget.below?.call(_width),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _LiquidTrackPainter extends CustomPainter {
  const _LiquidTrackPainter({
    required this.shader,
    required this.at,
    required this.shift,
    required this.stops,
    required this.up,
    required this.stretch,
    required this.lean,
    required this.pixel,
    required this.dark,
    required this.accent,
    required this.page,
  });

  static const double _thick = 6;
  static const double _stopRadius = 1.25;
  static const Size _thumb = Size(37, 24);
  static const Size _lens = Size(57.2, 37);

  /// From an end of the track to the middle of the thumb stopped there, and to
  /// the middle of the lens.
  static const double inset = 18.5;
  static const double _lensInset = 16.2;

  /// From the middle of the lens to either end of it.
  static const double lensReach = 28.6;

  /// How much of a pull at one end the other end answers to.
  static const double _trail = 0.36;

  /// Room round the lens for its shadow.
  static const double _shadow = 28;

  /// Null where it cannot run.
  final ui.FragmentShader? shader;

  /// Where the thumb is, from 0 at the empty end to 1.
  final double at;

  /// How far an end is pulled out, in points. Under 0, to the left.
  final double shift;

  /// How many stops to mark on the track, if any.
  final int stops;

  /// How far the lens is up, from 0 to 1 and a little past.
  final double up;

  /// How much longer the thumb is than at rest, as a share. Thinner to match.
  final double stretch;

  /// Which way that length lies. Under 0, trailing to the left.
  final double lean;

  /// How large a pixel of the screen is.
  final double pixel;
  final bool dark;
  final Color accent;
  final Color page;

  /// How far the left and the right end of the track have moved.
  static (double, double) ends(double shift) =>
      shift < 0 ? (shift, shift * _trail) : (shift * _trail, shift);

  /// Gives less and less, so it is never pulled thin or squashed flat.
  static double _ease(double give) {
    const double limit = 0.28;
    return give / (1 + give.abs() / limit * 0.45);
  }

  static RRect _pill(Rect rect) =>
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2));

  Color get _empty => Color(dark ? 0x5C787880 : 0x33787880);

  @override
  void paint(Canvas canvas, Size size) {
    final double middle = size.height / 2;
    final (double pulledLeft, double pulledRight) = ends(shift);
    final double left = pulledLeft;
    final double right = size.width + pulledRight;
    // Drawn out, it gets thinner.
    final double thick = _thick / (1 + shift.abs() * 0.0147);

    final double end = ui.lerpDouble(inset, _lensInset, up.clamp(0, 1))!;
    final double travel = size.width - 2 * end;
    final double x = end + at * travel + shift;
    // It ends under the middle of the thumb, save near the ends of the track,
    // which the thumb stops short of and the fill does not.
    final double fill =
        x -
        end * (1 - (at * travel / end).clamp(0, 1)) +
        end * (1 - ((1 - at) * travel / end).clamp(0, 1));

    // Flattened a little against an end it is pulled past.
    final double give = _ease(stretch - math.min(0.08, shift.abs() * 0.004));
    final Size thumb = Size.lerp(_thumb, _lens, up)!;
    final Rect lens = Rect.fromCenter(
      // Its front keeps to its place, and only the tail trails.
      center: Offset(x + _ease(lean) * thumb.width / 2, middle),
      width: thumb.width * (1 + give),
      height: thumb.height * (1 - give * 0.7),
    );
    final double gap = stops > 1 ? (size.width - 2 * inset) / (stops - 1) : 0;

    final ui.FragmentShader? shader = this.shader;
    if (shader == null) {
      _paintFlat(canvas, lens, left, right, thick, fill, middle, gap);
      return;
    }
    int next = 0;
    void set(double a, double b, double c, double d) {
      shader
        ..setFloat(next++, a)
        ..setFloat(next++, b)
        ..setFloat(next++, c)
        ..setFloat(next++, d);
    }

    void setColor(Color color) => set(color.r, color.g, color.b, color.a);

    set(left, right, middle, thick / 2);
    set(lens.center.dx, lens.center.dy, lens.width / 2, lens.height / 2);
    set(fill, up, pixel, dark ? 1 : 0);
    set(inset + pulledLeft, gap, stops.toDouble(), _stopRadius);
    setColor(_empty);
    setColor(accent);
    setColor(page);
    canvas.drawRect(
      Rect.fromLTRB(
        math.min(left, lens.left - _shadow),
        lens.top - _shadow,
        math.max(right, lens.right + _shadow),
        lens.bottom + _shadow,
      ),
      Paint()..shader = shader,
    );
  }

  /// The same shapes without the bending.
  void _paintFlat(
    Canvas canvas,
    Rect lens,
    double left,
    double right,
    double thick,
    double fill,
    double middle,
    double gap,
  ) {
    final double clear = up.clamp(0, 1).toDouble();
    final RRect glass = _pill(lens);
    final RRect track = _pill(
      Rect.fromLTRB(left, middle - thick / 2, right, middle + thick / 2),
    );
    canvas
      ..save()
      ..clipRRect(track)
      ..drawRRect(track, Paint()..color = _empty)
      ..drawRRect(
        _pill(
          Rect.fromLTRB(left, track.top, math.max(left, fill), track.bottom),
        ),
        Paint()..color = accent,
      )
      ..restore();
    for (int index = 0; index < stops; index++) {
      final double stop = inset + left + gap * index;
      canvas.drawCircle(
        Offset(stop, middle),
        _stopRadius,
        Paint()
          ..color = stop < fill
              ? Colors.white.withValues(alpha: 0.7)
              : (dark ? Colors.white : Colors.black).withValues(alpha: 0.32),
      );
    }
    canvas
      ..save()
      // Clear glass: the shadow falls around it, and does not show through.
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(lens.inflate(24))
          ..addRRect(glass),
      )
      ..drawRRect(
        glass.shift(const Offset(0, 2)),
        Paint()
          ..color = Color.fromRGBO(0, 0, 0, dark ? 0.4 : 0.2)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      )
      ..restore()
      ..drawRRect(
        glass,
        Paint()
          ..color = Colors.white.withValues(
            alpha: 1 - clear * (dark ? 0.88 : 0.6),
          ),
      )
      ..drawRRect(
        glass.deflate(0.4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = (dark ? Colors.white : const Color(0xFF3C3C46)).withValues(
            alpha: 0.24 * clear,
          ),
      );
  }

  @override
  bool shouldRepaint(_LiquidTrackPainter old) =>
      shader != old.shader ||
      at != old.at ||
      shift != old.shift ||
      stops != old.stops ||
      up != old.up ||
      stretch != old.stretch ||
      lean != old.lean ||
      pixel != old.pixel ||
      dark != old.dark ||
      accent != old.accent ||
      page != old.page;
}
