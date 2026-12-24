// ignore_for_file: deprecated_member_use
// Shared internal widgets for GlassBottomBar and GlassSearchableBottomBar.
//
// NOT part of the public API — do not export from liquid_glass_widgets.dart.
library;

import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart'; // AttendEase patch
import '../../../src/renderer/liquid_glass_renderer.dart';
import '../../../types/glass_quality.dart';
import '../../../utils/draggable_indicator_physics.dart';
import 'tab_bar_drag_gesture_mixin.dart';
import '../../../utils/glass_spring.dart';
import '../../interactive/glass_button.dart';
import '../../shared/adaptive_glass.dart';
import '../../shared/animated_glass_indicator.dart';
import '../../shared/inherited_liquid_glass.dart';
import '../../shared/touch_light.dart'; // AttendEase patch
import '../glass_bottom_bar.dart'
    show
        GlassBottomBarExtraButton,
        GlassBottomBarTab,
        MaskingQuality,
        JellyClipper;

// =============================================================================
// kBottomBarGlassDefaults — shared glass preset
// =============================================================================

/// Default [LiquidGlassSettings] for both [GlassBottomBar] and
/// [GlassSearchableBottomBar].
///
/// Centralised here so that both bars are guaranteed to produce visually
/// identical glass when placed on the same screen — there is no risk of
/// the two copies drifting apart during maintenance.
///
/// Values are tuned to the iOS 26 Apple News / Safari tab bar aesthetic:
/// - `thickness: 30` — deep refraction without over-distorting icons.
/// - `blur: 3` — subtle frosted back-blur.
/// - `refractiveIndex: 1.59` — polycarbonate-grade refraction.
/// - `lightAngle: 0.75π` (135°) — Apple standard upper-left key light.
const kBottomBarGlassDefaults = LiquidGlassSettings(
  thickness: 30,
  blur: 3,
  chromaticAberration: 0.3,
  lightIntensity: 0.6,
  refractiveIndex: 1.59,
  saturation: 0.7,
  ambientStrength: 1,
  lightAngle: 0.75 * math.pi,
  glassColor: Color(0x3DFFFFFF),
);

// =============================================================================
// resolveBarLabelColor — shared icon/label color resolution
// =============================================================================

/// Resolves the dynamic icon/label color for both bars.
///
/// In the classic path ([darkAmount] null) this is the Cupertino label color
/// resolved against the ambient brightness — identical to the historical
/// behavior. When the content-aware brightness machinery is active,
/// [darkAmount] is the animated light→dark cross-fade position, and the
/// color interpolates between the label's light and dark variants so glyphs
/// fade with the rest of the appearance instead of snapping. Non-dynamic
/// custom label colors have no variants to fade between and are returned
/// as-is.
Color resolveBarLabelColor(BuildContext context, double? darkAmount) {
  final labelColor = CupertinoTheme.of(context).textTheme.textStyle.color ??
      CupertinoColors.label;
  if (darkAmount != null && labelColor is CupertinoDynamicColor) {
    return Color.lerp(labelColor.color, labelColor.darkColor, darkAmount)!;
  }
  return labelColor;
}

// =============================================================================
// buildIconShadows — pure utility function (visibleForTesting for unit tests)
// =============================================================================

/// Builds multi-directional icon shadows that simulate a stroke/outline effect.
///
/// Returns `null` (no shadow) when:
/// - [thickness] is null (feature not requested), or
/// - [selected] is true AND [activeIcon] is non-null (distinct active icon
///   is used so outline shadow is not needed in that state).
///
/// Otherwise, generates 8 evenly-spaced [Shadow] offsets around the icon at
/// the given [thickness] radius using 45° increments.
///
/// Extracted from [BottomBarTabItem] to enable isolated unit testing.
@visibleForTesting
List<Shadow>? buildIconShadows({
  required Color iconColor,
  required double? thickness,
  required bool selected,
  required Widget? activeIcon,
}) {
  if (thickness == null || (selected && activeIcon != null)) return null;
  final shadows = <Shadow>[];
  const step = math.pi / 4;
  for (double a = 0; a < math.pi * 2; a += step) {
    shadows.add(Shadow(
      color: iconColor,
      offset: Offset.fromDirection(a, thickness),
    ));
  }
  return shadows;
}

// =============================================================================
// BottomBarTabItem — shared tab item widget
// =============================================================================

/// Renders a single tab item for [GlassBottomBar] and [GlassSearchableBottomBar].
///
/// Previously duplicated as `_BottomBarTab` and `_TabItem`. Single source of truth.
class BottomBarTabItem extends StatelessWidget {
  const BottomBarTabItem({
    required this.tab,
    required this.selected,
    required this.selectedIconColor,
    required this.unselectedIconColor,
    this.selectedLabelColor,
    this.unselectedLabelColor,
    this.selectedLabelStyle,
    this.unselectedLabelStyle,
    required this.iconSize,
    required this.textStyle,
    required this.labelFontSize,
    required this.iconLabelSpacing,
    required this.glowDuration,
    required this.glowBlurRadius,
    required this.glowSpreadRadius,
    required this.glowOpacity,
    required this.onTap,
    super.key,
  });

  final GlassBottomBarTab tab;
  final bool selected;
  final Color selectedIconColor;
  final Color unselectedIconColor;
  final Color? selectedLabelColor;
  final Color? unselectedLabelColor;

