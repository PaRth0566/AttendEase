import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../widgets/clear_glass.dart';
import 'app_dimens.dart';
import 'app_theme.dart';

/// Glass material and content colours for the bottom navigation bar.
///
/// ## The idea: everything is glass, contrast comes from the ink
///
/// The bar and the selected tab's pill are both genuinely translucent — the
/// pill is a brighter lens sitting on the bar's glass, not a solid fill. That
/// keeps the material honest, but it means nothing guarantees the selected
/// icon a background, so the brand blue is tuned per theme instead: at full
/// strength it measures ~4.1:1 on dark glass, under the 4.5:1 minimum.
///
/// Kept out of the widget so those contrast relationships can be asserted in
/// tests — with a translucent surface, "pick a theme colour and hope" is how
/// you end up with an unreadable bar.
class GlassNavTheme {
  GlassNavTheme._();

  // ── Proportions ───────────────────────────────────────────
  /// Bar height, matching the iOS 26 tab bar.
  static const double barHeight = 62;
  static const double barRadius = barHeight / 2;

  /// Inset from the screen edges. Wider than the default 20 so the bar reads
  /// as a deliberate floating object rather than a full-width toolbar.
  static const double horizontalInset = 32;
  static const double verticalInset = 14;

  /// Roomier than the 22 the Material icons sat at. The nav icons are now
  /// hand-drawn (see `widgets/animated_nav_icons.dart`) and the calendar's is a
  /// twelve-dot grid on a 2.25-unit pitch in a 24-unit box; at 22px those dots
  /// land 2.06px apart with a 1.75px diameter and read as a smudge rather than
  /// as days.
  static const double iconSize = 26;
  static const double labelSize = 11;

  // ── Floating action pill ──────────────────────────────────
  /// Height of a floating action button that wants to read as part of the bar
  /// (the calendar's "Add record"). Deliberately shorter than [barHeight]: at
  /// equal height it stops looking like a companion to the bar and starts
  /// looking like a second, broken-off bar.
  static const double actionHeight = 46;
  static const double actionRadius = actionHeight / 2;

  /// Gap between the action pill's trailing edge and the screen, matched to
  /// [horizontalInset] so the pill and the bar share a right edge. Scaffold's
  /// own FAB margin is 16, so callers make up the difference.
  static const double actionInset = horizontalInset;

  /// Vertical gap between the pill and the bar's glass, deliberately the same
  /// [verticalInset] the bar itself floats off the screen edge by — the pill
  /// stands off the bar exactly as far as the bar stands off the screen.
  ///
  /// Left to itself, Scaffold clears its FAB by `max(16, viewPadding.bottom)`
  /// *on top of* the bar's own inset, which on a gesture-nav device stacked up
  /// to roughly 60px of dead air. Callers subtract that margin back out.
  static const double actionGap = verticalInset;

  /// The nav labels are legible as a caption under an icon but too quiet for a
  /// primary action.
  static const double actionLabelSize = 14;

  /// Bottom margin a floating `SnackBar` needs on a screen that also floats an
  /// action pill (the calendar's "Add record").
  ///
  /// Measured from Scaffold's *own* bottom clearance, not from the screen edge —
  /// which is the whole subtlety. `ScaffoldMessenger` presents a SnackBar in the
  /// **root** Scaffold of a nested set, and that Scaffold already subtracts its
  /// `bottomNavigationBar`'s full height (`2 * verticalInset + barHeight`) plus
  /// the system inset before positioning a floating bar. So the nav bar is
  /// covered for free, and a margin that added it back would push the bar a bar
  /// height and a half up the screen.
  ///
  /// What is *not* covered is the action pill: it is the inner Scaffold's
  /// floating action button, invisible to the root Scaffold's layout. The pill's
  /// bottom edge lands exactly on the nav bar's reserved region — it stands
  /// [actionGap] off the bar's glass, and the region extends [verticalInset]
  /// above that glass, and the two are equal by construction — so clearing the
  /// pill costs exactly its own height, plus a gap to sit in.
  static const double snackBarPillClearance =
      actionHeight + AppDimens.space12;

  /// The glass this device draws. Only `premium` bends the page at the edge of
  /// the glass; the rest frost it. See `DeviceGlassScope`.
  static GlassQuality qualityOf(BuildContext context) {
    final GlassQuality quality =
        GlassAdaptiveScopeData.maybeOf(context)?.effectiveQuality ??
        GlassQuality.premium;
    final bool canBend = !kIsWeb && ui.ImageFilter.isShaderFilterSupported;
    return quality == GlassQuality.premium && !canBend
        ? GlassQuality.standard
        : quality;
  }

