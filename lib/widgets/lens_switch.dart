// A port of FinFlow's shared switch, which is based on HeroUI Native's Switch:
// heroui-inc/heroui-native, `src/components/switch/`. Copyright 2025 NextUI Inc.,
// Apache License 2.0 (http://www.apache.org/licenses/LICENSE-2.0). Rewritten in
// Dart, with this app's colours and a springier slide.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../services/haptics.dart';
import '../services/sounds.dart';
import 'glass_drops.dart' show GlassJelly;

/// The app's on/off switch: a slim track and a pill of a thumb.
///
/// Held, dragged or switched, the thumb lifts into a lens larger than the track,
/// with the track showing through it. It crosses like jelly: drawn out by its own
/// speed, and a touch too far.
class LensSwitch extends StatefulWidget {
  const LensSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.slideFirst = false,
  });

  final bool value;

  /// Null turns it off and dims it.
  final ValueChanged<bool>? onChanged;

  /// Calls [onChanged] once the thumb has crossed, not as it sets off. For a
  /// change that covers the switch, as fading to another theme does.
  final bool slideFirst;

  @override
  State<LensSwitch> createState() => _LensSwitchState();
}

class _LensSwitchState extends State<LensSwitch> with TickerProviderStateMixin {
  static const Duration _lift = Duration(milliseconds: 120);
  static const Duration _settle = Duration(milliseconds: 200);

  /// Across in about a tenth of a second, then barely past and back.
  static const SpringDescription _jelly = SpringDescription(
    mass: 1,
    stiffness: 520,
    damping: 33,
  );

  /// How far past an end it can be pulled, as a share of its travel.
  static const double _give = 0.12;

  /// How long the lens stays up after a slide, before it settles.
  static const Duration _linger = Duration(milliseconds: 50);

  /// 0 off, 1 on, and a little past either as it wobbles.
  late final AnimationController _on = AnimationController.unbounded(
    vsync: this,
    value: widget.value ? 1 : 0,
  )..addListener(_checkArrived);

  /// How far the lens is up, for the finger holding it and for a slide. Apart,
  /// so that a quick tap cannot drop it half way across.
  late final AnimationController _held = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  late final AnimationController _sliding = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  late final Listenable _motion = Listenable.merge([_on, _held, _sliding]);

  bool _dragging = false;

  /// Where the finger has the thumb, before the ends hold it back.
  double _dragAt = 0;

  /// Done the first time the thumb gets to where it is going.
  Completer<void>? _arrival;
  double _from = 0;

  /// The side the thumb is on, or on its way to.
  late bool _headedFor;

  /// What [LensSwitch.slideFirst] is on its way to and has yet to report.
  bool? _unreported;

  /// Counts slides, so that one that was cut short knows it.
  int _run = 0;

