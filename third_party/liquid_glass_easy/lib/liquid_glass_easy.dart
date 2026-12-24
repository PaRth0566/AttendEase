export 'package:liquid_glass_easy/src/widgets/liquid_glass_view.dart';
// The classic, position-driven lens config (`LiquidGlass`,
// `LiquidGlassGeometry`, `LiquidGlassBehavior`) is intentionally NOT
// exported: it is the package's internal engine. App developers use
// `LiquidGlassLens` (the layout-driven lens-anywhere widget) instead.
// The shared styling descriptor (shape + appearance + refraction) used
// across the lens, the LiquidGlass config and the components.
export 'package:liquid_glass_easy/src/widgets/liquid_glass_style.dart'
    show LiquidGlassStyle;

// ── Lens-anywhere API ───────────────────────────────────────
// Layout-driven lens widget: place it anywhere in the tree. Works
// standalone on Impeller (no background needed); inside a
// LiquidGlassView's `child` it also refracts the captured background
// on Skia / Web.
export 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_lens.dart'
    show LiquidGlassLens;
// Batch: wrap a subtree and let every LiquidGlassLens inside it share ONE
// read of the backdrop — the same glass, any number of them, at the cost of
// a single lens. Members must not overlap each other.
export 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_batch.dart'
    show LiquidGlassBatch, LiquidGlassBatchMode;
// Blender: wrap a subtree and merge 2–6 descendant LiquidGlassLens
// widgets into one smooth metaball glass surface.
export 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_blender.dart'
    show LiquidGlassBlender;
export 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_shaders.dart'
    show LiquidGlassShaders;
// Renderer switches: `LiquidGlassEngine.liteGlassOnSkia` and
// `liteGlassOnImpeller` put every lens on the shader-free lite glass.
export 'package:liquid_glass_easy/src/widgets/liquid_glass_engine.dart'
    show LiquidGlassEngine;
// Configuration: how glass blurs, in a batch and out of one, and how a batch
// shares its read.
export 'package:liquid_glass_easy/src/widgets/liquid_glass_configuration.dart'
    show LiquidGlassConfiguration, LiquidGlassBlurMethod;
// Lite: the shader-free glass — frost, tint and a painted rim
// — for surfaces that are not lenses, and what every lens wears under the
// engine switches above and `LiquidGlassStyle.liteGlass`.
export 'package:liquid_glass_easy/src/widgets/components/liquid_glass_lite.dart'
    show LiquidGlassLite;

export 'package:liquid_glass_easy/src/controllers/liquid_glass_controller.dart';
export 'package:liquid_glass_easy/src/controllers/liquid_glass_view_controller.dart';

// Adaptivity: glass tint + content color flip with the background behind
// the lens (LiquidGlassStyle.adaptivity + LiquidGlassView.adaptiveSampling).
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_adaptivity.dart'
    show
        LiquidGlassAdaptivity,
        LiquidGlassAdaptiveSampling,
        LiquidGlassAdaptivityLink,
        LiquidGlassAdaptivityController,
        LiquidGlassBrightnessFallback,
        LiquidGlassSystemChrome;
// Adaptive area: an invisible region that samples once and drives the
// verdict for every adaptive widget inside it (the group form of
// adaptivity — no link wiring needed).
export 'package:liquid_glass_easy/src/widgets/components/liquid_glass_adaptive_area.dart'
    show LiquidGlassAdaptiveArea, LiquidGlassAdaptiveAreaScope;
// The two clip helpers are shared between the widget-level clip and the
// render object's own, so they are library-wide but not API.
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_shape.dart'
    hide
        liquidGlassOutlinePath,
        liquidGlassUsesExactClipPath,
        LiquidGlassLitShape;
// Custom glyphs: the builder every icon slot accepts (SVG, PNG,
// CustomPaint) and the state it is handed — resolved color, box size,
// and whether this layer draws the selected state.
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_glyph.dart'
    show
        LiquidGlassGlyph,
        LiquidGlassGlyphBuilder,
        LiquidGlassLabel,
        LiquidGlassLabelBuilder;
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_light.dart';
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_refresh_rate.dart';
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_position.dart';
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_spring.dart';
// How a surface answers a finger. LiquidGlassTouch is the group; today it
// carries the flex — press a lens and it compresses, drag it and it
// elongates along the pull while pinching in the cross axis, four edges
// sprung independently and anchored at the grab point.
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_touch.dart';
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_flex.dart'
    show
        LiquidGlassFlex,
        LiquidGlassFlexDeform,
        LiquidGlassFlexAdvanced,
        // Debug-only A/B for the stretched outline;        LiquidGlassFlexOutline,
        debugLiquidGlassFlexOutline;
export 'package:liquid_glass_easy/src/widgets/components/liquid_glass_shadow.dart'
    show LiquidGlassShadow;
export 'package:liquid_glass_easy/src/widgets/utils/liquid_glass_lens_motion.dart'
    show LiquidGlassLensMotion, LiquidGlassLensMotionSpec;
// Tab items + the side-floating action that pairs with the tab bar.
// The tab bar widget itself lives below, in the bottom_nav_bar export.
export 'package:liquid_glass_easy/src/widgets/components/liquid_glass_tab_item.dart'
    show LiquidGlassTabBarItem, LiquidGlassTabBarAction;
// Tab bar: only the single drop-in [LiquidGlassTabBar] is
// public. The lower-level building blocks (shell / capsule / static
// pill / layout) and the animated pieces are hidden — the drop-in
// widget supersedes them for app developers.
export 'package:liquid_glass_easy/src/widgets/components/bottom_nav_bar/liquid_glass_tab_bar.dart'
    show
        LiquidGlassTabBar,
        LiquidGlassPillMode,
        LiquidGlassTabItemStyle,
        LiquidGlassTabPillStyle,
        LiquidGlassTabMagnifierPillStyle,
        LiquidGlassTabPillBehavior,
        LiquidGlassTabBarSwell;

// ── Internal / showcase-only / animation-in-progress ───────
// The following are intentionally NOT exported:
//   • liquid_glass_control_tile.dart — showcase-only demo widget,
//     not a generic developer component.
//   • liquid_glass_segmented.dart (LiquidGlassSegmented + styles),
//     liquid_glass_app_icon.dart (LiquidGlassAppIcon) and
//     liquid_glass_dock.dart (LiquidGlassDock) — intentionally not
//     exported; the example still imports them directly from 'src'.
//   • liquid_glass_segmented_control.dart,
//     liquid_glass_morph_segmented.dart, liquid_glass_morph_pill.dart —
//     they animate, and these stay hidden until their motion work is
//     finalized. (The slider/toggle now expose finished drop-in widgets
//     — see the exports above — while their low-level builders remain
//     internal.)
//   • the lower-level bottom-nav building blocks and the animated
//     tab bar / bottom nav shells, including the dual-pipeline
//     [LiquidGlassAnimatedNavBar] — it is internal machinery that
//     [LiquidGlassTabBar] builds via buildGlassPillBar; configure
//     it through [LiquidGlassTabBar] instead.
// The example app still drives all of these in its showcase and
// imports them directly from 'src' (with an implementation_imports
// ignore) instead of relying on the public barrel.
