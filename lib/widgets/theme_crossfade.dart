import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../screens/web/web_platform.dart';
import '../screens/web/web_rendering.dart';

/// Crossfades the app theme and supports a circular reveal for website toggles.
///
/// ## Why a snapshot crossfade and not `AnimatedTheme`
///
/// `MaterialApp` already wraps its child in an `AnimatedTheme`, so the
/// *standard* `ThemeData` colours lerp on their own. That is exactly why the
/// old toggle looked broken rather than merely unanimated: `ThemeData.lerp`
/// switches the discrete `brightness` field at the animation's midpoint, and a
/// large part of this app does not read the lerp-able colours at all — it
/// branches on `Theme.of(context).brightness` (the glass nav bar via
/// `GlassNavTheme.settings`, the `AppColors` theme extension, the per-screen
/// `isDark ? … : …` choices). Those all snap at t=0.5 while the scaffold
/// background eases, which is the flash: half the UI jumps a beat ahead of the
/// other half.
///
/// No per-property tween can unify that, because the two halves animate on
/// different mechanisms. Fading *pixels* can: we photograph the outgoing theme,
/// flip the real theme underneath instantly, and dissolve the photo away over a
/// single duration/curve. Everything under the photo — background, text, icons,
/// cards, the glass bar — is revealed on the same timeline, so nothing can lead
/// or lag. It is the strategy the `animated_theme_switcher` package uses,
/// implemented in-repo so it drives the app's existing `themeProvider` and
/// `MaterialApp.router` directly rather than bringing a second theme-owner.
///
/// ## Usage
///
/// Mount it once, inside `MaterialApp.builder`, wrapping `child`. Trigger a
/// themed change through [ThemeCrossfadeController.crossfade] instead of poking
/// the theme source directly:
///
/// ```dart
/// ThemeCrossfade.of(context).crossfade(
///   () => themeProvider.setThemeMode(ThemeMode.dark),
/// );
/// ```
///
/// The callback is what actually mutates the theme; the widget only sequences
/// the capture, the swap and the fade around it.
class ThemeCrossfade extends StatefulWidget {
  const ThemeCrossfade({
    required this.child,
    this.duration = const Duration(milliseconds: 300),
    this.curve = Curves.easeInOutCubic,
    this.radialReveal = kIsWeb,
    super.key,
  });

  final Widget child;

  /// How long the outgoing snapshot takes to dissolve. 300 ms provides a
  /// smooth crossfade.
  final Duration duration;

  /// Applied to the fade. Ease-in-out cubic so the dissolve accelerates smoothly
  /// off the old theme and decelerates onto the new one.
  final Curve curve;

  /// Enables a circular reveal when the caller supplies a trigger context.
  final bool radialReveal;

  /// The nearest controller above [context]. Throws if none is mounted.
  static ThemeCrossfadeController of(BuildContext context) {
    final state = context.findAncestorStateOfType<_ThemeCrossfadeState>();
    assert(
      state != null,
      'ThemeCrossfade.of() called with a context that has no ThemeCrossfade '
      'ancestor. Mount ThemeCrossfade inside MaterialApp.builder.',
    );
    return state!;
  }

  /// Safe accessor returning null if ThemeCrossfade is not mounted above [context].
  static ThemeCrossfadeController? maybeOf(BuildContext context) {
    return context.findAncestorStateOfType<_ThemeCrossfadeState>();
  }

  @override
  State<ThemeCrossfade> createState() => _ThemeCrossfadeState();
}

/// The surface [ThemeCrossfade.of] hands back — just the trigger, so callers
/// cannot reach into the widget's animation state.
abstract class ThemeCrossfadeController {
  /// Photographs the current UI, then runs [applyThemeChange] and reveals the
  /// new theme. Pass [triggerContext] to start a circular website reveal at
  /// the center of that control.
  ///
  /// Optionally pass [maskRect] and [maskBorderRadius] to cut out a hole over
  /// interactive toggle widgets so they can animate live alongside the theme dissolve.
  Future<void> crossfade(
    VoidCallback applyThemeChange, {
    VoidCallback? onMidpoint,
    Rect? maskRect,
    BorderRadius? maskBorderRadius,
    BuildContext? triggerContext,
  });
}

