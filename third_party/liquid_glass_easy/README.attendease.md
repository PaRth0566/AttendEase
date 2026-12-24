# Vendored `liquid_glass_easy`

Upstream: `liquid_glass_easy` **5.2.0** from pub.dev (MIT). `lib/`, the licence,
the changelog and the pubspec are copied; examples and showcases are not. Files
the tab bar does not need are left out too: the other components (sliders,
switches, dialogs, sheets, buttons, scaffold, morphs) and their shaders.

AttendEase uses one widget from it, `LiquidGlassTabBar`, through
`lib/widgets/jelly_nav_bar.dart`. Every edit is tagged `AttendEase patch`.

| Change | Why |
| --- | --- |
| `LiquidGlassTabBar.capsule` | Draws our own glass where the package draws its capsule, at the size the swell gives it that frame. With it set, the resting pill goes **under** the icons. Upstream paints it over them, which dulls a dark pill's selected colour. |
| `LiquidGlassTabBar.positionSource` | Lets the pill ride a page swipe. Upstream only moves on taps, drags and a new `selectedIndex`. |
| `LiquidGlassTabBar.haptics` | Upstream always vibrates on a new selection. The app has its own vibrations and a setting for them. |
| `LiquidGlassShaders.ensureLoaded` and `pubspec.yaml` | Only the two shaders a tab bar uses on Impeller phones are bundled. The blender, desktop and Skia ones are left out, so `LiquidGlassBlender` does not work in this copy. |

`positionSource` has one rule to keep in mind: after a tap the pill goes first
and the page follows, so the source is ignored until it reaches the tab the pill
was sent to (`_sourceTrails`). Without that the page would drag the pill back.

To upgrade: copy the new `lib/` over this one, redo the tagged edits, then delete
what `liquid_glass_tab_bar.dart` no longer reaches and its lines in
`liquid_glass_easy.dart`.
