import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/widgets/shared/capsule_shadow.dart';

import '../widgets/glass_disc.dart';
import '../widgets/glass_group.dart';
import '../widgets/jelly.dart';
import 'app_theme.dart';
import 'glass_nav_theme.dart';

/// The app's buttons: the glass of the calendar's "Add record" button, told
/// apart by the colour of their words.
///
/// Blue words mean the main thing to do, plain words (white in dark mode)
/// anything else, and red words something that cannot be undone. The glass is
/// the same for all three.
///
/// [AppTheme] gives this to every button. Call it directly only to say that a
/// button is [destructive], or that its words carry another meaning ([words]).
///
/// The website keeps its own filled buttons.
abstract final class GlassButtons {
  static const bool enabled = !kIsWeb;

  /// The blue of a main button's words, as on "Add record".
  static Color main(Brightness brightness) =>
      GlassNavTheme.selectedIcon(brightness);

  /// Blue for the words of a chosen option, whose pane is lighter than a
  /// button's in dark mode.
  static Color accent(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF8FB4FF)
      : GlassNavTheme.selectedLabel(brightness);

  static Color plain(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xEBFFFFFF)
      : const Color(0xFF23262B);

  static Color danger(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFFFF9A92)
      : const Color(0xFFB91C1C);

  /// For the words that mark a lecture present, absent ([danger]) or not
  /// updated: the status colours, readable on glass, pressed in or not.
  static Color good(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF86D993)
      : const Color(0xFF166534);

  static Color caution(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFFF2BE62)
      : const Color(0xFF8F4A06);

  /// What a spinner is drawn in inside a main button.
  static Color spinner(BuildContext context) =>
      enabled ? main(Theme.of(context).brightness) : Colors.white;

  /// The look of a button whose words are [ink]. The size, padding and text
  /// style are the button's own. One that is an icon alone sits on a [disc] this
  /// wide, in place of a capsule, and [radius] is for one that is a tile.
  /// [chosen] is for the one picked of several.
  static ButtonStyle style(
    Brightness brightness, {
    required Color ink,
    EdgeInsetsGeometry? padding,
    Size? minimumSize,
    Size? fixedSize,
    TextStyle? textStyle,
    double? disc,
    double? radius,
    bool chosen = false,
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
      shape: const WidgetStatePropertyAll(_OpenStadium()),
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
        disc: disc,
        radius: radius,
        chosen: chosen,
        child: child,
      ),
    );
  }

  /// A button beside other things in a row: the same glass, no taller than a
  /// line of text needs. Side by side, put them in a [GlassGroup].
  ///
  /// [chosen] presses it in, for the one picked of several. The colour of what
  /// it means goes in [ink], never in the glass.
  static ButtonStyle small(
    Brightness brightness, {
    Color? ink,
    bool chosen = false,
    double height = 36,
    double minWidth = 0,
    double sides = 14,
    double fontSize = 13,
    double? radius,
  }) => style(
    brightness,
    ink: ink ?? (chosen ? accent(brightness) : plain(brightness)),
    padding: EdgeInsets.symmetric(horizontal: sides, vertical: 6),
    minimumSize: Size(minWidth, height),
    textStyle: TextStyle(
      fontFamily: AppTheme.fontFamily,
      fontSize: fontSize,
      height: 1.2,
      fontWeight: FontWeight.w700,
    ),
    radius: radius,
    chosen: chosen,
  ).copyWith(
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.standard,
    iconSize: WidgetStatePropertyAll(fontSize + 4),
  );

  /// An icon in a round piece of the same glass. It gives like the back arrow
  /// and the dashboard's actions, whose glass it is made to look like.
  static ButtonStyle icon(Brightness brightness, {double size = 40}) => style(
    brightness,
    ink: plain(brightness),
    padding: EdgeInsets.all(size / 5),
    minimumSize: Size.square(size),
    disc: size,
  );

  /// For a button that is words alone: no glass, but it gives the same.
  static ButtonStyle wordsOnly(ButtonStyle style) => enabled
      ? style.copyWith(
          shape: const WidgetStatePropertyAll(_OpenStadium()),
          // The words answer a touch by themselves. The rest is for a keyboard.
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.pressed)
                ? Colors.transparent
                : style.overlayColor?.resolve(states),
          ),
          backgroundBuilder: (context, states, child) => Jelly(
            enabled: !states.contains(WidgetState.disabled),
            child: child ?? const SizedBox.shrink(),
          ),
        )
      : style;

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

  /// Painted glass, for where it lies on one flat colour. "Add record" floats
  /// over a page that scrolls behind it, and bends that with a shader. Here
  /// there is nothing to bend, and the same sums come down to a single
  /// see-through fill: `navGlassOver` with [GlassNavTheme.actionTint] on top.
  static Color fill(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xA91F1F20)
      : const Color(0xCFFBFBFB);

  /// All of the painted glass of a button.
  static GlassLook look(
    Brightness brightness, {
    bool enabled = true,
    bool chosen = false,
    Color? focusRing,
  }) => GlassLook(
    fill: !enabled
        ? Color(brightness == Brightness.dark ? 0x0DFFFFFF : 0xFFF4F5F7)
        : chosen
        ? choiceFill(brightness, selected: true)
        : fill(brightness),
    edge: focusRing ?? edge(brightness),
    edgeWidth: focusRing == null ? 1 : 2,
    // A chosen one lies in the page, and dark mode draws no shadows.
    shadow: Color(
      brightness == Brightness.dark || chosen || !enabled
          ? 0x00000000
          : 0x1C000000,
    ),
  );

  /// What lifts glass off a light page. Closer and softer than under the nav bar,
  /// which floats higher. Dark mode draws none.
  static CustomPainter? shadow(Brightness brightness) =>
      brightness == Brightness.dark
      ? null
      : const CapsuleShadowPainter(
          color: Color(0x1C000000),
          blurRadius: 14,
          offset: Offset(0, 4),
        );

  /// The one line around a piece of glass.
  static Color edge(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0x29FFFFFF)
      : const Color(0x1A1B2333);
}

