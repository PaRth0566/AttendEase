import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Light caught along the edge of a capsule of glass: bright where it faces the
/// light at the top left, faint along its sides, and bright again where the
/// light leaves at the bottom right.
///
/// For the simplest glass, whose edge has no shader to light it.
class GlassRimPainter extends CustomPainter {
  const GlassRimPainter({required this.brightness, this.inset = EdgeInsets.zero});

  final Brightness brightness;

  /// Space between the painted area and the glass.
  final EdgeInsets inset;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = inset.deflateRect(Offset.zero & size).deflate(0.5);
    final bool isDark = brightness == Brightness.dark;
    Color white(double alpha) =>
        const Color(0xFFFFFFFF).withValues(alpha: alpha);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide / 2)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          isDark
              ? [white(0.55), white(0.14), white(0.38)]
              : [white(1), white(0.5), white(0.9)],
          const [0, 0.5, 1],
        ),
    );
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(GlassRimPainter oldDelegate) =>
      brightness != oldDelegate.brightness || inset != oldDelegate.inset;
}
