import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../widgets/device_glass_scope.dart';
import '../widgets/glass_drops.dart';
import '../widgets/progressive_blur.dart';
import 'app_dimens.dart';
import 'glass_nav_theme.dart';

/// The glass every surface in the app is cut from.
///
/// Two kinds, and the split is what keeps scrolling smooth. Cards, buttons and
/// fields sit *on* the page, which is one flat colour, so blurring it would cost
/// a pass per card and change nothing: they are a tint and a lit edge. Dialogs,
/// sheets and bars float *over* moving content, and really do blur it.
abstract final class Glass {
  // ── Light ─────────────────────────────────────────────────
  /// The page. A step off white, or white glass has nothing to stand out from.
  static const Color pageLight = Color(0xFFF1F2F6);
  static const Color cardLight = Color(0xFFFDFDFE);
  static const Color floatLight = Color(0xFFF7F8FB);
  static const Color lineLight = Color(0xFFE2E5EB);

  // ── Dark ──────────────────────────────────────────────────
  static const Color pageDark = Color(0xFF000000);
  static const Color cardDark = Color(0xFF151619);
  static const Color floatDark = Color(0xFF1F2024);
  static const Color lineDark = Color(0xFF2A2B2F);

  /// Blue for text and icons on dark glass, where the brand blue goes dull.
  static const Color accentDark = Color(0xFF578BFF);

  /// A field pressed into the surface it sits on.
  static Color sunken(Brightness b) =>
      b == Brightness.dark ? const Color(0x12FFFFFF) : const Color(0x0A1B2333);

  /// A quiet control standing on the surface.
  static Color raised(Brightness b) =>
      b == Brightness.dark ? const Color(0x1AFFFFFF) : const Color(0xFFFFFFFF);

  /// The colour of something floating, over what [FrostedGlass] blurs. Where
  /// nothing is blurred it has to hide the page by itself.
  static Color floating(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color base = dark ? floatDark : floatLight;
    if (!blurs(context)) return base;
    return base.withValues(alpha: dark ? 0.72 : 0.86);
  }

  /// Whether this phone blurs what is behind a dialog or a sheet.
  ///
  /// Only the best ones. Both are large and both move, and a blur has to be
  /// done again on every frame of that. Elsewhere they are solid, and open
  /// without dropping one.
  static bool blurs(BuildContext context) =>
      GlassNavTheme.qualityOf(context) == GlassQuality.premium;

  /// A card drawn by hand, for the ones that are not a [Card].
  static ShapeDecoration card(
    BuildContext context, {
    double radius = AppDimens.radiusLg,
    Color? color,
  }) {
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    return ShapeDecoration(
      color: color ?? theme.cardColor,
      shape: GlassBorder(
        borderRadius: BorderRadius.circular(radius),
        brightness: theme.brightness,
      ),
      shadows: dark ? null : cardShadow,
    );
  }

  /// Glass carrying a colour that means something.
  static ShapeDecoration tinted(
    Color tint, {
    Color? fill,
    double radius = AppDimens.radiusLg,
  }) => ShapeDecoration(
    color: fill ?? tint.withValues(alpha: 0.1),
    shape: GlassBorder(
      borderRadius: BorderRadius.circular(radius),
      brightness: Brightness.dark,
      tint: tint,
    ),
  );

  static const List<BoxShadow> cardShadow = [
    BoxShadow(color: Color(0x0F1B2333), blurRadius: 18, offset: Offset(0, 6)),
  ];

  /// Light falling through a coloured button: brighter at the top, deeper at
  /// the foot. Goes over the button's own colour, whatever that is.
  static const LinearGradient sheen = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x38FFFFFF), Color(0x0AFFFFFF), Color(0x14000000)],
    stops: [0, 0.5, 1],
  );
}

/// How brightly an edge is lit.
enum GlassRim {
  /// Glass on the page.
  surface,

  /// Glass over other things: dialogs, sheets, menus.
  floating,

  /// Glass carrying a strong colour, where the edge can be white in any theme.
  accent,
}

