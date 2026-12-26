// Inspired by expo-progressive-blur by rit3zh:
// https://github.com/rit3zh/expo-progressive-blur
//
// That project is published without a license, so none of its code is used here.
// The look is recreated from scratch, and by other means: it masks one even
// blur with a gradient, where this one changes the blur itself.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// How a [ProgressiveBlur] is drawn.
enum ProgressiveBlurMode {
  /// The shader where the device has one, [layers] everywhere else.
  auto,

  /// A blur worked out afresh for every row of pixels.
  shader,

  /// A few even blurs, each fading into the next.
  layers,
}

/// Blurs what is behind it: fully at the top, fading to nothing at the bottom,
/// with no line where it ends.
///
/// It fills the space it is given and never takes a touch. Put whatever has to
/// stay sharp, such as a title, above it in a [Stack].
class ProgressiveBlur extends StatefulWidget {
  const ProgressiveBlur({
    super.key,
    this.sigma = 15,
    this.solidUntil = 0.5,
    this.saturation = 1,
    this.tint,
    this.tintSolidUntil,
    this.tintTop = 1,
    this.tintBottom = 0,
    this.strength = 1,
    this.mode = ProgressiveBlurMode.auto,
  }) : assert(sigma >= 0),
       assert(solidUntil >= 0 && solidUntil < 1),
       assert(strength >= 0 && strength <= 1);

  /// The blur at the top.
  final double sigma;

  /// How far down the blur holds before it starts to fade, as a share of the
  /// height.
  final double solidUntil;

  /// How much richer the colours behind get at the top. Blurring mixes them
  /// toward grey; a little over 1 makes up for it.
  final double saturation;

  /// Laid over the blur and faded with it, to keep text on top readable.
  final Color? tint;

  /// How far down the tint holds. The same as [solidUntil] if left out. Further
  /// lets the blur ease off early and still leaves text something to stand on.
  final double? tintSolidUntil;

  /// The opacity of [tint] at the top.
  final double tintTop;

  /// The opacity of [tint] at the bottom. Above 0, the bottom edge shows.
  final double tintBottom;

  /// Fades the whole effect in, 0 to 1. Drive it from a scroll position.
  final double strength;

  final ProgressiveBlurMode mode;

  /// Blurs stacked when there is no shader, each twice as strong as the last.
  static const int layerCount = 5;

  /// Whether this device can run the shader.
  static bool get isShaderSupported =>
      debugShaderSupported ?? (!kIsWeb && ui.ImageFilter.isShaderFilterSupported);

  /// Stands in for the device's answer in tests, which run without shaders.
  @visibleForTesting
  static bool? debugShaderSupported;

  /// Loads the shader ahead of the first time it is needed. Until it is ready,
  /// and if it never is, the layers are drawn instead.
  static Future<void> warmUp() => _program ??= _load();

  static Future<void>? _program;
  static final ValueNotifier<ui.FragmentProgram?> _loaded = ValueNotifier(null);

  static Future<void> _load() async {
    if (!isShaderSupported) return;
    try {
      _loaded.value = await ui.FragmentProgram.fromAsset(
        'shaders/progressive_blur.frag',
      );
    } catch (error) {
      debugPrint('Progressive blur shader unavailable: $error');
    }
  }

  /// How much of the tint is left at [down], from 0 at the top to 1 at the
  /// bottom. It leaves and arrives flat, so neither end shows. The shader has
  /// the same curve.
  static double falloff(double down, double solidUntil) {
    final double t = ((down - solidUntil) / (1 - solidUntil)).clamp(0.0, 1.0);
    return 1 - t * t * t * (t * (t * 6 - 15) + 10);
  }

  /// How much of the blur is left at [down].
  ///
  /// The eye goes by how many times stronger one blur is than another: 12 to 6
  /// looks like the same step as 2 to 1. Faded evenly, the page would snap into
  /// focus along a line near the bottom. This halves the blur at a steady pace
  /// instead. The shader has the same curve.
  static double blurFalloff(double down, double solidUntil) {
    final double t = ((down - solidUntil) / (1 - solidUntil)).clamp(0.0, 1.0);
    final double end = math.exp(-_blurDecay);
    return (math.exp(-_blurDecay * t) - end) / (1 - end);
  }

  static const double _blurDecay = 4;

