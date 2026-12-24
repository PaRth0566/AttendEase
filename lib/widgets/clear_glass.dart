import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Very clear glass with a strong bend at its edge, as a capsule behind
/// [child].
///
/// The look is that of FinFlow's nav bar. The shader is a port of its Android
/// one; see the note in `shaders/clear_glass.frag`.
class ClearGlass extends StatefulWidget {
  const ClearGlass({super.key, required this.child});

  final Widget child;

  static ui.FragmentProgram? _program;

  /// Whether [load] has run. Without the shader there is nothing to draw.
  static bool get isReady => _program != null;

  /// Call before the first frame.
  static Future<void> load() async {
    _program ??= await ui.FragmentProgram.fromAsset('shaders/clear_glass.frag');
  }

  @override
  State<ClearGlass> createState() => _ClearGlassState();
}

class _ClearGlassState extends State<ClearGlass> {
  final ui.FragmentShader _shader = ClearGlass._program!.fragmentShader();

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ClearGlassBox(
    shader: _shader,
    dark: Theme.of(context).brightness == Brightness.dark,
    pixelRatio: MediaQuery.devicePixelRatioOf(context),
    child: widget.child,
  );
}

class _ClearGlassBox extends SingleChildRenderObjectWidget {
  const _ClearGlassBox({
    required this.shader,
    required this.dark,
    required this.pixelRatio,
    required super.child,
  });

  final ui.FragmentShader shader;
  final bool dark;
  final double pixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderClearGlass(shader, dark, pixelRatio);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderClearGlass renderObject,
  ) {
    renderObject
      ..dark = dark
      ..pixelRatio = pixelRatio
      ..markNeedsPaint();
  }
}

class _RenderClearGlass extends RenderProxyBox {
  _RenderClearGlass(this.shader, this.dark, this.pixelRatio);

  final ui.FragmentShader shader;
  bool dark;
  double pixelRatio;

  /// `blur: 1.5` in FinFlow, as Android turns a blur radius into a sigma.
  double get _sigma => (0.57735 * 1.5 * pixelRatio + 0.5) / pixelRatio;

  @override
  bool get alwaysNeedsCompositing => true;

  void _setUniforms() {
    // Where it is drawn, which is not its size while something scales it.
    final Rect drawn = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    final Offset center = drawn.center * pixelRatio;
    final double extent = drawn.shortestSide;
    final double d = pixelRatio;
    final values = <double>[
      center.dx, center.dy, //
      drawn.width / 2 * d, drawn.height / 2 * d,
      extent / 2 * d,
      d,
      (extent * 0.25).clamp(0, 20) * d, -(extent * 0.5).clamp(0, 60) * d,
      (extent * 0.2).clamp(16, 999) * d, -(extent * 0.25).clamp(16, 999) * d,
      // GlassRecipe.ControlDark and ControlLight.
      ...(dark ? [1.3, 0.125, 1.125, 0.4] : [1.2, 0.4, 1.03, 0.0]),
      dark ? 0 : 0.2,
      0, 0, 0, dark ? 0.16 : 0.05,
      dark ? 0.2588 : -0.2756, dark ? 1 : 0.55,
    ];
    // 0 and 1 are the texture size, which the engine fills in.
    for (final (i, value) in values.indexed) {
      shader.setFloat(i + 2, value);
    }
  }

  ui.ImageFilter _currentLens() {
    _setUniforms();
    return ui.ImageFilter.shader(shader);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final Rect bounds = Offset.zero & size;
    context.pushClipRRect(
      true,
      offset,
      bounds,
      RRect.fromRectAndRadius(bounds, Radius.circular(size.shortestSide / 2)),
      (context, offset) => context.pushLayer(
        BackdropFilterLayer(
          filter: ui.ImageFilter.blur(sigmaX: _sigma, sigmaY: _sigma),
        ),
        (_, _) {},
        offset,
      ),
    );
    // Two more pixels all round, for the line of light outside the edge.
    context.pushClipRect(
      true,
      offset,
      bounds.inflate(2),
      (context, offset) =>
          context.pushLayer(_LensLayer(_currentLens), (_, _) {}, offset),
    );
    super.paint(context, offset);
  }
}

/// The bend, aimed afresh every frame.
///
/// The shader is told where on the screen the glass is. A page that slides moves
/// its layers without painting them again, so aiming it in `paint` would leave
/// the glass behind.
class _LensLayer extends ContainerLayer {
  _LensLayer(this.lens);

  final ui.ImageFilter Function() lens;

  @override
  bool get alwaysNeedsAddToScene => true;

  @override
  void addToScene(ui.SceneBuilder builder) {
    engineLayer = builder.pushBackdropFilter(
      lens(),
      oldLayer: engineLayer as ui.BackdropFilterEngineLayer?,
    );
    addChildrenToScene(builder);
    builder.pop();
  }
}
