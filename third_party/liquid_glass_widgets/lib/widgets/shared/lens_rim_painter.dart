// AttendEase addition — see README.attendease.md ("The lens").

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The edge of a lifted pill, drawn rather than shaded: a crisp lit line with a
/// trace of colour, over a faint glow inside it.
///
/// Phones that cannot run the lens shader get this. It is two strokes.
class LensRimPainter extends CustomPainter {
  const LensRimPainter({required this.lift, this.turn = 0, this.dark = true});

  /// 0 at rest, where nothing is drawn, to 1.
  final double lift;

  /// Turns the light around the edge as the pill travels, in radians.
  final double turn;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final double alpha = lift.clamp(0.0, 1.0);
    if (alpha == 0) return;
    final rect = Offset.zero & size;
    RRect ring(double inset) {
      final r = rect.deflate(inset);
      return RRect.fromRectAndRadius(r, Radius.circular(r.shortestSide / 2));
    }

    Color c(int rgb, double a) => Color(rgb).withValues(alpha: a * alpha);
    final light = SweepGradient(
      transform: GradientRotation(-math.pi * 0.75 + turn),
      colors: dark
          ? [
              c(0xFFFFFFFF, 1),
              c(0xFFCFE4FF, 0.72),
              c(0xFFFFFFFF, 0.6),
              c(0xFFFFFFFF, 0.92),
              c(0xFFFFE6CC, 0.72),
              c(0xFFFFFFFF, 0.6),
              c(0xFFFFFFFF, 1),
            ]
          : [
              c(0xFF7C8798, 0.55),
              c(0xFF7FA6E6, 0.5),
              c(0xFF9AA3B2, 0.38),
              c(0xFF7C8798, 0.5),
              c(0xFFD9A877, 0.5),
              c(0xFF9AA3B2, 0.38),
              c(0xFF7C8798, 0.55),
            ],
    ).createShader(rect);
    canvas
      ..drawRRect(
        ring(3),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = Color(0xFFFFFFFF).withValues(
            alpha: (dark ? 0.07 : 0.5) * alpha,
          ),
      )
      ..drawRRect(
        ring(0.7),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..shader = light,
      );
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(LensRimPainter oldDelegate) =>
      lift != oldDelegate.lift ||
      turn != oldDelegate.turn ||
      dark != oldDelegate.dark;
}
