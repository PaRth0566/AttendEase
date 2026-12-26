import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Very clear glass with a strong bend at its edge, as a capsule behind
/// [child].
///
/// The look is that of FinFlow's nav bar. The shader is a port of its Android
/// one; see the note in `shaders/clear_glass.frag`.
class ClearGlass extends StatefulWidget {
  const ClearGlass({
    super.key,
    this.softens = true,
    this.drops,
    this.bud,
    this.isBud = false,
    this.tint,
    required this.child,
  });

  /// Whether it blurs the page a little before bending it. Off where the page
  /// is already blurred, which saves a pass.
  final bool softens;

  /// Drops to draw in place of the capsule. See `GlassDrops`.
  final Set<GlassDropBox>? drops;

  /// Joins this capsule to another that grows out of it. Give both the same one,
  /// and [isBud] to the smaller.
  final GlassBud? bud;
  final bool isBud;

  /// Laid over the glass, under its bright edge. Joined capsules need the same
  /// one, or the neck between them shows a seam.
  final Color? tint;

  /// The most [drops] the shader takes.
  static const int maxDrops = 3;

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
    softens: widget.softens,
    drops: widget.drops,
    bud: widget.bud,
    isBud: widget.isBud,
    tint: widget.tint,
    dark: Theme.of(context).brightness == Brightness.dark,
    pixelRatio: MediaQuery.devicePixelRatioOf(context),
    child: widget.child,
  );
}

class _ClearGlassBox extends SingleChildRenderObjectWidget {
  const _ClearGlassBox({
    required this.shader,
    required this.softens,
    required this.drops,
    required this.bud,
    required this.isBud,
    required this.tint,
    required this.dark,
    required this.pixelRatio,
    required super.child,
  });

  final ui.FragmentShader shader;
  final bool softens;
  final Set<GlassDropBox>? drops;
  final GlassBud? bud;
  final bool isBud;
  final Color? tint;
  final bool dark;
  final double pixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderClearGlass(shader, softens, drops, tint, dark, pixelRatio)
        ..joinTo(bud, isBud: isBud);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderClearGlass renderObject,
  ) {
    renderObject
      ..softens = softens
      ..drops = drops
      ..joinTo(bud, isBud: isBud)
      ..tint = tint
      ..dark = dark
      ..pixelRatio = pixelRatio
      ..markNeedsPaint();
  }
}

class _RenderClearGlass extends RenderProxyBox {
  _RenderClearGlass(
    this.shader,
    this.softens,
    this.drops,
    this.tint,
    this.dark,
    this.pixelRatio,
  );

  final ui.FragmentShader shader;
  bool softens;
  Set<GlassDropBox>? drops;
  Color? tint;
  bool dark;
  double pixelRatio;

  GlassBud? _bud;
  bool _isBud = false;

  void joinTo(GlassBud? bud, {required bool isBud}) {
    if (bud == _bud && isBud == _isBud) return;
    _leave();
    _bud = bud;
    _isBud = isBud;
    if (attached) _enter();
  }

  void _enter() => _isBud ? _bud?._bud = this : _bud?._stem = this;

  void _leave() {
    if (_bud?._bud == this) _bud!._bud = null;
    if (_bud?._stem == this) _bud!._stem = null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _enter();
  }

  @override
  void detach() {
    _leave();
    super.detach();
  }

  /// The capsule this one is joined to, while it is.
  RenderBox? get _partner {
    final GlassBud? bud = _bud;
    if (bud == null || bud._joined <= 0) return null;
    final RenderBox? other = _isBud ? bud._stem : bud._bud;
    return other != null && other.attached && other.hasSize ? other : null;
  }

  /// `blur: 1.5` in FinFlow, as Android turns a blur radius into a sigma.
  double get _sigma => (0.57735 * 1.5 * pixelRatio + 0.5) / pixelRatio;

  @override
  bool get alwaysNeedsCompositing => true;

  /// How far a drop at full stretch reaches for its neighbours, in points. It
  /// meets the one it is pulled toward and lets go of the one behind it.
  static const double _reach = 15;

