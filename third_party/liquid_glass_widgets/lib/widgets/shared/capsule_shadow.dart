// AttendEase addition — see README.attendease.md ("The shadow").

import 'package:flutter/widgets.dart';

/// A soft shadow around a capsule of glass, and never under it, where the glass
/// would show it.
///
/// A blurred rounded rectangle has a closed form, so this is one cheap draw.
/// The renderer's own shadow blurs the glass's shape through offscreen layers,
/// every time the page under it scrolls.
class CapsuleShadowPainter extends CustomPainter {
  const CapsuleShadowPainter({
    required this.color,
    this.blurRadius = 26,
    this.offset = const Offset(0, 7),
    this.inset = EdgeInsets.zero,
  });

  final Color color;
  final double blurRadius;
  final Offset offset;

  /// Space between the painted area and the glass.
  final EdgeInsets inset;

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0) return;
    final rect = inset.deflateRect(Offset.zero & size);
    final capsule = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.shortestSide / 2),
    );
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect.inflate(blurRadius * 2 + offset.distance))
          ..addRRect(capsule),
      )
      ..drawRRect(
        capsule.shift(offset),
        Paint()
          ..color = color
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            Shadow.convertRadiusToSigma(blurRadius),
          ),
      )
      ..restore();
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(CapsuleShadowPainter oldDelegate) =>
      color != oldDelegate.color ||
      blurRadius != oldDelegate.blurRadius ||
      offset != oldDelegate.offset ||
      inset != oldDelegate.inset;
}
