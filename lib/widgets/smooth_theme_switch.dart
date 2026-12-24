import 'package:flutter/material.dart';
import '../services/haptics.dart';
import '../theme/glass_surface.dart';
import 'theme_crossfade.dart';

/// A custom, ultra-smooth animated theme toggle switch with no inner icons.
///
/// Designed to animate its thumb sliding smoothly on the exact same 300ms
/// timeline as `ThemeCrossfade` using mask clipping, so both the thumb slide
/// and screen theme dissolve start and end together in 100% synchronization.
class SmoothThemeSwitch extends StatelessWidget {
  const SmoothThemeSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.crossfadeTheme = true,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  /// Dissolves the whole screen along with the thumb. Turn off for a setting
  /// that is not the theme, where nothing but the switch changes.
  final bool crossfadeTheme;

  void _handleTap(BuildContext context) {
    Haptics.selection();
    if (!crossfadeTheme) {
      onChanged(!value);
      return;
    }
    final renderBox = context.findRenderObject() as RenderBox?;
    Rect? maskRect;
    if (renderBox != null && renderBox.hasSize) {
      final origin = renderBox.localToGlobal(Offset.zero);
      maskRect = origin & renderBox.size;
    }

    final newValue = !value;
    final controller = ThemeCrossfade.maybeOf(context);
    if (controller != null) {
      controller.crossfade(
        () => onChanged(newValue),
        maskRect: maskRect,
        maskBorderRadius: BorderRadius.circular(20),
      );
    } else {
      onChanged(newValue);
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    toggled: value,
    child: GestureDetector(
      onTap: () => _handleTap(context),
      behavior: HitTestBehavior.opaque,
      child: LiquidSwitchTrack(value: value),
    ),
  );
}

/// A switch whose thumb is a drop of white glass: it draws out as it crosses
/// the track, and settles with a small overshoot.
class LiquidSwitchTrack extends StatelessWidget {
  const LiquidSwitchTrack({super.key, required this.value});

  final bool value;

  static const Size _size = Size(56, 30);
  static const double _gap = 3;
  static const double _rest = 30;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    final Color off = dark ? const Color(0xFF3A3B40) : const Color(0xFFD3D7DF);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeInOutCubic,
      builder: (context, t, _) {
        // Longest half way across, and exactly round-ended at either side.
        final double stretch = 4 * t * (1 - t);
        final double width = _rest + 9 * stretch;
        final double height = _size.height - 2 * _gap - 2 * stretch;
        final double travel = _size.width - 2 * _gap - width;
        return SizedBox.fromSize(
          size: _size,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: Color.lerp(off, theme.colorScheme.primary, t),
              shape: GlassBorder(
                borderRadius: const BorderRadius.all(Radius.circular(100)),
                brightness: Brightness.dark,
                rim: GlassRim.surface,
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: _gap + travel * t,
                  top: (_size.height - height) / 2,
                  width: width,
                  height: height,
                  child: const DecoratedBox(
                    decoration: ShapeDecoration(
                      shape: StadiumBorder(),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.white, Color(0xFFEDF1F8)],
                      ),
                      shadows: [
                        BoxShadow(
                          color: Color(0x33000000),
                          blurRadius: 5,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
