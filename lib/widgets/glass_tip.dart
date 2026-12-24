import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassQuality;
import 'package:liquid_glass_widgets/widgets/shared/capsule_shadow.dart';

import '../theme/app_theme.dart';
import '../theme/glass_nav_theme.dart';
import 'clear_glass.dart';

/// What the navbar's glass turns [page] into: the same sums as its shader, for
/// places where it lies on one flat colour and there is nothing to bend.
Color navGlassOver(Color page, {required bool dark}) {
  final double light = page.r * 0.2126 + page.g * 0.7152 + page.b * 0.0722;
  final (double colour, double low, double high, double white, double shade) =
      dark ? (1.3, 0.125, 1.125, 0, 0.16) : (1.2, 0.4, 1.03, 0.2, 0.05);
  double channel(double c) {
    double v = light * (high - low) + low + (c - light) * colour;
    v += (1 - v) * white;
    return (v * (1 - shade)).clamp(0.0, 1.0);
  }

  return Color.from(
    alpha: 1,
    red: channel(page.r),
    green: channel(page.g),
    blue: channel(page.b),
  );
}

/// A capsule of the navbar's glass with words in it, bending what is behind.
///
/// The middle is softened so the words stay readable over a line. The edge is
/// left clear, and that is where the bending shows. Phones that cannot bend
/// light get the same capsule painted solid.
///
/// The glass has to know where it is to bend the right part of the page, so
/// whatever moves this has to rebuild it as it goes.
class LiquidPane extends StatelessWidget {
  const LiquidPane({super.key, required this.child});

  final Widget child;

  static bool _bends(BuildContext context) =>
      ClearGlass.isReady &&
      GlassNavTheme.qualityOf(context) == GlassQuality.premium;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    final CustomPainter? shadow = dark
        ? null
        : const CapsuleShadowPainter(color: GlassNavTheme.shadow);
    if (!_bends(context)) {
      return CustomPaint(
        painter: shadow,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: navGlassOver(theme.cardColor, dark: dark),
            shape: StadiumBorder(
              side: BorderSide(
                color: dark ? const Color(0x3DFFFFFF) : const Color(0x1F1B2333),
              ),
            ),
          ),
          child: child,
        ),
      );
    }
    return CustomPaint(
      painter: shadow,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(100),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5),
                  child: ColoredBox(
                    color: dark
                        ? const Color(0x4D151619)
                        : const Color(0x66FFFFFF),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
          // Not const: a new one is what makes the glass look again.
          // ignore: prefer_const_constructors
          Positioned.fill(child: ClearGlass(child: SizedBox.expand())),
          child,
        ],
      ),
    );
  }
}

/// One line of the graph, as its tooltip names it.
typedef GlassTipEntry = ({
  String label,
  String value,
  Color color,

  /// Drawn dashed, as the graph and its legend draw a forecast.
  bool dashed,
});

/// The words in a graph's tooltip.
///
/// One entry makes a single short line. More make the graph's legend: the date
/// on top, and a column for each line in that line's own colour.
class GlassTip extends StatelessWidget {
  const GlassTip({super.key, required this.title, required this.entries});

  final String title;
  final List<GlassTipEntry> entries;

  /// The size it wants, before the graph runs out of room.
  static Size sizeFor(BuildContext context, int entries) {
    final double grow = scaleOf(context);
    return entries == 1
        ? Size(158 * grow, 40 * grow)
        : Size((entries * 88 + 44) * grow, 72 * grow);
  }

  /// How much larger the student has set their text, within reason.
  static double scaleOf(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(12) / 12).clamp(1.0, 1.5);

  static TextStyle textStyle(BuildContext context) => TextStyle(
    fontFamily: AppTheme.fontFamily,
    fontSize: 11.5,
    height: 1.25,
    letterSpacing: 0,
    fontWeight: FontWeight.w600,
    color: Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : const Color(0xFF1E293B),
    fontFeatures: const [ui.FontFeature.tabularFigures()],
  );