  /// Whether this device gets [ClearGlass]: the nav bar, and the buttons that
  /// have to match it.
  static bool isClear(BuildContext context) =>
      qualityOf(context) == GlassQuality.premium && ClearGlass.isReady;

  /// The material for the glass this device draws.
  static LiquidGlassSettings materialOf(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    return qualityOf(context) == GlassQuality.premium
        ? lens(brightness)
        : settings(brightness);
  }

  /// Clear glass, in the manner of the iOS 26 tab bar.
  ///
  /// The page has to stay recognisable through it, or there is nothing to see
  /// bending at the edge — so the blur only softens text enough to keep it from
  /// competing with the labels, and the tint only holds their contrast.
  static LiquidGlassSettings lens(Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    return LiquidGlassSettings(
      thickness: 20,
      blur: 6,
      saturation: 1.25,
      glassColor: isDark
          // A body of its own on a black page, and deep enough that the pale
          // labels hold over a bright card. Neutral, because the shader keeps
          // the page's own brightness under a tint that has colour.
          ? const Color(0xFF4B4C4F).withValues(alpha: 0.7)
          : Colors.white.withValues(alpha: 0.36),
      whitenStrength: isDark ? 0.02 : 0.28,
      whitenGated: false,
      shadow: const [],
      optics: LensOptics(
        bend: 11,
        dispersion: 0.3,
        rim: isDark ? 0.5 : 0.95,
        rimWidth: 1,
        iridescence: 0.12,
        shade: isDark ? 0.12 : 0.05,
        bounce: isDark ? 0.10 : 0.2,
      ),
    );
  }

  /// Glass has no body of its own on a white page. This is what lifts it off.
  /// It is drawn by `CapsuleShadowPainter`, so the materials carry no shadow of
  /// their own. Dark mode draws none.
  static const Color shadow = Color(0x29000000);