/// The edge of a piece of glass: a hairline that separates it from what is
/// behind, and inside that a line of light, brightest at the top left where the
/// light arrives and again at the bottom right where it leaves.
///
/// A [RoundedRectangleBorder] in every other way, so it drops into any theme or
/// widget that takes one.
class GlassBorder extends RoundedRectangleBorder {
  const GlassBorder({
    super.borderRadius,
    super.side,
    required this.brightness,
    this.rim = GlassRim.surface,
    this.tint,
    this.strength = 1,
  });

  final Brightness brightness;
  final GlassRim rim;

  /// Colours the light, for glass that carries a meaning: a warning, a status.
  final Color? tint;

  /// Fades the light, for an edge on its way in or out.
  final double strength;

  bool get _dark => brightness == Brightness.dark;

  /// What the hairline is made of. White glass on a pale page needs a dark one.
  Color get _outline => tint != null
      ? const Color(0x00000000)
      : switch (rim) {
          GlassRim.accent => const Color(0x00000000),
          GlassRim.surface =>
            _dark ? const Color(0x00000000) : const Color(0x141B2333),
          GlassRim.floating =>
            _dark ? const Color(0x66000000) : const Color(0x241B2333),
        };

  List<double> get _light => tint != null
      ? const [0.75, 0.24, 0.5]
      : switch (rim) {
          GlassRim.accent => const [0.62, 0.10, 0.34],
          GlassRim.surface =>
            _dark ? const [0.30, 0.07, 0.17] : const [1, 0.75, 0.95],
          GlassRim.floating =>
            _dark ? const [0.46, 0.10, 0.26] : const [1, 0.7, 1],
        };

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (rect.isEmpty) return;
    final RRect shape = borderRadius.resolve(textDirection).toRRect(rect);
    final Paint stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    final Color outline = _outline;
    final bool outlined = outline.a > 0;
    if (outlined) {
      canvas.drawRRect(
        shape.deflate(0.5),
        stroke..color = outline.withValues(alpha: outline.a * strength),
      );
    }
    // A colour asked for by name, such as the ring of a selected card.
    if (side.style != BorderStyle.none && side.width > 0) {
      canvas.drawRRect(
        shape.deflate(side.width / 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = side.width
          ..color = side.color,
      );
      return;
    }
    final List<double> light = _light;
    canvas.drawRRect(
      shape.deflate(outlined ? 1.4 : 0.5),
      stroke
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          [
            for (final double alpha in light)
              (tint ?? const Color(0xFFFFFFFF)).withValues(
                alpha: alpha * strength,
              ),
          ],
          const [0, 0.5, 1],
        ),
    );
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  GlassBorder copyWith({
    BorderSide? side,
    BorderRadiusGeometry? borderRadius,
    double? strength,
  }) => GlassBorder(
    side: side ?? this.side,
    borderRadius: borderRadius ?? this.borderRadius,
    brightness: brightness,
    rim: rim,
    tint: tint,
    strength: strength ?? this.strength,
  );

