import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'app_dimens.dart';
import 'app_motion.dart';
import 'app_theme.dart';
import 'glass_nav_theme.dart';

/// The app's buttons: clear glass, told apart by the colour of their words.
///
/// Blue words mean the main thing to do, plain words anything else, and red
/// words something that cannot be undone. The glass is the same for all three,
/// with one thin edge and nothing else on it.
///
/// [AppTheme] gives this to every button. Call it directly only to say that a
/// button is [destructive], or that its words carry another meaning ([words]).
///
/// The website keeps its own filled buttons.
abstract final class GlassButtons {
  static const bool enabled = !kIsWeb;

  /// Blue for words on glass. In dark mode the brand blue is too dim on it.
  static Color accent(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF8FB4FF)
      : GlassNavTheme.selectedLabel(brightness);

  static Color plain(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xEBFFFFFF)
      : const Color(0xFF23262B);

  static Color danger(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFFFF9A92)
      : const Color(0xFFB91C1C);

  /// What a spinner is drawn in inside a main button.
  static Color spinner(BuildContext context) =>
      enabled ? accent(Theme.of(context).brightness) : Colors.white;

  /// The look of a button whose words are [ink]. The size, padding and text
  /// style are the button's own.
  static ButtonStyle style(
    Brightness brightness, {
    required Color ink,
    double? radius,
    EdgeInsetsGeometry? padding,
    Size? minimumSize,
    Size? fixedSize,
    TextStyle? textStyle,
  }) {
    final Color faded = ink.withValues(alpha: 0.38);
    final foreground = WidgetStateProperty.resolveWith<Color>(
      (states) => states.contains(WidgetState.disabled) ? faded : ink,
    );
    return ButtonStyle(
      foregroundColor: foreground,
      iconColor: foreground,
      // The glass is painted by the builder, so that it gives with the words
      // when it is pressed. These are what Material would draw instead.
      backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      side: const WidgetStatePropertyAll(BorderSide.none),
      shape: WidgetStatePropertyAll(
        radius == null
            ? const StadiumBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(radius),
              ),
      ),
      padding: padding == null ? null : WidgetStatePropertyAll(padding),
      minimumSize: minimumSize == null
          ? null
          : WidgetStatePropertyAll(minimumSize),
      fixedSize: fixedSize == null ? null : WidgetStatePropertyAll(fixedSize),
      textStyle: textStyle == null ? null : WidgetStatePropertyAll(textStyle),
      backgroundBuilder: (context, states, child) => _GlassFace(
        states: states,
        dark: brightness == Brightness.dark,
        ink: ink,
        radius: radius,
        child: child,
      ),
    );
  }

  /// For a button that deletes or replaces something.
  static ButtonStyle destructive(
    BuildContext context, {
    EdgeInsetsGeometry? padding,
  }) {
    final Brightness brightness = Theme.of(context).brightness;
    return words(context, danger(brightness), fill: Colors.red, padding: padding);
  }

  /// For a button whose words carry a meaning of their own, such as marking a
  /// day present. The website, which has no glass, fills the button with [fill].
  static ButtonStyle words(
    BuildContext context,
    Color ink, {
    required Color fill,
    EdgeInsetsGeometry? padding,
  }) => enabled
      ? style(Theme.of(context).brightness, ink: ink, padding: padding)
      : FilledButton.styleFrom(
          backgroundColor: fill,
          foregroundColor: Colors.white,
          padding: padding,
        );

  /// One of several choices side by side. The chosen one is a pressed-in pane
  /// with blue words, like the selected tab in the navbar.
  static Color choiceFill(Brightness brightness, {required bool selected}) =>
      switch ((brightness, selected)) {
        (Brightness.dark, true) => const Color(0x2EFFFFFF),
        (Brightness.dark, false) => const Color(0x0FFFFFFF),
        (Brightness.light, true) => const Color(0xFFE3E7EF),
        (Brightness.light, false) => const Color(0xFFF7F8FA),
      };

  static ShapeBorder choiceShape(Brightness brightness) =>
      RoundedRectangleBorder(
        borderRadius: AppDimens.brMd,
        side: BorderSide(color: edge(brightness)),
      );

  /// The one line around a piece of glass.
  static Color edge(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0x1FFFFFFF)
      : const Color(0x1A1B2333);
}

/// The glass under a button's words. It gives a little under the finger, words
/// and all.
class _GlassFace extends StatelessWidget {
  const _GlassFace({
    required this.states,
    required this.dark,
    required this.ink,
    required this.radius,
    required this.child,
  });

  final Set<WidgetState> states;
  final bool dark;
  final Color ink;
  final double? radius;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final bool off = states.contains(WidgetState.disabled);
    final bool pressed = states.contains(WidgetState.pressed);
    final bool focused = states.contains(WidgetState.focused);
    final bool lifted = pressed || states.contains(WidgetState.hovered);
    final Color fill = dark
        ? Color(
            off
                ? 0x0DFFFFFF
                : lifted
                ? 0x2BFFFFFF
                : 0x1CFFFFFF,
          )
        : Color(
            off
                ? 0xFFF4F5F7
                : lifted
                ? 0xFFEBEDF1
                : 0xFFF7F8FA,
          );
    final BorderSide side = focused
        ? BorderSide(color: ink, width: 2)
        : BorderSide(
            color: GlassButtons.edge(dark ? Brightness.dark : Brightness.light),
          );
    return AnimatedScale(
      scale: pressed ? 0.97 : 1,
      duration: AppMotion.duration(
        context,
        Duration(milliseconds: pressed ? 90 : 260),
      ),
      curve: pressed ? Curves.easeOut : AppMotion.settle,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.fast),
        decoration: ShapeDecoration(
          color: fill,
          shape: radius == null
              ? StadiumBorder(side: side)
              : RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radius!),
                  side: side,
                ),
        ),
        child: child,
      ),
    );
  }
}
