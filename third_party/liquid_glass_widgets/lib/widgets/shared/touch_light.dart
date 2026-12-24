// AttendEase addition — see README.attendease.md ("The touch light").

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../utils/glass_spring.dart';

/// Light that gathers in a bar's glass under the finger, follows it, and drains
/// away when it lifts.
///
/// It goes between the glass and the icons. The renderer's own glow is painted
/// over both, and additive light over an icon washes its colour out.
class TouchLight extends StatefulWidget {
  const TouchLight({
    required this.touch,
    required this.color,
    this.radius = 150,
    super.key,
  });

  /// Where the finger is, in this widget's space, or null when it is up.
  final ValueListenable<Offset?> touch;
  final Color color;
  final double radius;

  @override
  State<TouchLight> createState() => _TouchLightState();
}

class _TouchLightState extends State<TouchLight> with TickerProviderStateMixin {
  late final _place = OffsetSpringController(
    vsync: this,
    spring: GlassSpring.interactive(),
  );
  late final _strength = SingleSpringController(
    vsync: this,
    spring: GlassSpring.smooth(duration: const Duration(milliseconds: 260)),
    lowerBound: 0,
    upperBound: 1,
  );
  bool _down = false;

  @override
  void initState() {
    super.initState();
    widget.touch.addListener(_follow);
  }

  @override
  void didUpdateWidget(TouchLight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.touch != widget.touch) {
      oldWidget.touch.removeListener(_follow);
      widget.touch.addListener(_follow);
    }
  }

  @override
  void dispose() {
    widget.touch.removeListener(_follow);
    _place.dispose();
    _strength.dispose();
    super.dispose();
  }

  void _follow() {
    final at = widget.touch.value;
    if (at == null) {
      _down = false;
      _strength.spring = GlassSpring.smooth(
        duration: const Duration(milliseconds: 520),
      );
      _strength.animateTo(0);
      return;
    }
    if (_down) {
      _place.animateTo(at);
      return;
    }
    _down = true;
    _place.value = at;
    _strength.spring = GlassSpring.smooth(
      duration: const Duration(milliseconds: 260),
    );
    _strength.animateTo(1);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _LightPainter(
              place: _place,
              strength: _strength,
              color: widget.color,
              radius: widget.radius,
            ),
          ),
        ),
      );
}

class _LightPainter extends CustomPainter {
  _LightPainter({
    required this.place,
    required this.strength,
    required this.color,
    required this.radius,
  }) : super(repaint: Listenable.merge([place, strength]));

  final OffsetSpringController place;
  final SingleSpringController strength;
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (strength.value <= 0.004) return;
    final at = Rect.fromCircle(center: place.value, radius: radius);
    Color c(double share) =>
        color.withValues(alpha: color.a * strength.value * share);
    // Drawn as the bar's own capsule, so nothing needs clipping.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(size.shortestSide / 2),
      ),
      Paint()
        ..shader = RadialGradient(
          colors: [c(1), c(0.42), c(0)],
          stops: const [0, 0.45, 1],
        ).createShader(at),
    );
  }

  @override
  bool shouldRepaint(_LightPainter oldDelegate) =>
      color != oldDelegate.color || radius != oldDelegate.radius;
}