  @override
  ShapeBorder scale(double t) => GlassBorder(
    side: side.scale(t),
    borderRadius: borderRadius * t,
    brightness: brightness,
    rim: rim,
    tint: tint,
    strength: strength * t,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is GlassBorder ? _between(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is GlassBorder ? _between(this, b, t) : super.lerpTo(b, t);

  static GlassBorder _between(GlassBorder a, GlassBorder b, double t) {
    final GlassBorder near = t < 0.5 ? a : b;
    return GlassBorder(
      side: BorderSide.lerp(a.side, b.side, t),
      borderRadius: BorderRadiusGeometry.lerp(
        a.borderRadius,
        b.borderRadius,
        t,
      )!,
      brightness: near.brightness,
      rim: near.rim,
      tint: near.tint,
      strength: ui.lerpDouble(a.strength, b.strength, t)!,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GlassBorder &&
      other.side == side &&
      other.borderRadius == borderRadius &&
      other.brightness == brightness &&
      other.rim == rim &&
      other.tint == tint &&
      other.strength == strength;

  @override
  int get hashCode =>
      Object.hash(side, borderRadius, brightness, rim, tint, strength);
}

/// A pane that frosts what is behind it, inside its own shape.
class FrostedGlass extends StatelessWidget {
  const FrostedGlass({
    super.key,
    required this.child,
    this.borderRadius = AppDimens.brXl,
    this.sigma = 22,
    this.color,
    this.rim = GlassRim.floating,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double sigma;
  final Color? color;
  final GlassRim rim;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Widget pane = DecoratedBox(
      decoration: BoxDecoration(color: color ?? Glass.floating(context)),
      child: child,
    );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(
        shape: GlassBorder(
          borderRadius: borderRadius,
          brightness: brightness,
          rim: rim,
        ),
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Glass.blurs(context)
            ? BackdropFilter(
                filter: ui.ImageFilter.blur(
                  sigmaX: sigma,
                  sigmaY: sigma,
                  tileMode: TileMode.mirror,
                ),
                child: pane,
              )
            : pane,
      ),
    );
  }
}

/// Behind a page's title: the page fades out under it as it scrolls away.
///
/// Give it to `AppBar.flexibleSpace` on a Scaffold with
/// `extendBodyBehindAppBar`, and start the content at [GlassTopBar.inset].
///
/// At the top of the page there is nothing under the title, so nothing is drawn.
/// Past that, Android 13 and up blurs what passes under, less and less toward
/// the foot. Older versions hide it behind the title and let it fade in below,
/// which costs one gradient.
class GlassTopBar extends StatefulWidget {
  const GlassTopBar({super.key});

  /// Room the content has to leave at the top. Ask from above the Scaffold: it
  /// hands its body a padding that already counts the bar.
  static double inset(BuildContext context) =>
      MediaQuery.paddingOf(context).top + kToolbarHeight;

  /// Scrolls [target] to just under the bar, which `Scrollable.ensureVisible`
  /// would leave it behind. [top] is the page's [inset].
  static Future<void> reveal(
    BuildContext target, {
    required double top,
    required Duration duration,
    Curve curve = Curves.easeInOut,
  }) async {
    final RenderObject? box = target.findRenderObject();
    final ScrollableState? scrollable = Scrollable.maybeOf(target);
    if (box == null || scrollable == null) return;
    final ScrollPosition position = scrollable.position;
    final double offset =
        (RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset - top)
            .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (duration == Duration.zero) return position.jumpTo(offset);
    return position.animateTo(offset, duration: duration, curve: curve);
  }

  @override
  State<GlassTopBar> createState() => _GlassTopBarState();
}

class _GlassTopBarState extends State<GlassTopBar> {
  /// How far the page has to scroll for the bar to be fully there.
  static const double _reveal = 20;

  /// How far below the bar the page is still fading in. Paint only: the bar is
  /// no taller, and nothing under this strip loses a touch. Shorter than this,
  /// the end of the fade reads as a line across the page.
  static const double _tail = 72;

  /// The strip at the bar's foot, below the title, where the tint may start to
  /// go. Higher up it has the title to keep readable.
  static const double _belowTitle = 10;

  /// 0 at the top of the page, 1 once content is under the bar. It stops
  /// changing past [_reveal], so a long scroll rebuilds nothing.
  final ValueNotifier<double> _covered = ValueNotifier<double>(0);
  ScrollNotificationObserverState? _observer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Ready before the first scroll needs it.
    if (_blurs(context)) unawaited(ProgressiveBlur.warmUp());
    final next = ScrollNotificationObserver.maybeOf(context);
    if (next == _observer) return;
    _observer?.removeListener(_onScroll);
    _observer = next?..addListener(_onScroll);
  }

  @override
  void dispose() {
    _observer?.removeListener(_onScroll);
    _covered.dispose();
    super.dispose();
  }

  void _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical || notification.depth > 0) {
      return;
    }
    _covered.value = (notification.metrics.extentBefore / _reveal).clamp(
      0.0,
      1.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final Color page = Theme.of(context).scaffoldBackgroundColor;
    final bool blurs = _blurs(context);
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) => ValueListenableBuilder<double>(
          valueListenable: _covered,
          builder: (context, covered, _) {
            // Asked for less motion: the blur is there or it is not.
            final double t = MediaQuery.disableAnimationsOf(context)
                ? covered.ceilToDouble()
                : covered;
            if (t == 0) return const SizedBox.expand();
            final double height = box.maxHeight + _tail;
            final double titleEnd = ((box.maxHeight - _belowTitle) / height)
                .clamp(0.0, 0.9);
            return OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: height,
              maxHeight: height,
              child: blurs
                  ? ProgressiveBlur(
                      // Soft enough to be a shape and a colour behind the
                      // title, not so soft that there is nothing left to see.
                      sigma: 12,
                      // Easing off from behind the title down, so the page
                      // comes into focus over a long way.
                      solidUntil: 0.38,
                      saturation: 1.7,
                      tint: page,
                      // No more than the title needs: 4.5:1 over anything.
                      // Heavier, and the bar reads as solid.
                      tintTop: 0.6,
                      tintSolidUntil: titleEnd,
                      strength: t,
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: ProgressiveBlur.fade(
                          page,
                          solidUntil: titleEnd,
                          top: t,
                        ),
                      ),
                      child: const SizedBox.expand(),
                    ),
            );
          },
        ),
      ),
    );
  }

  /// Every phone with the new look has the blur: by the shader, or in layers on
  /// one that has no shaders. Older versions of Android go without, and so does
  /// the website. See [DeviceGlassScope].
  static bool _blurs(BuildContext context) {
    if (kIsWeb || MediaQuery.highContrastOf(context)) return false;
    return Glass.blurs(context) ||
        (!ProgressiveBlur.isShaderSupported &&
            DeviceGlassScope.hasNewLook(context));
  }
}

