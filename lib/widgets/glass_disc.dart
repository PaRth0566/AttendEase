import 'package:flutter/material.dart';

import '../theme/glass_nav_theme.dart';

/// The glass of a `GlassCircle`, painted.
///
/// The real one bends the page behind it with a shader, which costs too much to
/// put on every row of a list, and shows nothing on a plain card: with nothing
/// behind it to bend, all that is left of it is what this draws.
class GlassDisc extends StatelessWidget {
  const GlassDisc({
    super.key,
    required this.size,
    this.enabled = true,
    this.focusRing,
  });

  /// Across. Smaller where there is less room, and round all the same.
  final double size;
  final bool enabled;

  /// Around the button a keyboard is on.
  final Color? focusRing;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: enabled ? 1 : 0.5,
    child: Center(
      child: ConstrainedBox(
        constraints: BoxConstraints.loose(Size.square(size)),
        child: AspectRatio(
          aspectRatio: 1,
          child: CustomPaint(
            painter: _ClearGlassPainter(
              brightness: Theme.of(context).brightness,
              lifted: enabled,
              focusRing: focusRing,
            ),
          ),
        ),
      ),
    ),
  );
}

/// The same glass as a capsule, for a choice. A chosen one lies in the page in
/// place of standing on it, like the pill in the nav bar.
class GlassPill extends StatelessWidget {
  const GlassPill({super.key, required this.chosen});

  final bool chosen;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _ClearGlassPainter(
      brightness: Theme.of(context).brightness,
      lifted: !chosen,
      chosen: chosen,
    ),
    child: const SizedBox.expand(),
  );
}

class _ClearGlassPainter extends CustomPainter {
  const _ClearGlassPainter({
    required this.brightness,
    required this.lifted,
    this.chosen = false,
    this.focusRing,
  });

  final Brightness brightness;
  final bool lifted;
  final bool chosen;
  final Color? focusRing;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final RRect shape = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.shortestSide / 2),
    );
    if (chosen) {
      _paintChosen(canvas, shape, brightness);
    } else {
      _paintGlass(canvas, shape, brightness, lifted: lifted);
    }
    if (focusRing case final Color ring) {
      canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = ring,
      );
    }
  }

  @override
  bool shouldRepaint(_ClearGlassPainter oldDelegate) =>
      brightness != oldDelegate.brightness ||
      lifted != oldDelegate.lifted ||
      chosen != oldDelegate.chosen ||
      focusRing != oldDelegate.focusRing;
}

void _paintChosen(Canvas canvas, RRect shape, Brightness brightness) => canvas
  ..drawRRect(shape, Paint()..color = GlassNavTheme.selectionTint(brightness))
  ..drawRRect(
    shape.deflate(0.5),
    Paint()
      ..style = PaintingStyle.stroke
      ..color = brightness == Brightness.dark
          ? const Color(0x24FFFFFF)
          : const Color(0x0F1B2333),
  );

/// How much light the edge gathers, a line at a time from the outside in.
const List<double> _edgeLight = [0.62, 0.36, 0.18, 0.07];
const List<double> _edgeDark = [0.03, 0.016, 0.008, 0.004];

/// A clear middle with a little shade under its top edge, a bright line around
/// it and a close shadow. The values were read off a `GlassCircle`, on the page
/// and on a card.
void _paintGlass(
  Canvas canvas,
  RRect shape,
  Brightness brightness, {
  required bool lifted,
}) {
  final bool dark = brightness == Brightness.dark;
  final Rect rect = shape.outerRect;
  if (!dark && lifted) {
    canvas
      ..save()
      // Clear glass: the shadow falls around it, and does not show through.
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect.inflate(24))
          ..addRRect(shape),
      )
      ..drawRRect(
        shape.shift(const Offset(0, 1)).inflate(1),
        Paint()
          ..color = const Color(0x24000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      )
      ..restore();
  }
  canvas.drawRRect(
    shape,
    dark
        ? (Paint()..color = const Color(0x1AFFFFFF))
        : (Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x0C1B2333), Color(0x0A1B2333), Color(0x031B2333)],
              stops: [0, 0.45, 1],
            ).createShader(rect)),
  );
  const double line = 1.2;
  final Paint light = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = line;
  for (final (i, alpha) in (dark ? _edgeDark : _edgeLight).indexed) {
    light.color = Color.from(alpha: alpha, red: 1, green: 1, blue: 1);
    canvas.drawRRect(shape.deflate(line * (i + (dark ? 1.1 : 0.8))), light);
  }
  // In the dark a hairline is enough. On a light page the line is all that shows
  // where the glass ends, and stands a little past its edge.
  light
    ..strokeWidth = dark ? 0.7 : line
    ..color = dark ? const Color(0x30FFFFFF) : const Color(0xFFFFFFFF);
  canvas.drawRRect(dark ? shape.deflate(0.35) : shape.inflate(0.3), light);
}
