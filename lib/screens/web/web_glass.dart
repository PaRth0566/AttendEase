import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'web_glass_optics.dart';
import 'web_palette.dart';
import 'web_platform.dart';
import 'web_rendering.dart';

export 'web_glass_motion.dart';
export 'web_glass_optics.dart';

/// How far a piece of glass stands off the page.
///
/// [card] sits on the backdrop, which is already a smooth wash of light, so
/// blurring it would cost a full-screen pass and change nothing: it is tint and
/// edge only. [bar] and [sheet] float over moving content and really blur it.
/// [pill] is a lens resting on another piece of glass.
enum GlassDepth { card, bar, sheet, pill }

/// The recipe for one piece of glass. web/appearance.css carries the same
/// numbers for the plain HTML pages.
class _Glass {
  const _Glass({
    required this.fill,
    required this.rim,
    required this.outline,
    this.bevel = Colors.transparent,
    this.shadows = const [],
    this.blur = 0,
  });

  /// Top-left to bottom-right, the way the light falls.
  final List<Color> fill;
  final List<Color> rim;

  /// A dark hairline outside the rim, so white glass keeps its edge on a pale
  /// page.
  final Color outline;

  /// Light caught inside the thickness of the edge.
  final Color bevel;
  final List<BoxShadow> shadows;
  final double blur;

  static const _shade = Color(0xFF23251F);

  static _Glass of(WebPalette p, GlassDepth depth) {
    Color white(double light, double dark) =>
        Colors.white.withValues(alpha: p.mix(light, dark));
    Color shade(double light, double dark) =>
        p.blend(_shade, Colors.black).withValues(alpha: p.mix(light, dark));
    Color tint(Color dark, double lightAlpha, double darkAlpha) => p
        .blend(Colors.white, dark)
        .withValues(alpha: p.mix(lightAlpha, darkAlpha));

    return switch (depth) {
      GlassDepth.card => _Glass(
        fill: [white(0.86, 0.135), white(0.70, 0.075)],
        rim: [white(1, 0.30), white(0.55, 0.09), white(0.9, 0.17)],
        outline: shade(0.07, 0.30),
        shadows: [
          BoxShadow(
            color: shade(0.09, 0.28),
            blurRadius: 30,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      GlassDepth.bar => _Glass(
        fill: [
          tint(const Color(0xFF2C2F36), 0.70, 0.62),
          tint(const Color(0xFF1B1D22), 0.54, 0.58),
        ],
        rim: [white(1, 0.46), white(0.5, 0.10), white(1, 0.30)],
        outline: shade(0.10, 0.42),
        bevel: white(0.75, 0.13),
        shadows: [
          BoxShadow(
            color: shade(0.11, 0.42),
            blurRadius: 34,
            offset: const Offset(0, 14),
          ),
          BoxShadow(
            color: shade(0.08, 0.30),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
        blur: 16,
      ),
      GlassDepth.sheet => _Glass(
        fill: [
          tint(const Color(0xFF2B2E35), 0.84, 0.78),
          tint(const Color(0xFF1C1E23), 0.70, 0.74),
        ],
        rim: [white(1, 0.36), white(0.6, 0.10), white(0.95, 0.20)],
        outline: shade(0.10, 0.45),
        bevel: white(0.6, 0.08),
        shadows: [
          BoxShadow(
            color: shade(0.22, 0.55),
            blurRadius: 60,
            offset: const Offset(0, 24),
          ),
        ],
        blur: 30,
      ),
      GlassDepth.pill => _Glass(
        fill: [white(0.96, 0.24), white(0.66, 0.11)],
        rim: [white(1, 0.55), white(0.8, 0.12), white(1, 0.34)],
        outline: shade(0.09, 0.28),
        bevel: white(0.9, 0.12),
        shadows: [
          BoxShadow(
            color: shade(0.14, 0.34),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
    };
  }
}

Color _fade(Color color, double t) =>
    t >= 1 ? color : color.withValues(alpha: color.a * t);

/// Drops the shadow outside the shape only: glass is see-through, so a shadow
/// drawn underneath it would dirty its middle.
///
/// Cards skip the cut. There are many of them, all moving while the page
/// scrolls, and cutting costs more than drawing; [_Glass] makes their fill a
/// touch stronger instead.
class _GlassShadow extends CustomPainter {
  const _GlassShadow(this.palette, this.depth, this.radius, this.reveal);

  final WebPalette palette;
  final GlassDepth depth;
  final BorderRadius radius;
  final double reveal;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = radius.toRRect(Offset.zero & size);
    final shadows = _Glass.of(palette, depth).shadows;
    if (shadows.isEmpty) return;
    canvas.save();
    if (depth != GlassDepth.card) {
      canvas.clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(shape.outerRect.inflate(120))
          ..addRRect(shape),
      );
    }
    for (final shadow in shadows) {
      canvas.drawRRect(
        shape.shift(shadow.offset),
        Paint()
          ..color = _fade(shadow.color, reveal)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadow.blurSigma),
      );
    }
    canvas.restore();
  }

  // Only what is inside the glass takes taps, never its shadow or its corners.
  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_GlassShadow old) =>
      old.palette != palette ||
      old.depth != depth ||
      old.radius != radius ||
      old.reveal != reveal;
}

class _GlassFace extends CustomPainter {
  const _GlassFace(
    this.palette,
    this.depth,
    this.radius, {
    this.reveal = 1,
    this.solid = false,
    this.accent,
  });

  final WebPalette palette;
  final GlassDepth depth;
  final BorderRadius radius;
  final double reveal;

  /// Nothing is blurred behind it, so it must hide what it covers.
  final bool solid;

  /// Lights the edge, for a card that is open or active.
  final Color? accent;

  @override
  void paint(Canvas canvas, Size size) {
    final glass = _Glass.of(palette, depth);
    final rect = Offset.zero & size;
    final shape = radius.toRRect(rect);
    Shader light(List<Color> colors) => ui.Gradient.linear(
      rect.topLeft,
      rect.bottomRight,
      [for (final color in colors) _fade(color, reveal)],
      [for (var i = 0; i < colors.length; i++) i / (colors.length - 1)],
    );

    if (solid) {
      canvas.drawRRect(shape, Paint()..color = _fade(palette.raised, reveal));
    }
    canvas.drawRRect(shape, Paint()..shader = light(glass.fill));

    if (glass.bevel.a > 0) {
      // Thin rings rather than a blur, which would be worked out again for
      // every shape and every frame.
      canvas
        ..save()
        ..clipRRect(shape);
      for (final (width, share) in const [
        (9.0, 0.16),
        (6.0, 0.26),
        (3.4, 0.5),
      ]) {
        canvas.drawRRect(
          shape,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..color = _fade(glass.bevel, reveal * share),
        );
      }
      canvas.restore();
    }

    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas
      ..drawRRect(
        shape.deflate(0.5),
        edge..color = _fade(glass.outline, reveal),
      )
      ..drawRRect(
        shape.deflate(depth == GlassDepth.card ? 0.5 : 1),
        edge..shader = light(glass.rim),
      );
    if (accent case final accent?) {
      canvas.drawRRect(
        shape.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = _fade(accent, reveal),
      );
    }
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_GlassFace old) =>
      old.palette != palette ||
      old.depth != depth ||
      old.radius != radius ||
      old.reveal != reveal ||
      old.solid != solid ||
      old.accent != accent;
}

/// A pane of glass around [child].
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.depth = GlassDepth.card,
    this.radius = const BorderRadius.all(Radius.circular(22)),
    this.reveal = const AlwaysStoppedAnimation(1),
    this.accent,
    this.clip = false,
  });

  final Widget child;
  final GlassDepth depth;
  final BorderRadius radius;

  /// Brings the glass in on a route's animation. A fade wrapped around the
  /// whole pane would cut the blur off from the page until the fade ended.
  final Animation<double> reveal;
  final Color? accent;

  /// Clip [child] to the shape. Floating glass always is.
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final palette = WebPalette.of(context);
    // The bars are small enough to blur on any device, if not to bend. A sheet
    // covers most of the screen, so a slow one gets it solid.
    final lightweight = WebRendering.lightweightOf(context);
    final solid =
        prefersReducedTransparency() ||
        (depth == GlassDepth.sheet && lightweight);
    final sigma = _Glass.of(palette, depth).blur;
    final content = Material(type: MaterialType.transparency, child: child);

    return AnimatedBuilder(
      animation: reveal,
      child: content,
      builder: (context, child) {
        final t = reveal.value.clamp(0.0, 1.0);
        final floating = sigma > 0;
        Widget pane = CustomPaint(
          painter: _GlassFace(
            palette,
            depth,
            radius,
            reveal: t,
            solid: floating && solid,
            accent: accent,
          ),
          child: switch (depth) {
            _ when t < 1 => Opacity(opacity: t, child: child),
            GlassDepth.bar => GlassLight(radius: radius, child: child!),
            _ => child,
          },
        );
        if (floating && !solid) {
          pane = Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: GlassBackdropFilter(
                  radius: radius,
                  blur: sigma,
                  strength: t,
                  bend: !lightweight,
                ),
              ),
              pane,
            ],
          );
        }
        return CustomPaint(
          painter: _GlassShadow(palette, depth, radius, t),
          child: floating || clip
              ? ClipRRect(borderRadius: radius, child: pane)
              : pane,
        );
      },
    );
  }
}