/// The round glass button a page's back arrow and actions sit in. The nav bar's
/// glass where the phone has it.
class GlassCircle extends StatelessWidget {
  const GlassCircle({super.key, required this.child, this.size = 40});

  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    if (GlassNavTheme.isClear(context)) {
      final Widget drop = GlassDrop(size: size, child: child);
      return GlassDrops.contains(context) ? drop : GlassDrops(child: drop);
    }
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: Glass.raised(brightness),
          shape: GlassBorder(
            borderRadius: BorderRadius.circular(size / 2),
            brightness: brightness,
          ),
          shadows: brightness == Brightness.dark ? null : Glass.cardShadow,
        ),
        child: Center(child: child),
      ),
    );
  }
}

/// Several actions sharing one capsule of glass.
class GlassCluster extends StatelessWidget {
  const GlassCluster({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: Glass.raised(brightness),
        shape: GlassBorder(
          borderRadius: BorderRadius.circular(100),
          brightness: brightness,
        ),
        shadows: brightness == Brightness.dark ? null : Glass.cardShadow,
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

/// A slider's thumb: a capsule of white glass that swells under the finger.
class GlassSliderThumb extends SliderComponentShape {
  const GlassSliderThumb();

  static const Size _size = Size(34, 22);

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => _size;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final double held = activationAnimation.value;
    final Rect rect = Rect.fromCenter(
      center: center,
      width: _size.width * (1 + 0.24 * held),
      height: _size.height * (1 + 0.18 * held),
    );
    final RRect shape = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.height / 2),
    );
    final Color track = sliderTheme.activeTrackColor ?? const Color(0xFF2563EB);
    context.canvas
      ..drawRRect(
        shape.shift(const Offset(0, 2)),
        Paint()
          ..color = const Color(0x33000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      )
      // It clears as it lifts, and the track shows through.
      ..drawRRect(
        shape,
        Paint()
          ..color = Color.lerp(
            const Color(0xFFFFFFFF),
            Color.lerp(track, const Color(0xFFFFFFFF), 0.72),
            held,
          )!,
      )
      ..drawRRect(
        shape.deflate(0.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Color.lerp(
            const Color(0x1F1B2333),
            const Color(0xFFFFFFFF),
            held,
          )!,
      );
  }
}
