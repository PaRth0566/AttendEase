# Vendored `liquid_glass_widgets`

Upstream: `liquid_glass_widgets` **0.18.4** from pub.dev, copied verbatim except
for the patch below. Wired in by `dependency_overrides` in the root
`pubspec.yaml`; the `^0.18.4` entry under `dependencies` is what the override
replaces, so both move together on an upgrade.

Only `lib/`, `shaders/`, `pubspec.yaml`, `analysis_options.yaml` and the licence
and changelog are vendored — the upstream `example/`, `scripts/` and
`test_clip.dart` are not needed to build against it.

The unreferenced internal `MultiShaderBuilder` and the generated
`new_scene_sdf.txt` are omitted. The shader sources and SDF generator are kept.

## The patch

The nav bar's selection pill deformed the wrong way while travelling.
`DraggableIndicatorPhysics.buildJellyTransform` squashes the indicator **along**
its direction of motion and stretches it across — the inverse of conventional
squash-and-stretch, where a moving object elongates along its path. For a pill
crossing a tab bar the difference is not subtle: the squash coefficient is 0.5
against the stretch's 0.3, and on AttendEase's full-width Dashboard→Profile trip
the spring saturates the distortion clamp, so the pill necked down to 0.6× width
and sprang back on arrival. Measured off a screen recording, 181 px at rest
against ~95 px at peak. That reads as the pill leaving and reappearing rather
than sliding.

The two constants that drive it (`maxDistortion: 0.8`, `velocityScale: 10`) are
literals at the call sites with no parameter on `GlassTabBar` reaching them, so
there is no way to change this from outside the package.

Every edit is tagged `AttendEase patch` — `grep -rn "AttendEase patch" lib/` finds
all of them. There are six, in three files:

| File | Change |
| --- | --- |
| `lib/utils/draggable_indicator_physics.dart` | Adds `stretchAlongMotion` to `buildJellyTransform`. Default `false` reproduces upstream exactly; `true` elongates by `1 + 0.3·d` along the path and takes the perpendicular scale as the reciprocal, so the shape holds its area. |
| `lib/widgets/shared/animated_glass_indicator.dart` | Adds a `stretchAlongMotion` field (default `false`) and forwards it to the transform. |
| `lib/widgets/surfaces/shared/tab_bar_bottom_internal.dart` | Passes `true` at five sites: the `JellyClipper` transform and all four `AnimatedGlassIndicator` constructions. |

Nothing else in the package changes behaviour, because the flag defaults to
`false` everywhere it is not passed — `GlassSlider`, `GlassSegmentedControl` and
the searchable bar are all untouched.

Area conservation is the part not to "simplify" later. Merely swapping
upstream's two coefficients was the first attempt: it put `-0.5` on the height,
which flattened a ~50 px pill to 30 px and left the icon inside it standing
proud at top and bottom — a stretched band rather than a moving pill.
`test/nav_pill_jelly_test.dart` pins both the direction and the area.

**The four sites in `tab_bar_bottom_internal.dart` must agree.** The transform is
applied both to the pill and, via `JellyClipper`, to the icon layer that is cut
out of it. If they disagree the icon window deforms differently from the pill it
is supposed to sit inside, and the selected icon clips against its own pill.

## The second patch — `alignmentOverride` (interactive tab slide)

`GlassTabBar` could only place the pill at a discrete tab index, so nothing
could drive it from a continuous page-scroll position. This adds an **additive**
`double? alignmentOverride` (in `[-1, 1]`) that, when non-null, wins over the
discrete `tabIndex` and lets `RootScreen`'s `PageController` move the pill frame
for frame with the sliding screens. Every existing call site keeps working
untouched because it defaults to `null`.

Tagged `AttendEase patch`. Four files, all additive:

| File | Change |
| --- | --- |
| `lib/widgets/surfaces/shared/tab_bar_drag_gesture_mixin.dart` | Adds abstract getter `double? get alignmentOverride => null;` and an early-return guard in `updateTabAlignIfNeeded` so a stale index cannot yank the pill mid-override. |
| `lib/widgets/surfaces/shared/tab_bar_bottom_internal.dart` | `TabIndicator` gains the `alignmentOverride` field; `TabIndicatorState` overrides the getter, feeds it as `targetAlignment`, and passes it as the `VelocitySpringBuilder` `value` with `active: … \|\| alignmentOverride != null`. The spring is **not** bypassed — it still computes the `velocity` the jelly stretch reads. |
| `lib/widgets/surfaces/shared/tab_bar_bottom_layout.dart` | Threads `alignmentOverride` from the layout to `TabIndicator`. |
| `lib/widgets/surfaces/glass_tab_bar.dart` | Threads `alignmentOverride` through `GlassTabBar.bottom` → `this._` → `TabBarBottomLayout`. `GlassTabBar.searchable` does not use it. |

### `alignmentOverride` vs. the bar's own drag gesture

The override as first written (`alignmentOverride ?? tabXAlign`) won
*unconditionally*, and `RootScreen` always supplies one — so the bar's built-in
drag gesture, which only ever writes `tabXAlign`, wrote into a value nothing
read. Dragging the pill along the bar did nothing visible; it snapped only at
release (via `notifyTabChanged`). `test/nav_pill_drag_test.dart` (in the app,
not the package) pins the fix.

`TabIndicatorState` now carries a `_dragOwnsPill` flag, set when a bar drag
starts *while an override is present*. While set, the pill is driven by
`tabXAlign` (finger) and the override is ignored; both `targetAlignment` and the
`VelocitySpringBuilder` `value` route through it. On release the flag lingers
through the settle and clears in `build` once the override has converged to the
released tab (`|override − tabXAlign| < 0.02`), so the page-follow resumes with
no snap-back. Consumers that pass no override never set the flag and keep the
plain `tabXAlign` path.

## The third patch — the resting pill in `MaskingQuality.off`

The selection pill vanished for the whole length of every page swipe. Icon and
label kept their selected blue; only the capsule went. It returned, animated,
once the page settled. Slow drags made it obvious — 2.7 s with no pill — but it
happened on every swipe.

`.off` mode carried **one** `AnimatedGlassIndicator`, gated on `thickness > 0.05`.
`thickness` is the jelly spring, and the `SpringBuilder` above only asks for
`1.0` while `tabIsDown || (alignment.x − targetAlignment).abs() > 0.05`. A
page-driven `alignmentOverride` satisfies neither term: `tabIsDown` is false
because the finger is on the page rather than the bar, and the override is fed
to the `VelocitySpringBuilder` as its *target* with `active: true`, so it tracks
with no lag and that 0.05 separation never opens. Both terms false → `thickness`
0 → the sole indicator not built. A hard cut, in one frame.

`.high` never showed it because it paints the chip and the lens as two separate
passes and gates only the lens. `.off` now mirrors that split: an
**unconditional** background chip (`paintBackground: true, paintGlass: false`)
plus the travelling lens still gated on `thickness`. Both modes therefore paint
a pill under the same condition, which is also what keeps the `.off`/`.high`
swap invisible mid-slide.

This interacts directly with the second patch: **it is `alignmentOverride` that
makes `thickness` stay at zero.** A consumer driving the bar by discrete
`tabIndex` never hits this, which is why upstream does not. If the override is
ever removed, the gate becomes harmless again — but leave the split in, since it
costs one widget at rest and removes the coupling entirely.

Both chips carry `Key('nav_selection_pill')` so a test can assert the pill's
presence directly rather than inferring it from a decoration.
`test/bottom_nav_pill_test.dart` (in the app) drives a real `PageView` and
asserts mid-gesture, which is the only place this reproduces —
`pumpAndSettle` with the finger down hides it.

## The fourth patch — `liquidMotion` (the pill as a drop of water)