/// The lit rim alone, over a control that already has its own fill.
class GlassEdge extends StatelessWidget {
  const GlassEdge({super.key, required this.child, this.strength = 1});

  final Widget child;
  final double strength;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(foregroundPainter: _EdgePainter(strength), child: child);
}

class _EdgePainter extends CustomPainter {
  const _EdgePainter(this.strength);

  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.height / 2),
    );
    Color white(double alpha) =>
        Colors.white.withValues(alpha: alpha * strength);
    canvas
      ..drawRRect(
        shape,
        Paint()
          ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
            white(0.20),
            white(0),
          ]),
      )
      ..drawRRect(
        shape.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..shader = ui.Gradient.linear(
            rect.topLeft,
            rect.bottomRight,
            [white(0.65), white(0.10), white(0.40)],
            const [0, 0.5, 1],
          ),
      );
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_EdgePainter old) => old.strength != strength;
}

// ── Backdrop ────────────────────────────────────────────────────────────────

/// The page every pane of glass sits over: plain paper in even daylight, a
/// little darker toward the foot so white glass stands off it. It stays still
/// while content scrolls. Mirrored by `--light` in web/appearance.css.
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(painter: GlassPaper(WebPalette.of(context))),
        ),
      ),
      child,
    ],
  );
}

/// The paper itself. Laid over the page at less than full [opacity] it fades
/// what is there.
class GlassPaper extends CustomPainter {
  const GlassPaper(this.palette, {this.opacity = 1});

  final WebPalette palette;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
          _fade(palette.paper, opacity),
          _fade(palette.paperFoot, opacity),
        ]),
    );
  }

  @override
  bool shouldRepaint(GlassPaper old) =>
      old.palette != palette || old.opacity != opacity;
}
