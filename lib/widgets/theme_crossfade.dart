import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../screens/web/web_platform.dart';
import '../screens/web/web_rendering.dart';

/// Crossfades the app theme using a snapshot of the outgoing frame.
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
    super.key,
  });

  final Widget child;

  /// How long the outgoing snapshot takes to dissolve. 300 ms provides a
  /// smooth crossfade.
  final Duration duration;

  /// Applied to the fade. Ease-in-out cubic so the dissolve accelerates smoothly
  /// off the old theme and decelerates onto the new one.
  final Curve curve;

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
  /// new theme.
  ///
  /// Optionally pass [maskRect] and [maskBorderRadius] to cut out a hole over
  /// interactive toggle widgets so they can animate live alongside the theme dissolve.
  ///
  /// In a browser the new theme opens as a circle from [origin], or fades in
  /// without one. Elsewhere [origin] is not used.
  Future<void> crossfade(
    VoidCallback applyThemeChange, {
    VoidCallback? onMidpoint,
    Rect? origin,
    Rect? maskRect,
    BorderRadius? maskBorderRadius,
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

  bool _transitioning = false;
  Future<void> Function()? _pendingTransition;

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
    _pendingTransition = null;
    _snapshot?.dispose();
    _snapshot = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (kIsWeb && state == AppLifecycleState.resumed) _repaintLiveView();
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
    Rect? origin,
    Rect? maskRect,
    BorderRadius? maskBorderRadius,
  }) async {
    if (kIsWeb) return _reveal(applyThemeChange, onMidpoint, origin);
    // A later choice supersedes a queued choice. Let the current fade finish
    // and paint before photographing the next outgoing theme.
    _pendingTransition = () => _animate(
      applyThemeChange,
      onMidpoint: onMidpoint,
      maskRect: maskRect,
      maskBorderRadius: maskBorderRadius,
    );
    if (_transitioning) return;
    _transitioning = true;
    try {
      while (mounted && _pendingTransition != null) {
        final next = _pendingTransition!;
        _pendingTransition = null;
        await next();
        if (mounted && _pendingTransition != null) {
          await WidgetsBinding.instance.endOfFrame;
        }
      }
    } finally {
      _transitioning = false;
    }
  }

  /// The browser photographs the page itself, at full sharpness and for free.
  /// Here a photograph has to be read back from the graphics card, which takes
  /// longer than the fade.
  Future<void> _reveal(
    VoidCallback applyThemeChange,
    VoidCallback? onMidpoint,
    Rect? origin,
  ) async {
    void apply() {
      applyThemeChange();
      onMidpoint?.call();
    }

    final shown = MediaQuery.disableAnimationsOf(context)
        ? null
        : revealWebTheme(origin, () => _draw(apply));
    shown == null ? apply() : await shown;
  }

  /// Completes once a frame with [change] in it is on the screen.
  static Future<void> _draw(VoidCallback change) async {
    final binding = WidgetsBinding.instance;
    final shown = Completer<void>();
    int? frame;
    void watch(List<ui.FrameTiming> timings) {
      if (frame case final frame? when timings.last.frameNumber >= frame) {
        if (!shown.isCompleted) shown.complete();
      }
    }

    // Reports can be held back a little; a browser that sends none must not
    // leave the page frozen.
    Future<void> atMost(int ms) =>
        Future<void>.delayed(Duration(milliseconds: ms));
    binding.addTimingsCallback(watch);
    try {
      change();
      binding.addPostFrameCallback(
        (_) => frame = binding.platformDispatcher.frameData.frameNumber,
      );
      await Future.any([binding.endOfFrame, atMost(1500)]);
      await Future.any([shown.future, atMost(150)]);
    } finally {
      binding.removeTimingsCallback(watch);
    }
  }

  Future<void> _animate(
    VoidCallback applyThemeChange, {
    VoidCallback? onMidpoint,
    Rect? maskRect,
    BorderRadius? maskBorderRadius,
  }) async {
    if (MediaQuery.disableAnimationsOf(context)) {
      applyThemeChange();
      onMidpoint?.call();
      return;
    }
    final boundary = _boundaryKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary ||
        !boundary.hasSize ||
        boundary.size.isEmpty) {
      applyThemeChange();
      onMidpoint?.call();
      return;
    }

    final duration = WebRendering.duration(context, widget.duration);
    final image = await _capture(boundary);
    if (!mounted) {
      image?.dispose();
      return;
    }
    if (image == null) {
      applyThemeChange();
      onMidpoint?.call();
      return;
    }
    setState(() {
      _snapshot = image;
      _maskRect = maskRect;
      _maskBorderRadius = maskBorderRadius;
    });
    try {
      applyThemeChange();
      onMidpoint?.call();
      // Paint the new palette and start the live icon transition before the
      // outgoing snapshot starts fading.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && identical(_snapshot, image)) {
        await _controller.animateTo(1, duration: duration).orCancel;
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

  Future<ui.Image?> _capture(RenderRepaintBoundary boundary) async {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    try {
      return await boundary.toImage(pixelRatio: ratio);
    } catch (_) {
      // A previous frame can still be settling when a new theme is requested.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !boundary.attached) return null;
      try {
        return await boundary.toImage(pixelRatio: ratio);
      } catch (_) {
        return null;
      }
    }
  }

  void _disposeSnapshot() {
    final old = _snapshot;
    setState(() {
      _snapshot = null;
      _maskRect = null;
      _maskBorderRadius = null;
    });
    old?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        RepaintBoundary(key: _boundaryKey, child: widget.child),
        if (_snapshot != null)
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
