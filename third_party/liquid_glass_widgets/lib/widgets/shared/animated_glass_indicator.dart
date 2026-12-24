import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import '../../src/renderer/liquid_glass_renderer.dart';

import '../../constants/glass_defaults.dart';
import '../../types/glass_quality.dart';
import '../../utils/draggable_indicator_physics.dart';
import 'glass_effect.dart';
import 'inherited_liquid_glass.dart';
import 'capsule_shadow.dart'; // AttendEase patch
import 'drop_placement.dart'; // AttendEase patch
import 'lens_rim_painter.dart'; // AttendEase patch

/// A shared component that renders the interactive "Jelly" indicator
/// used in [GlassTabBar], [GlassSegmentedControl], and [GlassBottomBar].
///
/// Handles:
/// - Jelly physics (squash and stretch)
/// - Thickness-based crossfade between background and glass
/// - Positioning and expansion
class AnimatedGlassIndicator extends StatelessWidget {
  /// Optional background key for Skia/Web refraction
  final GlobalKey? backgroundKey;

  /// Current velocity of the drag gesture.
  final double velocity;

  /// Number of items (tabs/segments).
  final int itemCount;

  /// Current alignment of the indicator.
  final Alignment alignment;

  /// Animation value (0.0 to 1.0) indicating drag state.
  /// 0 = resting, >0 = dragging/animating.
  final double thickness;

  /// Overrides only glass-pass visibility, leaving interaction geometry and
  /// the spring-driven animation unchanged.
  final double? glassVisibilityOverride;

  /// Rendering quality (standard/premium).
  final GlassQuality quality;

  /// Base color for the indicator (used for background mode).
  final Color indicatorColor;

  /// Whether this is the background (non-glass) pass.
  final bool isBackgroundIndicator;

  /// Whether to render the solid background color pass.
  final bool paintBackground;

  /// Whether to render the glass effect shader pass.
  final bool paintGlass;

  /// Border radius of the indicator.
  final double borderRadius;

  /// Optional glass settings override.
  ///
  /// When non-null, fields in [settings] that differ from the
  /// [LiquidGlassSettings()] constructor defaults are applied **on top of**
  /// [baseIndicatorSettings] — not as a full replacement. This means
  /// `chromaticAberration: 0.15` (the iOS 26 iridescent rim default) is
  /// preserved unless the caller explicitly overrides it.
  ///
  /// Example — only change blur while keeping iOS 26 aberration:
  /// ```dart
  /// indicatorSettings: LiquidGlassSettings(blur: 2)
  /// ```
  ///
  /// To fully reset to the `LiquidGlassSettings()` constructor defaults,
  /// start from that and specify every field you want:
  /// ```dart
  /// indicatorSettings: AnimatedGlassIndicator.baseIndicatorSettings
  ///     .copyWith(blur: 2, chromaticAberration: 0.0)
  /// ```
  final LiquidGlassSettings? settings;

  /// Padding to apply around the indicator (e.g., for GlassBottomBar).
  final EdgeInsetsGeometry padding;

  /// How much to expand the indicator during drag.
  final EdgeInsetsGeometry expansion;

  /// Whether to use LiquidRoundedSuperellipse (Apple style) or standard RoundedRectangle.
  final bool useSuperellipse;

  /// Optional exact width for varying tab sizes (bypasses widthFactor).
  /// Used in scrollable mode where tabs have different widths.
  final double? exactWidth;

  /// Optional exact offset from the left (bypasses alignment).
  /// Used in scrollable mode where tabs have different widths.
  final double? exactOffset;

  /// Optional shadows for the solid background indicator.
  ///
  /// Shadows are applied only to the resting (non-glass) pill so they do not
  /// muddy the liquid glass animation. Pass `null` (default) for no shadow.
  final List<BoxShadow>? shadows;

  /// Maximum concave lens pinch strength for the active indicator pill.
  ///
  /// During a drag, the pill's left and right edges appear to pinch inward
  /// (iOS 26 "through a lens" effect). This value is the ceiling of that
  /// effect at [thickness] == 1.0.
  ///
  /// - `1.0` (default) — full Apple-calibrated pinch
  /// - `0.5` — half the pinch depth
  /// - `0.0` — pinch fully disabled
  ///
  /// Configure per-bar via [GlassBottomBar.indicatorPinchStrength],
  /// [GlassTabBar.indicatorPinchStrength], etc.
  final double pinchStrength;