  /// Per-state label text style. Merged over the base label style, so it can
  /// override font family / weight / letter-spacing while keeping the resolved
  /// [selectedLabelColor] / [unselectedLabelColor] (unless the style sets its
  /// own color). Null leaves the existing behavior unchanged.
  final TextStyle? selectedLabelStyle;
  final TextStyle? unselectedLabelStyle;

  final double iconSize;
  final TextStyle? textStyle;

  /// Font size for tab labels when [textStyle] is null.
  ///
  /// Mirrors [iconSize] as an explicit sizing knob. Defaults to 11.
  /// Reduce to 10 for bars with 4+ tabs or long label text.
  final double labelFontSize;
  final double iconLabelSpacing;
  final Duration glowDuration;
  final double glowBlurRadius;
  final double glowSpreadRadius;
  final double glowOpacity;
  // Nullable: when null the GestureDetector does not handle taps.
  // Pass null in contexts where the outer TabIndicator owns selection via
  // onTapDown, and accessibility is handled by the indicator's own Semantics.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final iconColor = selected ? selectedIconColor : unselectedIconColor;
    final iconWidget = selected ? (tab.activeIcon ?? tab.icon) : tab.icon;

    // Label style resolution — most-specific-wins:
    //   1. Base typography: caller [textStyle], else the built-in default keyed
    //      to the per-state icon color.
    //   2. An explicit per-state label color
    //      ([selectedLabelColor]/[unselectedLabelColor]) overrides the base
    //      color — including a color baked into [textStyle] — since it's the more
    //      specific intent. When null, textStyle's own color (or the icon-color
    //      default) stands.
    //   3. The per-state [selectedLabelStyle]/[unselectedLabelStyle] merges last,
    //      so a caller can set a heavier/different selected font on top.
    var baseLabelStyle = textStyle ??
        TextStyle(
          color: iconColor,
          fontSize: labelFontSize,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        );
    final perStateLabelColor =
        selected ? selectedLabelColor : unselectedLabelColor;
    if (perStateLabelColor != null) {
      baseLabelStyle = baseLabelStyle.copyWith(color: perStateLabelColor);
    }
    final stateLabelStyle =
        selected ? selectedLabelStyle : unselectedLabelStyle;
    final resolvedLabelStyle = stateLabelStyle != null
        ? baseLabelStyle.merge(stateLabelStyle)
        : baseLabelStyle;