  /// [color] going from the opacity [top] to [bottom] along the same curve as
  /// the blur, for a tint that ends without a line.
  static LinearGradient fade(
    Color color, {
    required double solidUntil,
    required double top,
    double bottom = 0,
  }) {
    // Enough stops that the straight lines between them read as one curve.
    const int steps = 16;
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        color.withValues(alpha: top),
        for (var i = 0; i <= steps; i++)
          color.withValues(
            alpha: ui.lerpDouble(bottom, top, falloff(i / steps, 0))!,
          ),
      ],
      stops: [
        0,
        for (var i = 0; i <= steps; i++)
          solidUntil + (1 - solidUntil) * i / steps,
      ],
    );
  }

  @override
  State<ProgressiveBlur> createState() => _ProgressiveBlurState();
}

class _ProgressiveBlurState extends State<ProgressiveBlur> {
  /// One look at the page behind, shared by all the layers.
  final BackdropKey _backdrop = BackdropKey();
  Animation<double>? _route;

  @override
  void initState() {
    super.initState();
    ProgressiveBlur._loaded.addListener(_rebuild);
    unawaited(ProgressiveBlur.warmUp());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Animation<double>? route = ModalRoute.of(context)?.animation;
    if (route == _route) return;
    _route?.removeStatusListener(_onRouteStatus);
    _route = route?..addStatusListener(_onRouteStatus);
  }

  @override
  void dispose() {
    ProgressiveBlur._loaded.removeListener(_rebuild);
    _route?.removeStatusListener(_onRouteStatus);
    super.dispose();
  }

  void _onRouteStatus(AnimationStatus status) => _rebuild();

  void _rebuild() {
    // With nothing drawn, there is nothing to change.
    if (widget.strength > 0) setState(() {});
  }