/// A capsule that does not cut off what is drawn past its edge.
///
/// Flutter clips a button with a background of its own to the button's shape,
/// and offers no way out in a [ButtonStyle]. The glass has a shadow, and
/// stretches past the button.
class _OpenStadium extends StadiumBorder {
  const _OpenStadium({super.side});

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRect(rect.inflate(48));

  @override
  _OpenStadium copyWith({BorderSide? side}) =>
      _OpenStadium(side: side ?? this.side);

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is _OpenStadium ? this : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is _OpenStadium ? b : super.lerpTo(b, t);
}

/// The glass under a button's words, or under its icon.
class _GlassFace extends StatelessWidget {
  const _GlassFace({
    required this.states,
    required this.dark,
    required this.ink,
    required this.disc,
    required this.radius,
    required this.chosen,
    required this.child,
  });

  final Set<WidgetState> states;
  final bool dark;
  final Color ink;
  final double? disc;
  final double? radius;
  final bool chosen;
  final Widget? child;

  bool get _off => states.contains(WidgetState.disabled);

  @override
  Widget build(BuildContext context) => Jelly(
    round: disc != null,
    enabled: !_off,
    // On its own, a disc is clear glass like the back arrow's. Among others it is
    // cut from the same glass as they are, so that it matches the ones with words
    // and can run together with the ones without.
    glass: disc != null && GlassGroup.maybeOf(context) == null
        ? GlassDisc(
            size: disc!,
            enabled: !_off,
            focusRing: states.contains(WidgetState.focused) ? ink : null,
          )
        : Center(
            child: ConstrainedBox(
              constraints: disc == null
                  ? const BoxConstraints.expand()
                  : BoxConstraints.loose(Size.square(disc!)),
              child: GlassPane(
                radius: radius,
                look: GlassButtons.look(
                  dark ? Brightness.dark : Brightness.light,
                  enabled: !_off,
                  chosen: chosen,
                  focusRing: states.contains(WidgetState.focused) ? ink : null,
                ),
              ),
            ),
          ),
    child: child ?? const SizedBox.shrink(),
  );
}