    return GestureDetector(
      // onTap may be null when selection is owned by the outer TabIndicator
      // (visual path). When non-null it provides accessibility support for
      // VoiceOver / TalkBack which route through onTap, not onTapDown.
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Semantics(
        button: true,
        selected: selected,
        label: tab.label ?? 'Tab',
        child: SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              spacing: iconLabelSpacing,
              children: [
                ExcludeSemantics(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (tab.glowColor != null)
                        Positioned(
                          top: -24,
                          right: -24,
                          left: -24,
                          bottom: -24,
                          child: RepaintBoundary(
                            child: AnimatedContainer(
                              duration: glowDuration,
                              transformAlignment: Alignment.center,
                              curve: Curves.easeOutCirc,
                              transform: selected
                                  ? Matrix4.identity()
                                  : (Matrix4.identity()
                                    ..scale(0.4)
                                    ..rotateZ(-math.pi)),
                              child: AnimatedOpacity(
                                duration: glowDuration,
                                opacity: selected ? 1 : 0,
                                child: Container(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: tab.glowColor!.withOpacity(
                                          selected ? glowOpacity : 0,
                                        ),
                                        blurRadius: glowBlurRadius,
                                        spreadRadius: glowSpreadRadius,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      IconTheme(
                        data: IconThemeData(
                          color: iconColor,
                          size: iconSize,
                          // Use the extracted top-level function for testability
                          shadows: buildIconShadows(
                            iconColor: iconColor,
                            thickness: tab.thickness,
                            selected: selected,
                            activeIcon: tab.activeIcon,
                          ),
                        ),
                        child: DefaultTextStyle(
                          style: DefaultTextStyle.of(context)
                              .style
                              .copyWith(color: iconColor),
                          child: iconWidget,
                        ),
                      ),
                    ],
                  ),
                ),
                if (tab.label != null)
                  Text(
                    tab.label!,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: resolvedLabelStyle,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// BottomBarExtraBtn — shared extra button widget
// =============================================================================

/// Renders the extra action button using [GlassButton].
///
/// Previously duplicated as `_ExtraButton` and `_ExtraBtn`. Single source of truth.
class BottomBarExtraBtn extends StatelessWidget {
  const BottomBarExtraBtn({
    required this.config,
    required this.quality,
    required this.iconColor,
    this.enableBlend = false,
    this.borderRadius,
    super.key,
  });

  final GlassBottomBarExtraButton config;
  final GlassQuality quality;
  final Color iconColor;
  final bool enableBlend;
  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    final effectiveShape = borderRadius == null
        ? const LiquidOval()
        : LiquidRoundedRectangle(borderRadius: borderRadius!);

    final button = GlassButton(
      icon: config.icon,
      onTap: config.onTap,
      label: config.label,
      width: config.size,
      height: config.size,
      quality: quality,
      iconColor: iconColor,
      useOwnLayer: !enableBlend, // When blending, share the parent's layer
      shape: effectiveShape,
    );

    // Shadows are now handled at the parent bar level as sibling Positioned
    // elements, BELOW the glass layer. No per-widget Stack wrapper needed.
    return button;
  }
}

// =============================================================================
// TabIndicator — draggable pill indicator with spring physics
// =============================================================================

/// Internal widget that manages the draggable indicator with physics.
///
/// Extracted from [GlassBottomBar] to keep the public widget focused on layout
/// and configuration, while this widget owns all gesture, animation, and
/// rendering logic for the tab indicator pill.
///
/// Responsibilities:
/// - Horizontal drag gesture handling ([GestureDetector] + [Listener])
/// - Spring-based alignment animation ([VelocitySpringBuilder])
/// - Jelly deformation during drag ([SpringBuilder] + thickness)
/// - Dual rendering modes: [MaskingQuality.off] and [MaskingQuality.high]
class TabIndicator extends StatefulWidget {
  const TabIndicator({
    required this.childUnselected,
    required this.selectedTabBuilder,
    required this.tabIndex,
    required this.tabCount,
    this.alignmentOverride,
    required this.onTabChanged,
    required this.visible,
    required this.indicatorColor,
    required this.quality,
    required this.barHeight,
    required this.barBorderRadius,
    this.indicatorBorderRadius,
    required this.tabPadding,
    required this.magnification,
    required this.innerBlur,
    required this.maskingQuality,
    this.indicatorSettings,
    this.backgroundKey,
    this.indicatorExpansion = const EdgeInsets.all(8.0),
    this.indicatorPinchStrength = 1.0,
    this.interactionGlowColor,
    this.interactionGlowRadius = 1.5,
    this.interactionGlowBlurRadius = 0,
    this.interactionGlowSpreadRadius = 0,
    this.interactionGlowOpacity = 1,
    this.interactionScale = 1.0,
    this.platformViewBackdrop = false,
    this.staticIndicator = false, // AttendEase patch
    this.retainIndicatorTint = false,
    this.liquidMotion = false, // AttendEase patch
    this.positionSource, // AttendEase patch
    super.key,
  });

  final int tabIndex;
  final int tabCount;

  /// Continuous override for the indicator's horizontal alignment, in [-1, 1].
  ///
  /// When non-null this wins over [tabIndex], letting a caller drive the pill
  /// from a page-scroll position so the bar tracks the screens frame for frame.
  /// When null the pill behaves exactly as before.
  ///
  /// AttendEase patch — see README.attendease.md.
  final double? alignmentOverride;

  final bool visible;
  final Widget childUnselected;
  final Widget Function(BuildContext, double, Alignment) selectedTabBuilder;
  final Color? indicatorColor;
  final LiquidGlassSettings? indicatorSettings;
  final ValueChanged<int> onTabChanged;
  final GlassQuality quality;
  final double barHeight;
  final double barBorderRadius;
  final double? indicatorBorderRadius;
  final EdgeInsetsGeometry tabPadding;
  final double magnification;
  final double innerBlur;
  final MaskingQuality maskingQuality;
  final GlobalKey? backgroundKey;

  /// How far the jelly indicator's leading and trailing edges expand
  /// past the tab boundary as the indicator translates. Higher values
  /// give a more dramatic "puff" stretch; lower values produce a
  /// tighter, more iOS-native feel. Defaults to `14` to match the
  /// pre-existing visual.
  final EdgeInsetsGeometry indicatorExpansion;

  /// Maximum concave lens pinch strength for the animated pill.
  /// Forwarded directly to [AnimatedGlassIndicator.pinchStrength].
  final double indicatorPinchStrength;

  final Color? interactionGlowColor;
  final double interactionGlowRadius;
  final double interactionGlowBlurRadius;
  final double interactionGlowSpreadRadius;
  final double interactionGlowOpacity;

  /// The scale factor applied by [LiquidStretch] on press.
  ///
  /// Pass `1.0` to disable scaling. Resolved by the parent widget from
  /// [GlassInteractionBehavior] before being forwarded here.
  final double interactionScale;

  /// When true, forces BackdropFilter rendering and refracts the icon layer
  /// instead of the backdrop — needed over iOS PlatformViews.
  final bool platformViewBackdrop;

  /// AttendEase patch: keep the pill as its resting chip in every gesture,
  /// instead of cross-fading to the travelling glass lens once the jelly spring
  /// engages. Forwarded to [AnimatedGlassIndicator.staticPill]; see that field
  /// for why the web build needs it.
  final bool staticIndicator;
  final bool retainIndicatorTint;

  /// AttendEase patch: see [GlassTabBar.liquidMotion].
  final bool liquidMotion;

  /// AttendEase patch: see [GlassTabBar.positionSource].
  final ValueListenable<double>? positionSource;

  @override
  State<TabIndicator> createState() => TabIndicatorState();
}

/// State for [TabIndicator]. Public for testing via `@visibleForTesting`.
@visibleForTesting
class TabIndicatorState extends State<TabIndicator>
    with TabDragGestureMixin<TabIndicator> {
  // ── Mixin interface ────────────────────────────────────────────────────────
  @override
  int get tabCount => widget.tabCount;
  @override
  int get tabIndex => widget.tabIndex;
  @override
  double? get alignmentOverride {
    final position = widget.positionSource?.value;
    if (position == null || widget.tabCount < 2) {
      return widget.alignmentOverride;
    }
    return (position / (widget.tabCount - 1)).clamp(0.0, 1.0) * 2 - 1;
  }

  /// AttendEase patch: where the finger is on the bar. See [TouchLight].
  final ValueNotifier<Offset?> _touch = ValueNotifier<Offset?>(null);

  void _onPositionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.positionSource?.addListener(_onPositionChanged);
  }

  @override
  void dispose() {
    widget.positionSource?.removeListener(_onPositionChanged);
    _touch.dispose();
    super.dispose();
  }

  @override
  void notifyTabChanged(int index) => widget.onTabChanged(index);

  /// AttendEase patch — see README.attendease.md ("interactive tab slide").
  ///
  /// True while a bar drag owns the pill, i.e. from the drag start through the
  /// settle that follows release. During that span the pill tracks the finger
  /// via [tabXAlign] and the page-driven [alignmentOverride] is ignored, then
  /// control is handed back once the override has caught up (see [build]).
  ///
  /// Without this, `alignmentOverride ?? tabXAlign` let the override win the
  /// moment RootScreen supplied one — which is always — so the drag gesture
  /// wrote [tabXAlign] into a value nothing read, and the pill sat frozen under
  /// the finger. Only meaningful when an override is present; a consumer that
  /// passes none keeps the plain `tabXAlign` path and never sets this.
  bool _dragOwnsPill = false;

  @override
  void onBarDragStart(DragStartDetails d) {
    super.onBarDragStart(d);
    if (mounted && alignmentOverride != null) {
      setState(() => _dragOwnsPill = true);
    }
  }

  // Cache fallback indicator color to avoid allocations
  static const _fallbackIndicatorColor =
      Color(0x1AFFFFFF); // white.withValues(alpha: 0.1)

  final GlobalKey _iconLayerKey = GlobalKey();

  // Cached shape to avoid recreation on every animation frame
  late LiquidRoundedSuperellipse _barShape =
      LiquidRoundedSuperellipse(borderRadius: widget.barBorderRadius);

  @override
  void didUpdateWidget(covariant TabIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionSource != widget.positionSource) {
      oldWidget.positionSource?.removeListener(_onPositionChanged);
      widget.positionSource?.addListener(_onPositionChanged);
    }
    updateTabAlignIfNeeded(oldWidget.tabIndex, oldWidget.tabCount);

    // Update cached shape if border radius changes
    if (oldWidget.barBorderRadius != widget.barBorderRadius) {
      _barShape =
          LiquidRoundedSuperellipse(borderRadius: widget.barBorderRadius);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = CupertinoTheme.of(context);
    final indicatorColor = widget.indicatorColor ??
        theme.textTheme.textStyle.color?.withValues(alpha: .1) ??
        _fallbackIndicatorColor;
    // A bar drag in progress (or settling after release) owns the pill; only
    // otherwise does the page-driven override place it. See [_dragOwnsPill].
    final bool driveByDrag = _dragOwnsPill;
    final double selectedAlignment = computeTabAlignment(widget.tabIndex);
    final targetAlignment = driveByDrag
        ? tabXAlign
        : (alignmentOverride ?? selectedAlignment);
    final bool pageDrivenTravel = !driveByDrag &&
        alignmentOverride != null &&
        (alignmentOverride! - selectedAlignment).abs() > 0.001;

    // Hand control back to the override once the page position has caught up to
    // the tab the drag released on, so the pill does not snap back to the old
    // tab for the frames before RootScreen's page animation gets moving.
    if (_dragOwnsPill &&
        !tabIsDragging &&
        alignmentOverride != null &&
        (alignmentOverride! - tabXAlign).abs() < 0.02) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !tabIsDragging) {
          setState(() => _dragOwnsPill = false);
        }
      });
    }

    // AnimatedGlassIndicator multiplies by 2 for the glass superellipse shape,
    // but uses the value directly for the background DecoratedBox.
    final effectiveIndicatorRadius =
        widget.indicatorBorderRadius ?? widget.barBorderRadius;
    final backgroundRadius = effectiveIndicatorRadius * 2; // 64
    final glassRadius =
        effectiveIndicatorRadius; // 32 → becomes 64 after internal *2

    // Lateral sway: the bar body subtly follows the interactive pill during
    // horizontal drags, mimicking iOS 26 bottom bar physics. The SpringBuilder
    // animates the offset back to 0.0 when the drag ends.
    return SpringBuilder(
      spring: GlassSpring.smooth(
        duration: const Duration(milliseconds: 250),
      ),
      value: barSwayOffset,
      builder: (context, swayValue, _) {
        return Transform.translate(
          offset: Offset(swayValue, 0),
          child: LiquidStretch(
            interactionScale: widget.interactionScale,
            stretch: 0.0,
            resistance: 0.08,
            anchorStretch: false, // Tab bars use jelly-follow, not anchored
            child: Listener(
              // Raw pointer events fire BEFORE gesture recognizers and never compete
              // in the gesture arena, so tabIsDown is always set on the very first event.
              onPointerDown: (event) {
                _touch.value = event.localPosition; // AttendEase patch
                if (mounted) setState(() => tabIsDown = true);
              },
              onPointerMove: (event) =>
                  _touch.value = event.localPosition, // AttendEase patch
              // On finger/button lift, clear tabIsDown if not mid-drag.
              // Listener fires regardless of which gesture recognizer won the arena.
              onPointerUp: (_) {
                _touch.value = null; // AttendEase patch
                if (!tabIsDragging && mounted) {
                  setState(() => tabIsDown = false);
                }
              },
              onPointerCancel: (_) {
                _touch.value = null; // AttendEase patch
                if (!tabIsDragging && mounted) {
                  setState(() => tabIsDown = false);
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragDown: onBarDragDown,
                onHorizontalDragStart: onBarDragStart,
                onHorizontalDragUpdate: onBarDragUpdate,
                onHorizontalDragEnd: onBarDragEnd,
                // On cancel (e.g. parent scroll steals the gesture or pointer goes
                // off-screen), tabIsDown is cleared by the Listener when pointer lifts.
                onHorizontalDragCancel: onBarDragCancel,
                onTapDown:
                    onBarTapDown, // DX1: makes jelly visible on desktop taps
                child: VelocitySpringBuilder(
                  // An override is already a settled per-frame position from the
                  // PageController. Feeding it as the spring's *target* (not
                  // smoothing it) keeps the jelly stretch — which reads
                  // `velocity` from this builder — while tracking with no lag.
                  value: driveByDrag
                      ? tabXAlign
                      : (alignmentOverride ?? tabXAlign),
                  springWhenActive: GlassSpring.interactive(),
                  springWhenReleased: GlassSpring.snappy(
                    duration: const Duration(milliseconds: 350),
                  ),
                  // An override is a live gesture by definition, so treat it as
                  // active; this also stops the release spring from fighting the
                  // controller's own settle animation.
                  active: tabIsDragging || alignmentOverride != null,
                  builder: (context, value, velocity, child) {
                    final alignment = Alignment(value, 0);

                    return SpringBuilder(
                      // AttendEase patch: a drop overshoots as it lifts and
                      // dips as it lands.
                      spring: widget.liquidMotion
                          ? GlassSpring.bouncy(
                              duration: const Duration(milliseconds: 380),
                            )
                          : GlassSpring.snappy(
                              duration: const Duration(milliseconds: 300),
                            ),
                      // Keep thickness active while:
                      //  - tabIsDown (tap pressed, 420 ms window for spring travel), OR
                      //  - the spring still has meaningful separation from target.
                      // Threshold 0.05 (was 0.10) catches the full deceleration tail.
                      //  - AttendEase patch: under [liquidMotion], a page is
                      //    carrying the pill to another tab, so it lifts for
                      //    the trip as it does under a finger.
                      value: widget.visible &&
                              (tabIsDown ||
                                  (widget.liquidMotion &&
                                      (targetAlignment - selectedAlignment)
                                              .abs() >
                                          0.04) ||
                                  (alignment.x - targetAlignment).abs() > 0.05)
                          ? 1.0
                          : 0.0,
                      builder: (context, thickness, child) {
                        // Lazy evaluation optimization: skip expensive calculations when hidden
                        if (thickness < 0.01 &&
                            !widget.visible &&
                            widget.maskingQuality == MaskingQuality.high) {
                          // Fast path: indicator is hidden, render simple layout
                          return Container(
                            height: widget.barHeight,
                            decoration: ShapeDecoration(
                              shape: _barShape,
                            ),
                            child: AdaptiveGlass.grouped(
                              quality: widget.quality,
                              platformViewBackdrop: widget.platformViewBackdrop,
                              shape: _barShape,
                              child: Container(
                                padding: widget.tabPadding,
                                child: widget.childUnselected,
                              ),
                            ),
                          );
                        }

                        // Switch rendering mode based on masking quality
                        Widget bar(double? dropStretch) {
                          switch (widget.maskingQuality) {
                            case MaskingQuality.off:
                              return _buildSimpleMode(
                                alignment: alignment,
                                thickness: thickness,
                                velocity: velocity,
                                dropStretch: dropStretch,
                                pageDrivenTravel: pageDrivenTravel,
                                backgroundRadius: backgroundRadius,
                                glassRadius: glassRadius,
                                indicatorColor: indicatorColor,
                              );

                            case MaskingQuality.high:
                              return _buildHighQualityMode(
                                alignment: alignment,
                                thickness: thickness,
                                velocity: velocity,
                                dropStretch: dropStretch,
                                // Must match the transform every
                                // AnimatedGlassIndicator below applies, or the
                                // icon clip would deform differently from the
                                // pill it is cut out of.
                                jellyTransform: dropStretch != null
                                    ? DraggableIndicatorPhysics
                                        .buildDropTransform(dropStretch)
                                    : DraggableIndicatorPhysics
                                        .buildJellyTransform(
                                        velocity: Offset(velocity, 0),
                                        maxDistortion: 0.8,
                                        velocityScale: 10,
                                        stretchAlongMotion: true,
                                      ),
                                backgroundRadius: backgroundRadius,
                                glassRadius: glassRadius,
                                indicatorColor: indicatorColor,
                              );
                          }
                        }

                        if (!widget.liquidMotion) return bar(null);
                        // AttendEase patch: the stretch chases the pill's speed
                        // on a loose spring. It lags the start, and swings past
                        // zero once the pill stops: the wobble.
                        return SpringBuilder(
                          spring: GlassSpring.bouncy(
                            duration: const Duration(milliseconds: 440),
                            extraBounce: 0.4,
                          ),
                          value: velocity.abs(),
                          builder: (context, stretch, _) => bar(stretch),
                        );
                      },
                    ); // SpringBuilder (thickness)
                  }, // VelocitySpringBuilder builder
                ), // VelocitySpringBuilder
              ), // GestureDetector
            ), // Listener
          ), // LiquidStretch
        ); // Transform.translate
      }, // SpringBuilder builder (sway)
    ); // SpringBuilder (sway)
  }

  /// Wraps the bar pill with a light-mode drop shadow using inverse clipping.
  ///
  /// Builds a standalone shadow widget for the tab pill.
  ///
  /// Rendered as a SIBLING in the parent Stack, BELOW the glass pill,
  /// so it doesn't interfere with the blend group compositing.
  /// Returns null in dark mode or when no shadow is configured.
  Widget? buildShadowOverlay(BuildContext context) {
    final isDark = CupertinoTheme.of(context).brightness == Brightness.dark;
    if (isDark) return null;

    final effectiveSettings = InheritedLiquidGlass.ofOrDefault(context);
    final shadows = effectiveSettings.effectiveShadow;
    if (shadows.isEmpty) return null;

    return IgnorePointer(
      child: ClipPath(
        clipBehavior: Clip.antiAlias,
        clipper: _InverseBarClipper(_barShape),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.barBorderRadius),
            boxShadow: shadows,
          ),
        ),
      ),
    );
  }