  /// Sigma of the backdrop blur painted behind the RESTING selected pill
  /// (Apple-style "frost at rest"). Scaled internally by the resting opacity so
  /// it is full when settled and fades out as the pill morphs into the
  /// liquid-glass lens during a drag/tap — keeping motion crisp. `0.0` (default)
  /// disables it. Only renders on the background-painting indicator
  /// ([paintBackground] == true); reads through a translucent [indicatorColor].
  final double innerBlur;

  /// **AttendEase patch.** Forwarded to
  /// [DraggableIndicatorPhysics.buildJellyTransform] so the pill elongates
  /// along its direction of travel rather than squashing across it. Defaults
  /// to `false`, so callers that do not set it keep upstream behaviour.
  final bool stretchAlongMotion;

  /// AttendEase patch: when set, the pill moves as a drop of water. It is
  /// placed by [DropPlacement] and stretched by this amount, in place of the
  /// velocity jelly. [innerBlur] does not apply, and [shadows] falls around the
  /// lifted lens rather than the resting pill.
  final double? dropStretch;

  /// AttendEase patch: pin the pill to its resting chip and never cross-fade to
  /// the travelling glass lens.
  ///
  /// The pill normally paints in two passes that trade places on the jelly
  /// [thickness] spring — the chip ([indicatorColor]) at rest, the lens
  /// ([settings]) while travelling. That handover assumes the lens is a real
  /// refracting material, which it is on Impeller. On web there is no glass
  /// shader, so the lens degrades to a flat body of its own tint and the pill
  /// visibly changes colour the moment a drag raises `thickness` — while a
  /// page-driven slide, which leaves `thickness` at 0, keeps the correct chip.
  ///
  /// With this set the chip stays at full opacity and the glass pass is never
  /// mounted, so both gestures look identical. Geometry is untouched: the
  /// alignment, jelly transform and expansion still follow `thickness`.
  final bool staticPill;

  /// Keeps the tinted base visible and aligned with the moving lens.
  final bool retainTint;

  const AnimatedGlassIndicator({
    super.key,
    required this.velocity,
    required this.itemCount,
    required this.alignment,
    required this.thickness,
    this.glassVisibilityOverride,
    required this.quality,
    required this.indicatorColor,
    required this.isBackgroundIndicator,
    required this.borderRadius,
    this.settings,
    this.padding = EdgeInsets.zero,
    this.expansion = const EdgeInsets.all(8.0),
    this.useSuperellipse = true,
    this.backgroundKey,
    this.paintBackground = true,
    this.paintGlass = true,
    this.exactWidth,
    this.exactOffset,
    this.shadows,
    this.pinchStrength = 1.0,
    this.innerBlur = 0.0,
    this.stretchAlongMotion = false, // AttendEase patch
    this.dropStretch, // AttendEase patch
    this.staticPill = false, // AttendEase patch
    this.retainTint = false,
  });

  /// The iOS 26-calibrated default glass settings for all indicator pills.
  ///
  /// Used as the merge base when the caller provides [settings]. Fields the
  /// caller leaves at [LiquidGlassSettings()] defaults are filled in from
  /// here, so `chromaticAberration: 0.15` persists unless explicitly changed.
  ///
  /// Pass this as a starting point when you need partial overrides while
  /// keeping iOS 26 parity:
  /// ```dart
  /// indicatorSettings: AnimatedGlassIndicator.baseIndicatorSettings
  ///     .copyWith(blur: 2)
  /// ```
  static const baseIndicatorSettings = LiquidGlassSettings(
    glassColor: Color.from(
      alpha: 0.0,
      red: 1,
      green: 1,
      blue: 1,
    ),
    refractiveIndex: GlassDefaults.refractiveIndex,
    lightIntensity: GlassDefaults.lightIntensity,
    // Real iOS 26 glass has visible iridescent/rainbow fringing at edges.
    chromaticAberration: 0.15,
    lightAngle: GlassDefaults.lightAngle,
    blur: 0,
  );

  // Sentinel representing the LiquidGlassSettings() constructor defaults, used
  // by _mergeWithBase to detect which fields the caller explicitly changed.
  static const _settingsDefaults = LiquidGlassSettings();