  double get _up => math.max(_held.value, _sliding.value);
  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    // Not where it is declared: first read there after a change, it would take
    // the new side for the old one, and the thumb would stay put.
    _headedFor = widget.value;
  }

  @override
  void didUpdateWidget(LensSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_dragging || _unreported != null) return;
    // Off while a change goes through, and back on with the value it had: the
    // change failed, and a drag may have left the thumb on the other side.
    final bool settled =
        oldWidget.onChanged == null && widget.onChanged != null;
    if ((widget.value != oldWidget.value || settled) &&
        widget.value != _headedFor) {
      unawaited(_cross(widget.value));
    }
  }

  @override
  void dispose() {
    _on.dispose();
    _held.dispose();
    _sliding.dispose();
    super.dispose();
  }

  void _hold(bool held) {
    if (_still) return;
    _held.animateTo(
      held ? 1 : 0,
      duration: held ? _lift : _settle,
      curve: Curves.easeOut,
    );
  }

  /// Springs the thumb to a side. Ends as it first gets there, and leaves it
  /// wobbling.
  Future<void> _springTo(bool on) {
    final double target = on ? 1 : 0;
    _arrival = null;
    if (_still) {
      _on.value = target;
      return Future.value();
    }
    if (_on.value == target) return Future.value();
    _from = _on.value;
    final Completer<void> arrival = _arrival = Completer<void>();
    _on.animateWith(
      SpringSimulation(
        _jelly,
        _on.value,
        target,
        _on.velocity,
        snapToEnd: true,
      ),
    );
    return arrival.future;
  }

  void _checkArrived() {
    final double target = _headedFor ? 1 : 0;
    if (_arrival == null || (_on.value - target) * (_from - target) > 0) return;
    _arrival!.complete();
    _arrival = null;
  }

  /// Lifts, slides to [on], and settles. Ends once it is across.
  Future<void> _cross(bool on) async {
    final int run = ++_run;
    _headedFor = on;
    if (_still) return _springTo(on);
    _sliding.value = _up;
    await _sliding.animateTo(
      1,
      duration: _lift * (1 - _sliding.value).clamp(0, 1),
      curve: Curves.easeOut,
    );
    if (!mounted || run != _run) return;
    await _springTo(on);
    if (!mounted || run != _run) return;
    final Duration rest = _linger + _settle;
    unawaited(
      _sliding.animateTo(
        0,
        duration: rest,
        curve: Interval(
          _linger.inMilliseconds / rest.inMilliseconds,
          1,
          curve: Curves.easeOut,
        ),
      ),
    );
  }

  Future<void> _tap() async {
    Haptics.selection();
    Sounds.toggle(!(_unreported ?? widget.value));
    if (!widget.slideFirst) {
      // The new value sets it moving. If it is turned down, nothing moves.
      widget.onChanged?.call(!widget.value);
      return;
    }
    final bool next = !(_unreported ?? widget.value);
    _unreported = next;
    final int run = _run + 1;
    await _cross(next);
    if (mounted && run == _run) _report();
  }

  void _report() {
    final bool? next = _unreported;
    _unreported = null;
    if (next != null && next != widget.value) widget.onChanged?.call(next);
  }

  void _dragStart(DragStartDetails details) {
    _run++;
    _sliding.value = _up;
    _sliding.animateTo(0, duration: _settle);
    _arrival = null;
    _on.stop();
    _dragAt = _on.value;
    _dragging = true;
    _hold(true);
  }

  void _dragUpdate(DragUpdateDetails details) {
    _dragAt += details.primaryDelta! / _LensPainter.travel;
    final double end = _dragAt.clamp(0, 1);
    _on.value = end + GlassJelly.resist(_dragAt - end, _give);
  }

  Future<void> _dragEnd() async {
    if (!_dragging) return;
    _dragging = false;
    _hold(false);
    final bool next = _on.value >= 0.5;
    _headedFor = next;
    final bool changed = next != (_unreported ?? widget.value);
    if (changed) {
      Haptics.selection();
      Sounds.toggle(next);
    }
    if (widget.slideFirst) {
      _unreported = next;
    } else if (changed) {
      widget.onChanged?.call(next);
    }
    final int run = ++_run;
    await _springTo(next);
    // The change just reported may not have been built yet.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || run != _run) return;
    if (widget.slideFirst) {
      _report();
    } else if (widget.value != next && widget.onChanged != null) {
      // Turned down.
      unawaited(_cross(widget.value));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool enabled = widget.onChanged != null;
    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: MediaQuery(
        // The thumb has 16 points to travel, less than a drag normally takes to
        // be told from a tap.
        data: MediaQuery.of(
          context,
        ).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 8)),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? _tap : null,
          onTapDown: enabled ? (_) => _hold(true) : null,
          onTapUp: enabled ? (_) => _hold(false) : null,
          onTapCancel: enabled
              ? () {
                  if (!_dragging) _hold(false);
                }
              : null,
          onHorizontalDragStart: enabled ? _dragStart : null,
          onHorizontalDragUpdate: enabled ? _dragUpdate : null,
          onHorizontalDragEnd: enabled ? (_) => _dragEnd() : null,
          onHorizontalDragCancel: enabled ? _dragEnd : null,
          child: Opacity(
            opacity: enabled ? 1 : 0.5,
            child: SizedBox(
              width: _LensPainter.track.width,
              height: kMinInteractiveDimension,
              child: AnimatedBuilder(
                animation: _motion,
                builder: (context, _) => CustomPaint(
                  painter: _LensPainter(
                    on: _on.value,
                    up: _up,
                    speed: _on.isAnimating ? _on.velocity : 0,
                    dark: theme.brightness == Brightness.dark,
                    accent: theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LensPainter extends CustomPainter {
  const _LensPainter({
    required this.on,
    required this.up,
    required this.speed,
    required this.dark,
    required this.accent,
  });

  static const Size track = Size(48, 20);
  static const Size _thumb = Size(28, 16);
  static const double _gap = 2;
  static const double _lensScale = 1.5;
  static const double travel = 48 - 28 - 2 * _gap;

  final double on;
  final double up;

  /// Of [on], a second. It draws the thumb out.
  final double speed;
  final bool dark;
  final Color accent;

  static RRect _pill(Rect rect) =>
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2));

  static Paint _blurred(Color color, double radius) => Paint()
    ..color = color
    ..maskFilter = MaskFilter.blur(
      BlurStyle.normal,
      Shadow.convertRadiusToSigma(radius),
    );

  @override
  void paint(Canvas canvas, Size size) {
    final Offset middle = size.center(Offset.zero);
    final Color fill = Color.lerp(
      dark ? const Color(0xFF333133) : const Color(0xFFDFDFDF),
      accent,
      on.clamp(0, 1),
    )!;
    canvas.drawRRect(
      _pill(
        Rect.fromCenter(
          center: middle,
          width: track.width,
          height: track.height,
        ),
      ),
      Paint()..color = fill,
    );

    final double scale = 1 + up * (_lensScale - 1);
    // Longer with speed, and with being pulled past an end. Thinner to match.
    final double past = (on - on.clamp(0, 1)).abs();
    final double stretch = math.min(0.08, speed.abs() * 0.007 + past * 0.3);
    final RRect thumb = _pill(
      Rect.fromCenter(
        center: middle.translate((on - 0.5) * travel, 0),
        width: _thumb.width * scale * (1 + stretch),
        height: _thumb.height * scale * (1 - stretch * 0.6),
      ),
    );
    // The spring runs past its ends. Colours do not.
    final double clear = up.clamp(0, 1);
    if (clear < 1) {
      final Color solid = dark
          ? Color.lerp(const Color(0xFF111111), Colors.white, on.clamp(0, 1))!
          : Colors.white;
      final double left = 1 - clear;
      if (!dark) {
        canvas.drawRRect(
          thumb.shift(const Offset(0, 1)),
          _blurred(Color.fromRGBO(0, 0, 0, 0.12 * left), 3),
        );
      }
      canvas.drawRRect(
        thumb,
        Paint()..color = solid.withValues(alpha: solid.a * left),
      );
    }
    if (clear > 0) _paintLens(canvas, thumb, middle, fill, clear);
  }

  void _paintLens(
    Canvas canvas,
    RRect lens,
    Offset middle,
    Color fill,
    double clear,
  ) {
    Color fade(Color color) => color.withValues(alpha: color.a * clear);
    canvas
      ..drawRRect(
        lens.shift(const Offset(0, 1)),
        _blurred(fade(Color(dark ? 0x66000000 : 0x3D000000)), 3),
      )
      ..drawRRect(
        lens,
        Paint()..color = fade(Color(dark ? 0xF5111111 : 0xD1FFFFFF)),
      )
      ..save()
      ..clipRRect(lens)
      // The track, a little smaller through the glass. It stays where it is as
      // the lens moves over it.
      ..drawRRect(
        _pill(
          Rect.fromCenter(
            center: middle,
            width: track.width - 2 * _gap,
            height: track.height - 2 * _gap,
          ),
        ),
        Paint()..color = fade(fill),
      )
      // Shade just inside the edge, from the top left.
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(lens.outerRect.inflate(8))
          ..addRRect(lens.shift(const Offset(1, 1))),
        _blurred(
          fade(dark ? const Color(0x0FD7D7FF) : const Color(0x33000000)),
          dark ? 2 : 3,
        ),
      )
      ..restore()
      ..drawRRect(
        lens.deflate(0.25),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5
          ..color = fade(
            Color.lerp(
              dark ? const Color(0xFF393739) : const Color(0xFFA7A7AB),
              accent,
              on.clamp(0, 1),
            )!,
          ),
      );
  }

  @override
  bool shouldRepaint(_LensPainter old) =>
      on != old.on ||
      up != old.up ||
      speed != old.speed ||
      dark != old.dark ||
      accent != old.accent;
}