  /// Wraps [child] in a [GlassGlow] sensor if the resolved glow color is
  /// non-transparent. When [GlassInteractionBehavior.none] or [scaleOnly] is
  /// active, the parent passes [Colors.transparent] — we skip the wrapper
  /// entirely to avoid three extra widget/render-object allocations per frame.
  Widget _wrapWithGlow({required Widget child}) {
    final effectiveColor =
        widget.interactionGlowColor ?? const Color(0x1FFFFFFF);
    // AttendEase patch: [liquidMotion] lights the glass with a [TouchLight].
    if (effectiveColor.a == 0 || widget.liquidMotion) return child;
    return GlassGlow(
      clipper: ShapeBorderClipper(shape: _barShape),
      glowColor: effectiveColor,
      glowRadius: widget.interactionGlowRadius,
      glowBlurRadius: widget.interactionGlowBlurRadius,
      glowSpreadRadius: widget.interactionGlowSpreadRadius,
      glowOpacity: widget.interactionGlowOpacity,
      child: child,
    );
  }

  /// Builds simple rendering mode without masking (MaskingQuality.off).
  ///
  /// Only renders tabs once without dual-layer masking. Maximum performance.
  Widget _buildSimpleMode({
    required Alignment alignment,
    required double thickness,
    required double velocity,
    required double? dropStretch,
    required bool pageDrivenTravel,
    required double backgroundRadius,
    required double glassRadius,
    required Color indicatorColor,
  }) {
    // A slow page drag can keep the spring at rest while the pill is travelling.
    // Give only that low-speed/low-thickness window a glass visibility floor;
    // fade the floor out continuously as either motion or jelly thickness rises
    // so the normal fast-swipe and tap paths hand off without a flash.
    const double slowVelocityFull = 0.35;
    const double slowVelocityNone = 0.9;
    final double velocityProgress = ((velocity.abs() - slowVelocityFull) /
            (slowVelocityNone - slowVelocityFull))
        .clamp(0.0, 1.0);
    final double slowVelocityFloor = 1.0 -
        velocityProgress * velocityProgress * (3.0 - 2.0 * velocityProgress);
    final double slowRimVisibility =
        !pageDrivenTravel || tabIsDown ? 0.0 : slowVelocityFloor;
    final double glassVisibility = math.max(thickness, slowRimVisibility);
    final bool forceRim = glassVisibility > thickness + 0.001;
    final double glassVelocity = glassVisibility > 0.0
        ? velocity * (thickness / glassVisibility)
        : velocity;
    return SizedBox(
      height: widget.barHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: _wrapWithGlow(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Glass background (Cached to prevent blur re-rasterization on pill drag)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: AdaptiveGlass.grouped(
                        quality: widget.quality,
                        platformViewBackdrop: widget.platformViewBackdrop,
                        shape: _barShape,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),

                  // Unselected icons — always visible, all tabs in unselected style.
                  // The glass indicator refracts this layer as the pill moves over it.
                  Positioned.fill(
                    child: Container(
                      padding: widget.tabPadding,
                      child: widget.childUnselected,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // AttendEase patch: the resting chip, painted unconditionally.
          //
          // This branch used to carry ONE indicator, gated on `thickness > 0.05`
          // — and that gate is what made the pill vanish for the length of every
          // page swipe.
          //
          // `thickness` is the jelly spring, and it only rises when the pill has
          // *catching up* to do: see the SpringBuilder above, which asks for 1.0
          // only while `tabIsDown` or while the spring is more than 0.05 from
          // `targetAlignment`. A page-driven [alignmentOverride] satisfies
          // neither. `tabIsDown` is false because the finger is on the page, not
          // on the bar; and the override is fed to the VelocitySpringBuilder as
          // its target with `active: true`, so it tracks with no lag and the
          // separation never opens up. Both terms false → thickness 0 → no pill,
          // for the whole gesture, in a single frame. That is the hard cut.
          //
          // [MaskingQuality.high] never showed the bug because it paints the
          // chip and the lens as two separate passes and only the lens is gated.
          // This mirrors that split, so both modes now paint a pill under the
          // same condition — which is also what keeps the `.off`/`.high` swap
          // mid-slide invisible.
          //
          // Keyed so a test can assert the pill's presence directly rather than
          // inferring it from a decoration.
          if (widget.visible)
            AnimatedGlassIndicator(
              key: const Key('nav_selection_pill'),
              velocity: velocity,
              itemCount: widget.tabCount,
              alignment: alignment,
              thickness: thickness,
              quality: widget.quality,
              indicatorColor: indicatorColor,
              isBackgroundIndicator: false,
              paintBackground: true,
              paintGlass: false,
              innerBlur: widget.innerBlur,
              borderRadius: thickness < 1 ? backgroundRadius : glassRadius,
              padding: const EdgeInsets.all(4),
              expansion: widget.indicatorExpansion,
              settings: widget.indicatorSettings,
              stretchAlongMotion: true, // AttendEase patch
              dropStretch: dropStretch, // AttendEase patch
              staticPill: widget.staticIndicator, // AttendEase patch
              retainTint: widget.retainIndicatorTint,
              backgroundKey: widget.platformViewBackdrop
                  ? _iconLayerKey
                  : widget.backgroundKey,
            ),

          // Keep the existing rim visible for slow page drags without changing
          // the spring thickness that drives every other pill animation.
          //
          // AttendEase patch: skipped entirely under [staticIndicator] — the
          // chip above is holding the pill for the whole gesture, and this pass
          // is the one that would repaint it as a flat tinted body on a
          // shader-free renderer.
          if (widget.visible &&
              !widget.staticIndicator &&
              (thickness > 0.05 || forceRim))
            AnimatedGlassIndicator(
              velocity: forceRim ? glassVelocity : velocity,
              itemCount: widget.tabCount,
              alignment: alignment,
              thickness: thickness,
              quality: widget.quality,
              indicatorColor: indicatorColor,
              isBackgroundIndicator: false,
              paintBackground: false,
              paintGlass: true,
              innerBlur: widget.innerBlur,
              borderRadius: thickness < 1 ? backgroundRadius : glassRadius,
              padding: const EdgeInsets.all(4),
              expansion: widget.indicatorExpansion,
              settings: widget.indicatorSettings,
              glassVisibilityOverride: forceRim ? glassVisibility : null,
              pinchStrength: widget.indicatorPinchStrength,
              stretchAlongMotion: true, // AttendEase patch
              dropStretch: dropStretch, // AttendEase patch
              backgroundKey: widget.platformViewBackdrop
                  ? _iconLayerKey
                  : widget.backgroundKey,
            ),

          // Selected layer — reveals the selected tab in its vibrant style
          // inside the pill's footprint. Below the pill there is only
          // `childUnselected`, so without this nothing is ever selected-styled
          // in `.off` mode.
          //
          // AttendEase patch: laid out at the FULL bar width and clipped to the
          // pill, rather than shrunk into one tab's slot.
          //
          // `selectedTabBuilder` returns a full-width `Row` of `tabCount`
          // `Expanded` children — see `_buildSelectedTabs` in
          // `tab_bar_bottom_layout.dart`, and see [_buildHighQualityMode] below,
          // which consumes it that way. This branch instead wrapped it in
          // `FractionallySizedBox(widthFactor: 1 / tabCount)`, squeezing all
          // three tabs into a third of the bar: three icons and three labels
          // piled on top of each other inside the pill. Nobody saw it while
          // `maskingQuality` was pinned to `.high`; it appeared the moment the
          // app started dropping to `.off` mid-slide.
          //
          // Clipping is what keeps exactly one label legible per tab. Because
          // the row is full width, every selected item lands precisely over its
          // unselected twin in `childUnselected` — same word, same place — so
          // the clip can travel with the pill without two *different* labels
          // ever overlapping. That is also what makes the `.off`/`.high` swap
          // invisible: both modes now reveal the same full-width row through the
          // same [JellyClipper] geometry, at the same `alignment` and
          // `thickness`. The jelly transform is left off here — deforming the
          // path is the cost `.off` exists to avoid, and at rest (`thickness`
          // 0) the clip is simply the tab slot, which is what keeps the
          // selected tab vibrant when no pill is drawn at all.
          if (widget.visible)
            Positioned.fill(
              child: IgnorePointer(
                child: ClipPath(
                  clipBehavior: Clip.antiAlias,
                  clipper: JellyClipper(
                    itemCount: widget.tabCount,
                    alignment: alignment,
                    thickness: thickness,
                    expansion: widget.indicatorExpansion
                        .resolve(Directionality.of(context)),
                    transform: Matrix4.identity(),
                    borderRadius:
                        thickness < 1 ? backgroundRadius : glassRadius,
                  ),
                  child: Container(
                    padding: widget.tabPadding,
                    height: widget.barHeight,
                    child: widget.selectedTabBuilder(
                        context, thickness, alignment),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Builds high quality rendering mode with jelly masking (MaskingQuality.high).
  ///
  /// Dual-layer rendering with ClipPath for "magic lens" effect.
  Widget _buildHighQualityMode({
    required Alignment alignment,
    required double thickness,
    required double velocity,
    required double? dropStretch,
    required Matrix4 jellyTransform,
    required double backgroundRadius,
    required double glassRadius,
    required Color indicatorColor,
  }) {
    // AttendEase patch: a drop keeps one shape, so its lens is not re-rasterised
    // each time the lift crosses 1.
    final double pillRadius =
        dropStretch != null || thickness < 1 ? backgroundRadius : glassRadius;
    return SizedBox(
      height: widget.barHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: _wrapWithGlow(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // 1. Glass Background (Blur / Frosted Glass Layer — Cached)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: AdaptiveGlass.grouped(
                        quality: widget.quality,
                        platformViewBackdrop: widget.platformViewBackdrop,
                        shape: _barShape,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),

                  // AttendEase patch: the light under the finger, over the glass
                  // and under everything else.
                  if (widget.liquidMotion &&
                      (widget.interactionGlowColor?.a ?? 0) > 0)
                    Positioned.fill(
                      child: TouchLight(
                        touch: _touch,
                        color: widget.interactionGlowColor!,
                        radius: widget.barHeight * widget.interactionGlowRadius,
                      ),
                    ),

                  // 1.5. Solid Indicator Background (drawn below icons so selected icons are vibrant)
                  //
                  // AttendEase patch: keyed to match the `.off` branch's resting
                  // chip, so `find.byKey(Key('nav_selection_pill'))` locates the
                  // pill in either masking mode and a swap between them cannot
                  // silently drop it.
                  AnimatedGlassIndicator(
                    key: const Key('nav_selection_pill'),
                    velocity: velocity,
                    itemCount: widget.tabCount,
                    alignment: alignment,
                    thickness: thickness,
                    quality: widget.quality,
                    indicatorColor: indicatorColor,
                    isBackgroundIndicator: false,
                    paintBackground: true,
                    paintGlass: false,
                    innerBlur: widget.innerBlur,
                    borderRadius:
                        pillRadius,
                    padding: const EdgeInsets.all(4),
                    expansion: widget.indicatorExpansion,
                    settings: widget.indicatorSettings,
                    stretchAlongMotion: true, // AttendEase patch
                    dropStretch: dropStretch, // AttendEase patch
                    staticPill: widget.staticIndicator, // AttendEase patch
                    retainTint: widget.retainIndicatorTint,
                    backgroundKey: widget.platformViewBackdrop
                        ? _iconLayerKey
                        : widget.backgroundKey,
                  ),

                  // 2. Icon Content Layer (Unselected + Selected combined for refraction)
                  Positioned.fill(
                    child: RepaintBoundary(
                      key: _iconLayerKey,
                      child: Stack(
                        children: [
                          // Unselected (inverse clipped — visible OUTSIDE pill)
                          ClipPath(
                            clipBehavior: Clip.antiAlias, // AttendEase patch
                            clipper: JellyClipper(
                              itemCount: widget.tabCount,
                              alignment: alignment,
                              thickness: thickness,
                              expansion: widget.indicatorExpansion
                                  .resolve(Directionality.of(context)),
                              transform: jellyTransform,
                              borderRadius: pillRadius,
                              inverse: true,
                            ),
                            child: Container(
                              padding: widget.tabPadding,
                              height: widget.barHeight,
                              child: widget.childUnselected,
                            ),
                          ),
                          // Selected (forward clipped — visible INSIDE pill)
                          ClipPath(
                            clipBehavior: Clip.antiAlias, // AttendEase patch
                            clipper: JellyClipper(
                              itemCount: widget.tabCount,
                              alignment: alignment,
                              thickness: thickness,
                              expansion: widget.indicatorExpansion
                                  .resolve(Directionality.of(context)),
                              transform: jellyTransform,
                              borderRadius: pillRadius,
                            ),
                            child: Container(
                              padding: widget.tabPadding,
                              height: widget.barHeight,
                              child: widget.selectedTabBuilder(
                                  context, thickness, alignment),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 3. Moving Glass Indicator Layer — on top so it refracts
          // the merged icon RepaintBoundary AND the glow beneath it.
          //
          // AttendEase patch: omitted under [staticIndicator], for the same
          // reason as the `.off` branch's rim pass — on a shader-free renderer
          // this lens is a flat tinted body that covers the icon layer instead
          // of refracting it.
          if (!widget.staticIndicator)
            AnimatedGlassIndicator(
              velocity: velocity,
              itemCount: widget.tabCount,
              alignment: alignment,
              thickness: thickness,
              quality: widget.quality,
              indicatorColor: indicatorColor,
              isBackgroundIndicator: false,
              paintBackground: false,
              paintGlass: true,
              borderRadius: pillRadius,
              padding: const EdgeInsets.all(4),
              expansion:
                  widget.indicatorExpansion.resolve(Directionality.of(context)),
              settings: widget.indicatorSettings,
              pinchStrength: widget.indicatorPinchStrength,
              // AttendEase patch
              shadows: dropStretch == null
                  ? null
                  : widget.indicatorSettings?.shadow,
              stretchAlongMotion: true, // AttendEase patch
              dropStretch: dropStretch, // AttendEase patch
              backgroundKey: widget.platformViewBackdrop
                  ? _iconLayerKey
                  : widget.backgroundKey,
            ),
        ],
      ),
    );
  }
}

/// Clips out the interior of a bar shape, leaving only the exterior.
/// Used to prevent bar drop shadows from bleeding under translucent glass.
class _InverseBarClipper extends CustomClipper<Path> {
  const _InverseBarClipper(this.shape);

  final LiquidRoundedSuperellipse shape;

  @override
  Path getClip(Size size) {
    final rect = Offset.zero & size;
    final shapePath = shape.getOuterPath(rect);
    final outerRect = rect.inflate(50.0);
    final outerPath = Path()..addRect(outerRect);
    return Path.combine(PathOperation.difference, outerPath, shapePath);
  }

  @override
  bool shouldReclip(_InverseBarClipper oldClipper) => oldClipper.shape != shape;
}
