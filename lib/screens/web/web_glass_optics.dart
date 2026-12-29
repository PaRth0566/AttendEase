import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'web_palette.dart';

/// Colour behind real glass comes through richer, not greyer.
ColorFilter _saturate(double s) {
  const r = 0.2126, g = 0.7152, b = 0.0722;
  final i = 1 - s;
  return ColorFilter.matrix([
    r * i + s, g * i, b * i, 0, 0, //
    r * i, g * i + s, b * i, 0, 0, //
    r * i, g * i, b * i + s, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);
}

/// Rings from the edge inward: how wide each is and how far it bends what is
/// behind it. The rim is thick and curved, so it bends light and stays fairly
/// clear; the flat middle only frosts. Every ring is a pass over the page, and
/// every strength of blur a program for the graphics card to compile, so there
/// are two rings and they share one blur.
///
/// Each is a whole pane laid over the last, not a ring cut out of the page: the
/// browser works out a cut like that on the processor, for every frame, and it
/// took longer than everything else on the page together.
const _rings = [(4.0, 11.0), (5.5, 4.5)];
const _ringBlur = 4.0;

/// Frosts whatever has been painted behind it and, with [bend], refracts it
/// around the rim. The browser cannot run a shader over the page, so the bend
/// is built from a few rings that each see the page slightly shrunk toward the
/// middle: near the edge you see what lies just outside it.
class GlassBackdropFilter extends LeafRenderObjectWidget {
  const GlassBackdropFilter({
    super.key,
    required this.radius,
    required this.blur,
    this.strength = 1,
    this.bend = false,
  });

  final BorderRadius radius;
  final double blur;

  /// 0 to 1, for bringing the glass in.
  final double strength;
  final bool bend;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlass(radius, blur, strength, bend);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderGlass).update(radius, blur, strength, bend);
  }
}

class _RenderGlass extends RenderBox {
  _RenderGlass(this._radius, this._blur, this._strength, this._bend);

  BorderRadius _radius;
  double _blur;
  double _strength;
  bool _bend;

  final _filters = [
    for (var i = 0; i <= _rings.length; i++) LayerHandle<BackdropFilterLayer>(),
  ];
  final _clips = [
    for (var i = 0; i <= _rings.length; i++) LayerHandle<ClipRRectLayer>(),
  ];

  void update(BorderRadius radius, double blur, double strength, bool bend) {
    if (radius == _radius &&
        blur == _blur &&
        strength == _strength &&
        bend == _bend) {
      return;
    }
    _radius = radius;
    _blur = blur;
    _strength = strength;
    _bend = bend;
    markNeedsPaint();
  }

  @override
  bool get sizedByParent => true;

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void dispose() {
    for (final handle in [..._filters, ..._clips]) {
      handle.layer = null;
    }
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final shape = _radius.toRRect(Offset.zero & size);
    var inset = 0.0, bent = 0.0;
    var ring = 0;
    if (_bend) {
      for (final (width, bend) in _rings) {
        // What is under it is already bent by the ring outside it.
        _pane(
          context,
          offset,
          ring++,
          shape.deflate(inset),
          _ringBlur,
          bend - bent,
        );
        bent = bend;
        inset += width;
      }
    }
    _pane(context, offset, ring, shape.deflate(inset), _blur, -bent);
  }

  void _pane(
    PaintingContext context,
    Offset offset,
    int index,
    RRect clip,
    double blur,
    double bend,
  ) {
    final sigma = blur * _strength;
    ui.ImageFilter filter = ui.ImageFilter.blur(
      sigmaX: sigma < 0.01 ? 0.01 : sigma,
      sigmaY: sigma < 0.01 ? 0.01 : sigma,
      tileMode: TileMode.mirror,
    );
    if (bend != 0) {
      final by = bend * _strength;
      final center = offset + size.center(Offset.zero);
      final sx = size.width / (size.width + 2 * by);
      final sy = size.height / (size.height + 2 * by);
      filter = ui.ImageFilter.compose(
        outer: filter,
        inner: ui.ImageFilter.matrix(
          (Matrix4.identity()
                ..translateByDouble(
                  center.dx * (1 - sx),
                  center.dy * (1 - sy),
                  0,
                  1,
                )
                ..scaleByDouble(sx, sy, 1, 1))
              .storage,
          filterQuality: FilterQuality.medium,
        ),
      );
    }
    // Once is enough for the panes on top of it as well.
    if (index == 0) {
      filter = ui.ImageFilter.compose(
        outer: _saturate(1 + 0.75 * _strength),
        inner: filter,
      );
    }
    _clips[index].layer = context.pushClipRRect(
      true,
      offset,
      Offset.zero & size,
      clip,
      (context, offset) {
        final layer = (_filters[index].layer ??= BackdropFilterLayer())
          ..filter = filter;
        context.pushLayer(layer, (context, offset) {
          context.canvas.drawRect(
            offset & size,
            Paint()..color = Colors.transparent,
          );
        }, offset);
      },
      oldLayer: _clips[index].layer,
    );
  }
}