  /// Merges [override] on top of [baseIndicatorSettings].
  ///
  /// Only fields that differ from [LiquidGlassSettings()] defaults are
  /// treated as intentional overrides. Fields the caller left at the
  /// constructor default are filled from [baseIndicatorSettings] instead.
  ///
  /// Edge-case: if a caller explicitly wants a field value that happens to
  /// equal the [LiquidGlassSettings()] default (e.g. `chromaticAberration:
  /// 0.01`), they should start from [baseIndicatorSettings] and use
  /// [LiquidGlassSettings.copyWith] directly to express the intent clearly.
  static LiquidGlassSettings _mergeWithBase(LiquidGlassSettings override) {
    return baseIndicatorSettings.copyWith(
      glassColor: override.glassColor != _settingsDefaults.glassColor
          ? override.glassColor
          : null,
      thickness: override.thickness != _settingsDefaults.thickness
          ? override.thickness
          : null,
      blur: override.blur != _settingsDefaults.blur ? override.blur : null,
      chromaticAberration:
          override.chromaticAberration != _settingsDefaults.chromaticAberration
              ? override.chromaticAberration
              : null,
      lightAngle: override.lightAngle != _settingsDefaults.lightAngle
          ? override.lightAngle
          : null,
      lightIntensity:
          override.lightIntensity != _settingsDefaults.lightIntensity
              ? override.lightIntensity
              : null,
      ambientStrength:
          override.ambientStrength != _settingsDefaults.ambientStrength
              ? override.ambientStrength
              : null,
      refractiveIndex:
          override.refractiveIndex != _settingsDefaults.refractiveIndex
              ? override.refractiveIndex
              : null,
      saturation: override.saturation != _settingsDefaults.saturation
          ? override.saturation
          : null,
      glowIntensity: override.glowIntensity != _settingsDefaults.glowIntensity
          ? override.glowIntensity
          : null,
      specularSharpness:
          override.specularSharpness != _settingsDefaults.specularSharpness
              ? override.specularSharpness
              : null,
      standardOpacityMultiplier: override.standardOpacityMultiplier !=
              _settingsDefaults.standardOpacityMultiplier
          ? override.standardOpacityMultiplier
          : null,
      shadowElevation:
          override.shadowElevation != _settingsDefaults.shadowElevation
              ? override.shadowElevation
              : null,
      shadow: override.shadow,
      whitenStrength:
          override.whitenStrength != _settingsDefaults.whitenStrength
              ? override.whitenStrength
              : null,
      whitenGated: override.whitenGated != _settingsDefaults.whitenGated
          ? override.whitenGated
          : null,
      optics: override.optics, // AttendEase patch
    );
  }

  /// Clip budget for the Impeller BackdropFilterLayer.
  ///
  /// A constant margin is used rather than a velocity-proportional one:
  /// the proportional approach changes [clipExpansion] every frame, which
  /// triggers [markNeedsPaint] every frame via the setter's change detection,
  /// causing constant geometry rebuilds and showing stale geometry during fast
  /// drags. A constant value lets the setter's equality check short-circuit
  /// with no repaint.
  ///
  ///  - Horizontal 20 px: covers glass shader antialiased edge rendering.
  ///  - Vertical 15 px: covers max jelly scaleY plus headroom for the concave
  ///    vertical pinch shader to sample the bar behind it without hitting the clamp edge.
  static const _jellyClipExpansion = EdgeInsets.symmetric(
    horizontal: 20.0,
    vertical: 15.0,
  );