  @override
  Widget build(BuildContext context) {
    final TextStyle text = textStyle(context);
    final Widget words = entries.length == 1
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Swatch(color: entries.single.color, dashed: entries.single.dashed),
              const SizedBox(width: 7),
              Text(
                entries.single.value,
                style: text.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              Text('  ·  $title', style: text),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: text),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, entry) in entries.indexed) ...[
                    if (index > 0) const SizedBox(width: 16),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Swatch(color: entry.color, dashed: entry.dashed),
                            const SizedBox(width: 5),
                            Text(entry.label, style: text.copyWith(fontSize: 11)),
                          ],
                        ),
                        Text(
                          entry.value,
                          style: text.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ],
          );
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        // Large text, or three lines on a narrow phone, shrinks to fit.
        child: FittedBox(fit: BoxFit.scaleDown, child: words),
      ),
    );
  }
}

/// A line of the graph in miniature, as the legend draws it.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.dashed});

  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 2,
    children: [
      for (int i = 0; i < (dashed ? 2 : 1); i++)
        Container(width: dashed ? 5 : 12, height: 3, color: color),
    ],
  );
}

/// Carries a graph's [tip] after the finger on a spring. It stretches a little
/// as it speeds up, and swells out of the point it belongs to.
///
/// The tip has to say its left, top, width and height.
class LiquidTipLayer extends StatefulWidget {
  const LiquidTipLayer({super.key, required this.tip});

  final Positioned? tip;

  @override
  State<LiquidTipLayer> createState() => _LiquidTipLayerState();
}

class _LiquidTipLayerState extends State<LiquidTipLayer>
    with TickerProviderStateMixin {
  late final AnimationController _x, _y, _show;

  /// The tip on screen, kept while it leaves.
  Positioned? _last;

  static final SpringDescription _follow =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 260),
        bounce: 0.3,
      );
  static final SpringDescription _in = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 360),
    bounce: 0.4,
  );
  static final SpringDescription _out = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 200),
  );

  @override
  void initState() {
    super.initState();
    _x = AnimationController.unbounded(vsync: this, value: 0);
    _y = AnimationController.unbounded(vsync: this, value: 0);
    _show = AnimationController.unbounded(vsync: this, value: 0);
  }

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    _show.dispose();
    super.dispose();
  }

  void _go(AnimationController part, SpringDescription spring, double to) {
    if (MediaQuery.disableAnimationsOf(context)) {
      part.value = to;
      return;
    }
    part.animateWith(
      SpringSimulation(spring, part.value, to, part.velocity, snapToEnd: true),
    );
  }

  @override
  void didUpdateWidget(LiquidTipLayer old) {
    super.didUpdateWidget(old);
    final Positioned? tip = widget.tip;
    if (tip == null) {
      if (old.tip != null) _go(_show, _out, 0);
      return;
    }
    if (_show.value < 0.05) {
      // It appears in place. Only a tip already there moves.
      _x.value = tip.left!;
      _y.value = tip.top!;
    } else {
      if (_last?.left != tip.left) _go(_x, _follow, tip.left!);
      if (_last?.top != tip.top) _go(_y, _follow, tip.top!);
    }
    if (old.tip == null) _go(_show, _in, 1);
    _last = tip;
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: Listenable.merge([
        _x,
        _y,
        _show,
        Scrollable.maybeOf(context)?.position,
      ]),
      builder: (context, _) {
        final Positioned? tip = _last;
        final double shown = _show.value;
        if (tip == null || shown < 0.03) return const SizedBox.shrink();
        final double rush = (_x.velocity.abs() / 4000).clamp(0.0, 0.18);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: _x.value,
              top: _y.value,
              width: tip.width,
              height: tip.height,
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(
                  shown * (1 + rush),
                  shown * (1 - rush * 0.6),
                  1,
                ),
                // Scaled, never faded: glass inside a fade has no page to bend.
                child: LiquidPane(
                  child: Opacity(
                    opacity: math.min(1, math.max(0, shown)),
                    child: tip.child,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