/// A light that follows the cursor or finger across the glass, brightest where
/// it catches the rim.
class GlassLight extends StatefulWidget {
  const GlassLight({super.key, required this.radius, required this.child});

  final BorderRadius radius;
  final Widget child;

  @override
  State<GlassLight> createState() => _GlassLightState();
}

class _GlassLightState extends State<GlassLight>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  AnimationController get _glow => _controller ??= AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    reverseDuration: const Duration(milliseconds: 420),
  );
  final _at = ValueNotifier(Offset.zero);

  void _show(PointerEvent event) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _at.value = event.localPosition;
    if (_glow.status != AnimationStatus.forward && _glow.value < 1) {
      _glow.forward();
    }
  }

  void _hide(PointerEvent _) => _controller?.reverse();

  @override
  void dispose() {
    _controller?.dispose();
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    // Not the square corners outside the shape: those belong to the page.
    hitTestBehavior: HitTestBehavior.deferToChild,
    onHover: _show,
    onExit: _hide,
    child: Listener(
      onPointerDown: _show,
      onPointerMove: _show,
      onPointerUp: (event) {
        if (event.kind != ui.PointerDeviceKind.mouse) _hide(event);
      },
      onPointerCancel: _hide,
      // The light has a layer to itself, so following the cursor does not
      // repaint the bar.
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          if (!MediaQuery.disableAnimationsOf(context))
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _LightPainter(
                    _at,
                    _glow,
                    widget.radius,
                    WebPalette.of(context),
                  ),
                ),
              ),
            ),
          RepaintBoundary(child: widget.child),
        ],
      ),
    ),
  );
}

class _LightPainter extends CustomPainter {
  _LightPainter(this.at, this.glow, this.radius, this.palette)
    : super(repaint: Listenable.merge([at, glow]));

  final ValueNotifier<Offset> at;
  final Animation<double> glow;
  final BorderRadius radius;
  final WebPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeOut.transform(glow.value);
    if (t == 0) return;
    final rect = Offset.zero & size;
    final shape = radius.toRRect(rect);
    Shader light(double reach, double alpha) =>
        ui.Gradient.radial(at.value, reach, [
          Colors.white.withValues(alpha: alpha * t),
          Colors.white.withValues(alpha: 0),
        ]);
    canvas
      ..drawRRect(shape, Paint()..shader = light(130, palette.mix(0.55, 0.13)))
      ..drawRRect(
        shape.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..shader = light(150, palette.mix(1, 0.75)),
      );
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_LightPainter old) =>
      old.radius != radius || old.palette != palette;
}

/// Lets the page dissolve before it reaches the edge of the window, so nothing
/// is left showing sharp in the gap around a floating bar.
class GlassScrollEdge extends StatelessWidget {
  const GlassScrollEdge({super.key, required this.child, this.top = true});

  final Widget child;
  final bool top;

  @override
  Widget build(BuildContext context) {
    final palette = WebPalette.of(context);
    final paper = top ? palette.paper : palette.paperFoot;
    return CustomPaint(painter: _EdgeFade(paper, top), child: child);
  }
}

class _EdgeFade extends CustomPainter {
  const _EdgeFade(this.paper, this.top);

  final Color paper;
  final bool top;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          top ? rect.topCenter : rect.bottomCenter,
          top ? rect.bottomCenter : rect.topCenter,
          [
            paper.withValues(alpha: 0.96),
            paper.withValues(alpha: 0.72),
            paper.withValues(alpha: 0),
          ],
          const [0, 0.22, 0.8],
        ),
    );
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_EdgeFade old) => old.paper != paper || old.top != top;
}
