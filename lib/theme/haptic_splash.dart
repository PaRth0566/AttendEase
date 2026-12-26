import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../services/haptics.dart';
import '../services/sounds.dart';

/// Gives every ink-based control in the app a haptic tap.
///
/// Material asks the theme's splash factory for a splash on touch-down and
/// confirms it only if the touch becomes a real tap — never on a scroll, a
/// cancelled press or a disabled button. That makes `confirm` the one place
/// that sees every button, tile, chip and card, so the haptic lives here
/// instead of in each `onPressed`. The splash itself is [_inner]'s, unchanged.
///
/// The main buttons, elevated and filled, are given one that is heard as well.
class HapticSplashFactory extends InteractiveInkFeatureFactory {
  const HapticSplashFactory(this._inner, {this.sound = false});

  final InteractiveInkFeatureFactory _inner;

  /// Whether the tap also plays [Sounds.tap].
  final bool sound;

  /// [theme] with its splash wrapped.
  static ThemeData applyTo(ThemeData theme) {
    final InteractiveInkFeatureFactory splash = theme.splashFactory;
    final themed = theme.copyWith(splashFactory: HapticSplashFactory(splash));
    // The website is silent, and its pages choose their own splash.
    if (kIsWeb) return themed;
    ButtonStyle heard(ButtonStyle? style) => (style ?? const ButtonStyle())
        .copyWith(splashFactory: HapticSplashFactory(splash, sound: true));
    return themed.copyWith(
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: heard(theme.elevatedButtonTheme.style),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: heard(theme.filledButtonTheme.style),
      ),
    );
  }

  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) {
    return _HapticSplash(
      _inner.create(
        controller: controller,
        referenceBox: referenceBox,
        position: position,
        color: color,
        textDirection: textDirection,
        containedInkWell: containedInkWell,
        rectCallback: rectCallback,
        borderRadius: borderRadius,
        customBorder: customBorder,
        radius: radius,
        onRemoved: onRemoved,
      ),
      sound: sound,
    );
  }
}

/// Forwards everything to [_splash], which is the one actually painted.
///
/// Never registered with the ink controller itself, so it has nothing to paint;
/// and [_splash] owns `onRemoved`, because it decides when it has faded out.
class _HapticSplash extends InteractiveInkFeature {
  _HapticSplash(this._splash, {required this.sound})
    : super(
        controller: _splash.controller,
        referenceBox: _splash.referenceBox,
        color: _splash.color,
        customBorder: _splash.customBorder,
      );

  final InteractiveInkFeature _splash;
  final bool sound;

  @override
  void confirm() {
    Haptics.tap();
    if (sound) Sounds.tap();
    _splash.confirm();
  }

  @override
  void cancel() => _splash.cancel();

  @override
  Color get color => _splash.color;

  @override
  set color(Color value) => _splash.color = value;

  @override
  ShapeBorder? get customBorder => _splash.customBorder;

  @override
  set customBorder(ShapeBorder? value) => _splash.customBorder = value;

  @override
  void dispose() {
    _splash.dispose();
    super.dispose();
  }

  @override
  void paintFeature(Canvas canvas, Matrix4 transform) {}
}