  /// The shader to draw with, or null for the layers.
  ui.FragmentProgram? get _shader {
    if (widget.mode == ProgressiveBlurMode.layers ||
        !ProgressiveBlur.isShaderSupported) {
      return null;
    }
    // The shader works in screen pixels, and is not told when a page transition
    // moves or scales the page. The layers follow by themselves.
    final bool still = _route?.isCompleted ?? true;
    return still || widget.mode == ProgressiveBlurMode.shader
        ? ProgressiveBlur._loaded.value
        : null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.strength == 0) return const SizedBox.expand();
    final double sigma = widget.sigma * widget.strength;
    final double pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final ui.FragmentProgram? shader = _shader;
    return IgnorePointer(
      child: shader == null
          ? _layers(sigma)
          : ClipRect(
              child: _ShaderBlur(
                program: shader,
                sigma: sigma,
                solidUntil: widget.solidUntil,
                saturation: ui.lerpDouble(
                  1,
                  widget.saturation,
                  widget.strength,
                )!,
                pixelRatio: pixelRatio,
                tint: (
                  color: widget.tint ?? const Color(0x00000000),
                  solidUntil: widget.tintSolidUntil ?? widget.solidUntil,
                  top: widget.tint == null
                      ? 0
                      : widget.tintTop * widget.strength,
                  bottom: widget.tint == null
                      ? 0
                      : widget.tintBottom * widget.strength,
                ),
                child: const SizedBox.expand(),
              ),
            ),
    );
  }

  /// From the faintest blur, which reaches lowest, to the strongest at the top.
  /// Each fades into the one before it, so there is no edge between them.
  Widget _layers(double sigma) => Stack(
    children: [
      for (var i = 0; i < ProgressiveBlur.layerCount; i++)
        Positioned.fill(
          child: ClipRect(
            child: BackdropFilter(
              backdropGroupKey: _backdrop,
              filter: ui.ImageFilter.compose(
                inner: ui.ImageFilter.blur(
                  sigmaX: sigma * _BlurFade.level(i),
                  sigmaY: sigma * _BlurFade.level(i),
                  tileMode: TileMode.mirror,
                ),
                outer: _saturate(
                  1 +
                      (widget.saturation - 1) *
                          widget.strength *
                          _BlurFade.level(i),
                ),
              ),
              child: CustomPaint(
                painter: _BlurFade(i, widget.solidUntil),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      Positioned.fill(child: _tint()),
    ],
  );

  static ColorFilter _saturate(double by) {
    // How bright each colour looks, so that only its richness changes.
    const double r = 0.2126, g = 0.7152, b = 0.0722;
    final double grey = 1 - by;
    return ColorFilter.matrix([
      r * grey + by, g * grey, b * grey, 0, 0, //
      r * grey, g * grey + by, b * grey, 0, 0, //
      r * grey, g * grey, b * grey + by, 0, 0, //
      0, 0, 0, 1, 0,
    ]);
  }

  Widget _tint() {
    final Color? tint = widget.tint;
    if (tint == null) return const SizedBox.expand();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: ProgressiveBlur.fade(
          tint,
          solidUntil: widget.tintSolidUntil ?? widget.solidUntil,
          top: widget.tintTop * widget.strength,
          bottom: widget.tintBottom * widget.strength,
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// Rubs out the part of a blurred layer that is stronger than the blur should
/// be there. It paints inside the layer, so what it takes away is the blur, and
/// the page shows through.
class _BlurFade extends CustomPainter {
  const _BlurFade(this.layer, this.solidUntil);

  final int layer;
  final double solidUntil;

  /// The strength of [layer], as a share of the strongest.
  static double level(int layer) => layer < 0
      ? 0
      : 1 / (1 << (ProgressiveBlur.layerCount - 1 - layer));

  @override
  void paint(Canvas canvas, Size size) {
    const int steps = 32;
    final double weaker = level(layer - 1);
    final double own = level(layer);
    double opacity(double t) =>
        ((ProgressiveBlur.blurFalloff(t, 0) - weaker) / (own - weaker)).clamp(
          0.0,
          1.0,
        );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(
          Offset(0, size.height * solidUntil),
          Offset(0, size.height),
          [
            for (var i = 0; i <= steps; i++)
              Color.fromRGBO(0, 0, 0, opacity(i / steps)),
          ],
          [for (var i = 0; i <= steps; i++) i / steps],
        ),
    );
  }

  @override
  bool shouldRepaint(_BlurFade old) =>
      old.layer != layer || old.solidUntil != solidUntil;
}

/// What the shader lays over the blur, and how it fades.
typedef _Tint = ({Color color, double solidUntil, double top, double bottom});

class _ShaderBlur extends SingleChildRenderObjectWidget {
  const _ShaderBlur({
    required this.program,
    required this.sigma,
    required this.solidUntil,
    required this.saturation,
    required this.pixelRatio,
    required this.tint,
    super.child,
  });

  final ui.FragmentProgram program;
  final double sigma;
  final double solidUntil;
  final double saturation;
  final double pixelRatio;
  final _Tint tint;

  @override
  _RenderShaderBlur createRenderObject(BuildContext context) =>
      _RenderShaderBlur(
        program,
        sigma,
        solidUntil,
        saturation,
        pixelRatio,
        tint,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderShaderBlur renderObject) =>
      renderObject.update(sigma, solidUntil, saturation, pixelRatio, tint);
}

class _RenderShaderBlur extends RenderProxyBox {
  _RenderShaderBlur(
    ui.FragmentProgram program,
    this._sigma,
    this._solidUntil,
    this._saturation,
    this._pixelRatio,
    this._tint,
  ) : _across = program.fragmentShader(),
      _down = program.fragmentShader();

  final ui.FragmentShader _across;
  final ui.FragmentShader _down;
  double _sigma;
  double _solidUntil;
  double _saturation;
  double _pixelRatio;
  _Tint _tint;

  void update(
    double sigma,
    double solidUntil,
    double saturation,
    double pixelRatio,
    _Tint tint,
  ) {
    if (sigma == _sigma &&
        solidUntil == _solidUntil &&
        saturation == _saturation &&
        pixelRatio == _pixelRatio &&
        tint == _tint) {
      return;
    }
    _sigma = sigma;
    _solidUntil = solidUntil;
    _saturation = saturation;
    _pixelRatio = pixelRatio;
    _tint = tint;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final double top = localToGlobal(Offset.zero).dy * _pixelRatio;
    ui.ImageFilter pass(
      ui.FragmentShader shader,
      double x,
      double y,
      double saturation,
      double tint,
    ) {
      // 0 and 1 are the size of the page behind, which the engine fills in.
      shader
        ..setFloat(2, x)
        ..setFloat(3, y)
        ..setFloat(4, top)
        ..setFloat(5, size.height * _pixelRatio)
        ..setFloat(6, _sigma * _pixelRatio)
        ..setFloat(7, _solidUntil)
        ..setFloat(8, saturation)
        ..setFloat(9, _tint.color.r)
        ..setFloat(10, _tint.color.g)
        ..setFloat(11, _tint.color.b)
        ..setFloat(12, _tint.top * tint)
        ..setFloat(13, _tint.solidUntil)
        ..setFloat(14, _tint.bottom * tint);
      return ui.ImageFilter.shader(shader);
    }

    final BackdropFilterLayer blur =
        (layer as BackdropFilterLayer?) ?? BackdropFilterLayer();
    blur.filter = ui.ImageFilter.compose(
      // Once is enough for the colours.
      inner: pass(_across, 1, 0, 1, 0),
      outer: pass(_down, 0, 1, _saturation, 1),
    );
    context.pushLayer(blur, super.paint, offset);
    layer = blur;
  }

  @override
  void dispose() {
    _across.dispose();
    _down.dispose();
    super.dispose();
  }
}