  /// Where [box] is drawn, which is not its size while something scales it.
  static Rect _drawn(RenderBox box) => MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );

  void _setUniforms() {
    final List<GlassDropBox>? drops = this.drops
        ?.where((box) => box.hasSize)
        .take(ClearGlass.maxDrops)
        .toList();
    final List<Rect>? rects = drops?.map(_drawn).toList();
    final RenderBox? partner = _partner;
    final Rect? pair = partner == null ? null : _drawn(partner);
    final Rect drawn = _drawn(this);
    final Offset center = drawn.center * pixelRatio;
    // A drop's own size, so that the bend holds still while it stretches.
    final double extent = drops == null || drops.isEmpty
        ? drawn.shortestSide
        : drops.first.size.shortestSide;
    final double d = pixelRatio;
    // The glass's own shade, with [tint] over it.
    final Color shade = Color.alphaBlend(
      tint ?? const Color(0x00000000),
      Color.from(alpha: dark ? 0.16 : 0.05, red: 0, green: 0, blue: 0),
    );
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
      shade.r, shade.g, shade.b, shade.a,
      dark ? 0.2588 : -0.2756, dark ? 1 : 0.55,
      if (rects != null)
        for (var i = 0; i < ClearGlass.maxDrops; i++)
          if (i < rects.length) ...[
            rects[i].center.dx * d,
            rects[i].center.dy * d,
            rects[i].height / 2 * d,
            math.max(0, rects[i].width - rects[i].height) / 2 * d,
          ] else
          // A spare one, far out of sight.
          ...[
            -100000,
            -100000,
            0,
            0,
          ]
      else ...[
        ...pair == null
            ? const [0, 0, 0, 0]
            : [
                pair.center.dx * d,
                pair.center.dy * d,
                pair.width / 2 * d,
                pair.height / 2 * d,
              ],
        ...List.filled((ClearGlass.maxDrops - 1) * 4, 0),
      ],
      // Never quite 0, which asks for the capsule.
      if (drops != null)
        math.max(
          0.01,
          _reach * d * drops.fold(0, (most, b) => math.max(most, b.stretch)),
        )
      else
        pair == null ? 0 : _bud!._joined * d,
      drops == null || dark ? 0 : 0.12,
      pair == null ? 0 : 1,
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

  /// Where the lens may draw.
  Rect _lensBounds(Rect bounds) {
    // For the line of light outside the edge.
    const double edge = 2;
    // Room to swell and lean.
    if (drops != null) return bounds.inflate(14);
    if (_bud == null) return bounds.inflate(edge);
    // The stem's sides fill out a little where the bud leaves it.
    if (!_isBud) {
      return Rect.fromLTRB(-10, -edge, bounds.right + 10, bounds.bottom + edge);
    }
    final RenderBox? stem = _partner;
    if (stem == null) return bounds.inflate(edge);
    // All of the neck, down to where the stem's own glass takes over.
    final double end = globalToLocal(
      stem.localToGlobal(const Offset(0, -edge)),
    ).dy;
    return Rect.fromLTRB(-40, -8, bounds.right + 40, math.max(-8, end));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final Rect bounds = Offset.zero & size;
    if (softens) {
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
    }
    final Rect clip = _lensBounds(bounds);
    if (!clip.isEmpty) {
      context.pushClipRect(
        true,
        offset,
        clip,
        (context, offset) =>
            context.pushLayer(_LensLayer(_currentLens), (_, _) {}, offset),
      );
    }
    super.paint(context, offset);
  }
}

/// Joins two pieces of [ClearGlass] while one grows out of the other.
///
/// They sit in different layers, so neither can draw both. Each draws the same
/// joined outline instead, and shows only its own side of the line where the
/// larger one begins.
class GlassBud {
  RenderBox? _stem;
  RenderBox? _bud;

  /// How far the two reach for each other, in points. 0 once they are apart.
  double reach = 0;

  /// The same, while a finger pulls the bud back toward the stem.
  double pull = 0;

  double get _joined => math.max(reach, pull);
}

/// One of [ClearGlass.drops]: a circle, or longer than it is tall.
mixin GlassDropBox on RenderBox {
  /// How far it is pulled out of place, 0 to 1. Drops only run together while
  /// one of them is.
  double stretch = 0;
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