  /// The material for a pill floating over the page. The simplest glass blurs
  /// the bar but not its smaller pieces, so there the tint has to hide the text
  /// underneath.
  static LiquidGlassSettings actionMaterialOf(BuildContext context) {
    final LiquidGlassSettings material = materialOf(context);
    return qualityOf(context) == GlassQuality.minimal
        ? material.copyWith(
            glassColor: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xF72E2F32)
                : const Color(0xF5FFFFFF),
          )
        : material;
  }

  /// Laid over the clear glass of the nav bar and of the pill floating above it.
  /// The page scrolls right behind their labels, and the bare glass lets its
  /// text compete.
  static Color actionTint(Brightness brightness) =>
      brightness == Brightness.dark
      ? const Color(0x99101114)
      : const Color(0x99FFFFFF);

  /// The selected tab's pill while it is lifted: a clear bubble over the bar,
  /// with a bright edge that parts the light into colours.
  static LiquidGlassSettings lifted(Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    return LiquidGlassSettings(
      thickness: 13,
      blur: 0,
      saturation: 1.1,
      glassColor: isDark ? const Color(0x0FFFFFFF) : const Color(0x2EFFFFFF),
      shadow: [
        BoxShadow(
          color: isDark ? const Color(0x52000000) : const Color(0x26000000),
          blurRadius: 18,
          offset: const Offset(0, 4),
        ),
      ],
      optics: LensOptics(
        bend: 6,
        dispersion: isDark ? 0.42 : 0.28,
        rim: 1,
        rimWidth: 1.3,
        iridescence: isDark ? 0.24 : 0.2,
        shade: isDark ? 0.18 : 0.2,
        bounce: 0.16,
      ),
    );
  }

  /// The frosted material, for devices that cannot draw the [lens] — thin and
  /// genuinely translucent.
  ///
  /// High blur with *low* tint is what real frosted glass looks like. The
  /// earlier version had that backwards (heavy tint, low blur), which is why
  /// page content stayed legible through the bar while the bar itself went
  /// murky. Blur removes the interference; tint only needs to hint at a
  /// surface.
  ///
  /// `saturation` is held at exactly 1.0 because the package's 1.5 default
  /// over-saturates the refracted backdrop into a colour cast. It used to sit
  /// at 1.05, which is small but points the wrong way: whatever colour leaks
  /// through the veil gets amplified rather than damped.
  static LiquidGlassSettings settings(Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    return LiquidGlassSettings(
      thickness: 20,
      blur: 20,
      refractiveIndex: 1.4,
      saturation: 1.0,
      lightIntensity: 0.5,
      glassColor: isDark
          ? const Color(0xFF4B4C4F).withValues(alpha: 0.5)
          // Light mode carries more tint than dark. Dark glass gets its edge for
          // free — anything lighter than the page reads as a surface — but on a
          // white page a 0.22 white veil is indistinguishable from the
          // background, so the bar had no visible body and the tab content
          // floated loose on the page. 0.36 is enough to seat it without
          // turning the glass opaque — and 0.30 is the ceiling the "glass stays
          // glass" test holds both themes to, so this sits right on it.
          : Colors.white.withValues(alpha: 0.30),
      // iOS 26's "legibility veil", ungated in both themes.
      //
      // Light mode used to gate it, on the theory that lifting only bright
      // pixels keeps dark text crisp underneath. The flaw is what the gate
      // does to *mid-tone* colour: a saturated green card is not bright, so it
      // failed the gate, went unveiled, and printed straight through the bar
      // while the white areas beside it got the full 0.45 lift. That is the
      // uneven colour wash at the bar's ends — the veil was strongest exactly
      // where there was nothing to hide.
      //
      // Ungated frosts every pixel by the same amount, so a colour cast can no
      // longer survive in patches. Strength comes down to 0.28 to pay for it:
      // an even veil counts everywhere, where the gated one only ever landed
      // on part of the bar, so matching 0.45 would read as milk.
      whitenStrength: isDark ? 0.08 : 0.28,
      whitenGated: false,
      shadow: const [],
    );
  }

  /// Tint of the selected tab's pill.
  ///
  /// Glass-on-glass needs a real step in brightness to be findable at all, but
  /// push the alpha much past this and the pill stops reading as a lens and
  /// starts reading as a solid chip.
  static Color selectionTint(Brightness brightness) {
    return brightness == Brightness.dark
        // Sunk into the bar, so the accent on it glows.
        ? Colors.black.withValues(alpha: 0.52)
        : Colors.black.withValues(alpha: 0.08);
  }

  /// Selected tab icon.
  ///
  /// Light mode is brand blue, like every other icon in the app. Dark mode sits
  /// on a sunken, almost black pill, where brand blue goes dull, so it keeps the
  /// hue and takes the brightness an accent needs to glow there.
  static Color selectedIcon(Brightness brightness) {
    if (brightness == Brightness.light) return AppTheme.primaryBlue;
    return HSLColor.fromColor(
      AppTheme.primaryBlue,
    ).withLightness(0.67).withSaturation(1.0).toColor();
  }

  /// Selected tab label: the icon's own blue in dark mode. In light mode text
  /// needs 4.5:1 against the pill, so it runs a shade deeper than the icon.
  static Color selectedLabel(Brightness brightness) {
    if (brightness == Brightness.dark) return selectedIcon(brightness);
    return Color.lerp(AppTheme.primaryBlue, Colors.black, 0.16)!;
  }

  /// Unselected tab icon + label. Deliberately not `onSurfaceVariant`: that is
  /// picked to sit on the opaque theme surface, not on glass.
  static Color unselectedContent(Brightness brightness) {
    return brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.82)
        : const Color(0xFF23262B);
  }

  /// What the bar's glass composites to over the app's own background — the
  /// reference background for the *unselected* labels.
  static Color substrate(Brightness brightness) {
    final Color base =
        brightness == Brightness.dark ? Colors.black : Colors.white;
    return Color.alphaBlend(settings(brightness).glassColor, base);
  }

  /// [substrate] plus the pill's tint — the reference background for the
  /// *selected* icon and label.
  static Color selectionSubstrate(Brightness brightness) {
    return Color.alphaBlend(selectionTint(brightness), substrate(brightness));
  }

  /// Labels are small, so they lean on weight as much as colour.
  ///
  /// [AppTheme.fontFamily] is spelled out rather than inherited. This style is
  /// handed straight to `GlassTabBar`, not merged into a `DefaultTextStyle`, so
  /// with `fontFamily` left null it resolved to Roboto — which CanvasKit fetches
  /// from fonts.gstatic.com instead of shipping, so a blocked or slow fetch left
  /// the nav labels laid out and unpainted.
  static TextStyle labelStyle({required bool selected}) {
    return TextStyle(
      fontFamily: AppTheme.fontFamily,
      fontSize: labelSize,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
      height: 1.1,
    );
  }
}