`GlassTabBar.bottom(liquidMotion: true)` changes how the pill moves. It defaults
to `false`, which leaves every other caller as it was.

- The pill lifts into its lens for the whole of a page-driven trip, not only
  under a finger. A page-driven position tracks with no lag, so without this the
  lift never fires on a page swipe (see the third patch).
- `DraggableIndicatorPhysics.buildDropTransform` replaces the velocity jelly.
  Its input is the pill's speed put through a loose spring, so the stretch lags
  the start and swings past zero at the end. That swing is the wobble. Area is
  conserved, as in the first patch.
- The lift itself runs on a bouncier spring.

### What keeps it cheap

These are not style choices. Each one removes work that ran on every frame.

- **`DropPlacement`** (new file) moves the pill by transform. Upstream moves it
  through layout, and any `layout()` call has a lens re-rasterise its shape. It
  must stay a compositing layer: on Impeller the package's `standard` lens draws
  itself in the wrong place if the transform is on its own canvas.
- **`LensMotion`** (same file) has the lens repaint in the frame that moved it.
  Left alone it finds out while compositing, and draws one frame behind.
- **`positionSource`** takes the page position as a `ValueListenable`. Only the
  pill listens, so a swipe does not rebuild the bar. `alignmentOverride` still
  works and still rebuilds it.
- The selected tab items are built once per bar, not once per spring tick.
- `MaskingQuality.high` clips its two icon rows with `Clip.antiAlias`, not
  `Clip.antiAliasWithSaveLayer`. That was two offscreen layers for every frame
  the page scrolled. This one applies to every caller.

### The shadow

`CapsuleShadowPainter` (new file) draws the shadow of the bar, the lifted pill
and the app's "Add record" button as one blurred rounded rectangle. The
renderer's own shadow blurs the glass's shape through offscreen layers whenever
the page under it scrolls, so `GlassNavTheme` passes `shadow: const []` to turn
it off.

## The fifth patch — `LensOptics` (the lens)

`LiquidGlassSettings.optics` swaps the renderer's refraction and edge lighting
for our own. It is null by default, which leaves upstream's in charge.

Upstream pulls the page by up to a hundred pixels at the rim, so the edge shows
a second copy of something else. `LensOptics` pulls it by a few, by the square of
the slope, so every pixel moves less than its neighbour outside it: shapes
stretch toward the rim and stay whole. Keep `bend` under about half of
`thickness`, or the edge starts to mirror. Then come the lit line around the
edge, the dark band inside it that shows clear glass on white, thin-film colour,
and light pooled on the far side. Colour splitting is held to the rounded ends,
because along the flat top and bottom it streaks the labels.

- The shader is `liquid_glass_final_render.frag`, slots 21-27.
- With optics the curved edge is measured in logical pixels. Upstream's is in
  physical ones, so its glass is thinner on a denser screen.
- With optics the edge keeps its width while the lens fades. Its shape is
  therefore rasterised once, not on every frame of the lift.
- Under `liquidMotion` the light turns around the edge as the pill travels.

### The touch light

`TouchLight` (new file) lights the glass under the finger, below the icons. The
package's `GlassGlow` paints over them and washes their colour out, so
`liquidMotion` uses this instead.

### Phones without the lens

`staticIndicator` with `liquidMotion` has the pill change from its resting colour
to the lens's and grow a drawn edge, `LensRimPainter` (new file). It is two
strokes and no shader.

`test/glass_nav_bar_test.dart` pins the stretch, the wobble, the settle, and that
a swipe rebuilds no tab and never resizes the lens.

## Upgrading

1. Copy the new upstream version over this directory, keeping this file.
2. Re-apply the six edits; the tables above locate them.
3. Check first whether upstream has exposed the jelly parameters — if it has,
   drop the fork, take the pub dependency back, and delete the override.

Worth raising upstream: the axis choice looks like a plain sign error, and the
constants deserve to be parameters either way.