class _ThemeCrossfadeState extends State<ThemeCrossfade>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver
    implements ThemeCrossfadeController {
  /// Wraps the live child so [RenderRepaintBoundary.toImage] has an isolated
  /// layer to photograph.
  final GlobalKey _boundaryKey = GlobalKey();

  late final AnimationController _controller;
  VoidCallback? _stopWatchingWebView;

  /// The outgoing frame, held only for the length of one fade. Null at rest.
  ui.Image? _snapshot;
  Rect? _maskRect;
  BorderRadius? _maskBorderRadius;
  ({Offset center, double radius})? _revealStart;

  /// Guards against a second toggle landing mid-fade.
  bool _capturing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    WidgetsBinding.instance.addObserver(this);
    if (kIsWeb) {
      _stopWatchingWebView = watchWebViewRestored(_repaintLiveView);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopWatchingWebView?.call();
    _controller.dispose();
    _snapshot?.dispose();
    _snapshot = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.radialReveal) return;
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        if (_snapshot != null) {
          _controller.reset();
          _disposeSnapshot();
        }
      case AppLifecycleState.resumed:
        _repaintLiveView();
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _repaintLiveView() {
    final boundary = _boundaryKey.currentContext?.findRenderObject();
    if (boundary is RenderRepaintBoundary && boundary.attached) {
      boundary.markNeedsPaint();
      WidgetsBinding.instance.scheduleForcedFrame();
    }
  }

  @override
  Future<void> crossfade(
    VoidCallback applyThemeChange, {
    VoidCallback? onMidpoint,
    Rect? maskRect,
    BorderRadius? maskBorderRadius,
    BuildContext? triggerContext,
  }) async {
    if (WebRendering.lightweightOf(context)) {
      applyThemeChange();
      onMidpoint?.call();
      return;
    }
    if (widget.radialReveal && triggerContext != null) {
      await _reveal(applyThemeChange, onMidpoint, triggerContext);
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      applyThemeChange();
      onMidpoint?.call();
      return;
    }
    if (_capturing || _snapshot != null) {
      applyThemeChange();
      onMidpoint?.call();
      return;
    }
    _capturing = true;
    _maskRect = maskRect;
    _maskBorderRadius = maskBorderRadius;

    final ui.Image? image = await _capture();
    if (!mounted) {
      image?.dispose();
      _capturing = false;
      return;
    }

    if (image == null) {
      applyThemeChange();
      onMidpoint?.call();
      _capturing = false;
      return;
    }

    try {
      setState(() => _snapshot = image);
      applyThemeChange();
      onMidpoint?.call();

      await WidgetsBinding.instance.endOfFrame;
      if (mounted && identical(_snapshot, image)) {
        await _controller.forward(from: 0).orCancel;
      }
    } on TickerCanceled {
      // The animation was interrupted.
    } finally {
      _capturing = false;
      if (mounted && identical(_snapshot, image)) {
        _disposeSnapshot();
        _controller.reset();
      }
    }
  }

  Future<void> _reveal(
    VoidCallback applyThemeChange,
    VoidCallback? onMidpoint,
    BuildContext triggerContext,
  ) async {
    if (_snapshot != null) return;
    final boundary = _boundaryKey.currentContext?.findRenderObject();
    if (MediaQuery.disableAnimationsOf(context) ||
        boundary is! RenderRepaintBoundary ||
        !boundary.hasSize ||
        boundary.size.isEmpty) {
      applyThemeChange();
      onMidpoint?.call();
      return;
    }

    final trigger = triggerContext.findRenderObject();
    final start = trigger is RenderBox && trigger.hasSize
        ? (
            center: trigger.localToGlobal(
              trigger.size.center(Offset.zero),
              ancestor: boundary,
            ),
            radius: trigger.size.center(Offset.zero).distance + 1,
          )
        : (center: boundary.size.center(Offset.zero), radius: 22.0);
    final ui.Image image;
    try {
      image = boundary.toImageSync(pixelRatio: _webPixelRatio(boundary.size));
    } catch (_) {
      applyThemeChange();
      onMidpoint?.call();
      return;
    }

    setState(() {
      _snapshot = image;
      _revealStart = start;
    });
    try {
      applyThemeChange();
      onMidpoint?.call();
      // Paint the new palette and start the live icon transition before the
      // reveal starts travelling. The toggle is visible from the first frame.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && identical(_snapshot, image)) {
        await _controller
            .animateTo(1, duration: const Duration(milliseconds: 450))
            .orCancel;
      }
    } on TickerCanceled {
      // The screen was removed while the animation was running.
    } finally {
      if (mounted && identical(_snapshot, image)) {
        _disposeSnapshot();
        _controller.reset();
      }
    }
  }

  double _webPixelRatio(Size size) {
    // Cap the raster area on high-DPI desktop and mobile displays.
    return math.min(
      MediaQuery.devicePixelRatioOf(context),
      math.min(1.25, math.sqrt(1800000 / (size.width * size.height))),
    );
  }

  Future<ui.Image?> _capture() async {
    final context = _boundaryKey.currentContext;
    final object = context?.findRenderObject();
    if (object is! RenderRepaintBoundary ||
        !object.hasSize ||
        object.size.isEmpty) {
      return null;
    }
    final double pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context!) ?? 1;
    try {
      if (kIsWeb) {
        return object.toImageSync(pixelRatio: _webPixelRatio(object.size));
      }
      return await object.toImage(pixelRatio: pixelRatio);
    } catch (_) {
      return null;
    }
  }

  void _disposeSnapshot() {
    final old = _snapshot;
    setState(() {
      _snapshot = null;
      _maskRect = null;
      _maskBorderRadius = null;
      _revealStart = null;
    });
    old?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        RepaintBoundary(key: _boundaryKey, child: widget.child),
        if (_revealStart case final start?)
          Positioned.fill(
            child: AbsorbPointer(
              child: ClipPath(
                key: const ValueKey('web-theme-reveal'),
                clipper: _ThemeRevealClipper(
                  start.center,
                  start.radius,
                  _controller,
                ),
                child: RawImage(
                  image: _snapshot,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.low,
                ),
              ),
            ),
          )
        else if (_snapshot != null)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final double t = widget.curve.transform(_controller.value);
                  final rawImage = RawImage(
                    image: _snapshot,
                    fit: BoxFit.fill,
                    scale: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0,
                  );
                  final Widget imageWidget = _maskRect != null
                      ? ClipPath(
                          clipper: _HoleClipper(
                            _maskRect!,
                            _maskBorderRadius ?? BorderRadius.circular(20),
                          ),
                          child: rawImage,
                        )
                      : rawImage;

                  return Opacity(
                    opacity: (1 - t).clamp(0.0, 1.0),
                    child: imageWidget,
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _ThemeRevealClipper extends CustomClipper<Path> {
  _ThemeRevealClipper(this.origin, this.buttonRadius, this.animation)
    : super(reclip: animation);

  final Offset origin;
  final double buttonRadius;
  final Animation<double> animation;

  @override
  Path getClip(Size size) {
    final endRadius =
        1 +
        Offset(
          math.max(origin.dx.abs(), (size.width - origin.dx).abs()),
          math.max(origin.dy.abs(), (size.height - origin.dy).abs()),
        ).distance;
    final startRadius = math.min(buttonRadius, endRadius);
    final radius = ui.lerpDouble(
      startRadius,
      endRadius,
      Curves.easeInOutSine.transform(animation.value),
    )!;
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(Rect.fromCircle(center: origin, radius: radius));
  }

  @override
  bool shouldReclip(_ThemeRevealClipper oldClipper) =>
      oldClipper.origin != origin ||
      oldClipper.buttonRadius != buttonRadius ||
      oldClipper.animation != animation;
}

class _HoleClipper extends CustomClipper<Path> {
  _HoleClipper(this.rect, this.borderRadius);

  final Rect rect;
  final BorderRadius borderRadius;

  @override
  Path getClip(Size size) {
    final path = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRRect(borderRadius.toRRect(rect));
    path.fillType = PathFillType.evenOdd;
    return path;
  }

  @override
  bool shouldReclip(covariant _HoleClipper oldClipper) {
    return oldClipper.rect != rect || oldClipper.borderRadius != borderRadius;
  }
}