  @override
  Widget build(BuildContext context) {
    // Calculate expansion rectangle based on thickness
    final resolvedExpansion = expansion.resolve(Directionality.of(context));
    final rect = RelativeRect.lerp(
      RelativeRect.fill,
      RelativeRect.fromLTRB(
        -resolvedExpansion.left,
        -resolvedExpansion.top,
        -resolvedExpansion.right,
        -resolvedExpansion.bottom,
      ),
      thickness,
    );

    // 1. Background Indicator (Resting state)
    // Fade out as the drag spring thickness increases toward 0.15.
    //
    // AttendEase patch: [staticPill] holds it at full opacity instead, so the
    // chip never hands over to the glass pass. See the field's doc comment.
    final backgroundOpacity = staticPill || retainTint
        ? 1.0
        : (1.0 - (thickness / 0.15)).clamp(0.0, 1.0);
    final backgroundIndicator = Builder(
      builder: (context) {
        // HIDE during capture so GlassEffect doesn't bake the pill into its snapshot
        final avoidsRefraction = context
                .dependOnInheritedWidgetOfExactType<InheritedLiquidGlass>()
                ?.avoidsRefraction ??
            false;
        if (avoidsRefraction) return const SizedBox.expand();

        return IgnorePointer(
          child: Opacity(
            opacity: backgroundOpacity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: indicatorColor,
                borderRadius: BorderRadius.circular(borderRadius),
                boxShadow: dropStretch == null ? shadows : null,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );

    // 2. Glass Indicator (Active/Dragging state)
    // We fade the glass in/out by setting `visibility` on the settings rather
    // than wrapping the widget in `Opacity`.
    final interactionFade = thickness.clamp(0.0, 1.0);
    // AttendEase patch: [staticPill] suppresses the glass pass entirely.
    final glassFade = staticPill
        ? 0.0
        : (glassVisibilityOverride ??
                // AttendEase patch: a drop is glass as soon as it leaves the
                // bar. The lens's depth follows this fade and each step of it
                // re-rasterises the lens, so it is kept short.
                (dropStretch != null ? thickness / 0.3 : interactionFade))
            .clamp(0.0, 1.0);
    final base =
        settings != null ? _mergeWithBase(settings!) : baseIndicatorSettings;

    // Stabilise the pinch UV shift against jelly spring micro-oscillation.
    //
    // The spring targets thickness=1.0 when active and overshoots, leaving
    // `interactionFade` oscillating in the 0.9–1.0 range while the pill settles.
    // Using it directly as the pinch multiplier amplifies this oscillation
    // into the UV warp, making icons/labels jitter visibly through the lens.
    //
    // The quadratic ease-out formula 1−(1−f)² compresses the near-1.0
    // oscillation range from ±0.10 → ±0.01 (≈10× reduction) while still
    // mapping 0→0 and 1→1 cleanly. The interaction value still drives the
    // stabilised UV distortion, while glass opacity may be held independently
    // for a rim-only pass.
    final stablePinchFade =
        1.0 - (1.0 - interactionFade) * (1.0 - interactionFade);
    // AttendEase patch: the light slides around a drop's edge as it travels.
    final double lightTurn =
        dropStretch == null ? 0 : alignment.x * 0.55 + dropStretch! * 0.04;
    final effectiveSettings = base
        .copyWith(lightAngle: base.lightAngle + lightTurn)
        .copyWith(visibility: glassFade)
        .copyWithPinch(stablePinchFade * pinchStrength);

    final shape = useSuperellipse
        ? LiquidRoundedSuperellipse(borderRadius: borderRadius * 2)
        : LiquidRoundedRectangle(borderRadius: borderRadius);

    final bool isStdPath =
        quality == GlassQuality.standard || quality == GlassQuality.minimal;
    final transformTint = isStdPath || retainTint;

    final glassWidget = GlassEffect(
      shape: shape,
      settings: effectiveSettings,
      quality: quality,
      interactionIntensity: thickness,
      backgroundKey: backgroundKey,
      clipExpansion: _jellyClipExpansion,
      rimThickness: (settings?.effectiveThickness ?? 0.8).clamp(0.8, 8.0),
      // iOS 26 Standard glass matching GlassSwitch/Slider pattern
      ambientRim: isStdPath ? 0.08 : 0.1,
      baseAlphaMultiplier:
          isStdPath ? 0.08 : 0.2, // Match GlassSlider (near clear center)
      edgeAlphaMultiplier:
          isStdPath ? 0.15 : 0.4, // Match GlassSlider/Switch (subtle rim)
      child: const GlassGlow(
        glowColor: Colors.transparent,
        child: SizedBox.expand(),
      ),
    );

    // AttendEase patch: under `liquidMotion` the pill is placed by transform.
    if (dropStretch case final stretch?) {
      return Positioned.fill(
        child: RepaintBoundary(
          child: DropPlacement(
            alignmentX: alignment.x,
            lift: thickness,
            stretch: stretch,
            itemCount: itemCount,
            padding: padding.resolve(Directionality.of(context)),
            expansion: resolvedExpansion,
            child: LensMotion(
              token: (alignment.x, thickness, stretch),
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  // Without a lens to hand over to, the pill itself turns from
                  // its resting colour to the lens's, and grows a lit edge.
                  if (paintBackground && staticPill)
                    CustomPaint(
                      foregroundPainter: LensRimPainter(
                        lift: thickness,
                        turn: lightTurn,
                        dark: Theme.of(context).brightness == Brightness.dark,
                      ),
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          shape: const StadiumBorder(),
                          color: Color.lerp(
                            indicatorColor,
                            settings?.glassColor ?? const Color(0x00FFFFFF),
                            thickness.clamp(0.0, 1.0),
                          ),
                        ),
                      ),
                    )
                  else if (paintBackground && backgroundOpacity > 0)
                    backgroundIndicator,
                  if (paintGlass && glassFade > 0.05) ...[
                    if (shadows case [final shadow, ...])
                      CustomPaint(
                        painter: CapsuleShadowPainter(
                          color: shadow.color.withValues(
                            alpha: shadow.color.a * glassFade,
                          ),
                          blurRadius: shadow.blurRadius,
                          offset: shadow.offset,
                        ),
                      ),
                    glassWidget,
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Mount early (0.01) so geometry is built before the indicator is visible.
    // We MUST NOT wrap this in a RepaintBoundary because the jelly Transform
    // below will apply a sub-pixel shift/scale. If we pre-rasterise the glass
    // with a RepaintBoundary, the pre-computed AA will misalign with the pixel
    // grid during the transform, causing stair-stepping on the edges.
    final interactiveIndicator =
        glassFade > 0.01 ? glassWidget : const SizedBox.expand();

    // Standard: background inside Transform to get jelly physics
    final glassChild = Stack(
      clipBehavior: Clip.none,
      children: [
        if (paintBackground && transformTint && backgroundOpacity > 0)
          backgroundIndicator,
        if (paintGlass && glassFade > 0.05) interactiveIndicator,
      ],
    );

    final indicatorBody = Stack(
      clipBehavior: Clip.none,
      children: [
        // Rest-blur: an Apple-style backdrop frost behind the RESTING pill.
        // Sigma is scaled by backgroundOpacity so it is full when settled and
        // fades out as the pill morphs into the glass lens (motion stays crisp).
        // Sits at the bottom of the stack so the (translucent) pill + icons read
        // on top of the frosted backdrop.
        if (paintBackground && innerBlur > 0 && backgroundOpacity > 0)
          Positioned.fromRelativeRect(
            rect: rect!,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius),
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: innerBlur * backgroundOpacity,
                  sigmaY: innerBlur * backgroundOpacity,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        // Premium: background painted statically (no Transform), fading out
        if (paintBackground && !transformTint && backgroundOpacity > 0)
          Positioned.fromRelativeRect(
            rect: rect!,
            child: backgroundIndicator,
          ),
        // Jelly-physics glass layer
        Positioned.fromRelativeRect(
          rect: rect!,
          child: Transform(
            alignment: Alignment.center,
            transform: DraggableIndicatorPhysics.buildJellyTransform(
              velocity: Offset(velocity, 0),
              maxDistortion: 0.8,
              velocityScale: 10,
              // AttendEase patch: threaded from the hosting bar, default false.
              stretchAlongMotion: stretchAlongMotion,
            ),
            child: glassChild,
          ),
        ),
      ],
    );

    Widget positioning;
    if (exactWidth != null && exactOffset != null) {
      // Exact pixel positioning for scrollable mode with variable-width tabs
      positioning = Positioned(
        left: exactOffset,
        top: 0,
        bottom: 0,
        width: exactWidth,
        child: indicatorBody,
      );
    } else {
      // Fractional positioning for fixed-width tabs
      positioning = Positioned.fill(
        child: FractionallySizedBox(
          widthFactor: 1 / itemCount,
          alignment: alignment,
          child: indicatorBody,
        ),
      );
    }

    return Positioned.fill(
      child: Padding(
        padding: padding,
        child: Stack(
          clipBehavior: Clip.none,
          children: [positioning],
        ),
      ),
    );
  }
}
