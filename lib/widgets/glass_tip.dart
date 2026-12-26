import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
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
class LiquidPane extends StatelessWidget {
  const LiquidPane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    final CustomPainter? shadow = dark
        ? null
        : const CapsuleShadowPainter(color: GlassNavTheme.shadow);
    if (!GlassNavTheme.isClear(context)) {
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
                        ? const Color(0x26151619)
                        : const Color(0x38FFFFFF),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
          const Positioned.fill(child: ClearGlass(child: SizedBox.expand())),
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

  /// The room its words need. Every value is given the width of the longest
  /// one, so the capsule holds still while the numbers change.
  Size sizeFor(BuildContext context) {
    final TextStyle date = _quiet(context);
    if (entries.length == 1) {
      final double words =
          _Swatch.width +
          _swatchGap +
          _widthOf(_widest, _value(context, 17)) +
          _dateGap +
          _widthOf(title, date);
      return Size(words + 40, 44) * scaleOf(context);
    }
    final double columns = entries.fold(
      (entries.length - 1) * _columnGap,
      (sum, entry) => sum + _columnWidth(context, entry),
    );
    final double words = math.max(columns, _widthOf(title, date));
    return Size(words + 52, 78) * scaleOf(context);
  }

  static const String _widest = '100.0%';
  static const double _swatchGap = 8;
  static const double _dateGap = 10;
  static const double _columnGap = 25;

  static double _columnWidth(BuildContext context, GlassTipEntry entry) =>
      math.max(
        _Swatch.width + 5 + _widthOf(entry.label, _quiet(context)),
        _widthOf(_widest, _value(context, 17)),
      );

  /// Before the student's own text size, which [scaleOf] adds.
  static double _widthOf(String text, TextStyle style) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final double width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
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

  /// Dates and names, which step back behind the numbers.
  static TextStyle _quiet(BuildContext context) => textStyle(context).copyWith(
    color: Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFD5DAE3)
        : const Color(0xFF465266),
  );

  static TextStyle _value(BuildContext context, double size) =>
      textStyle(context).copyWith(
        fontSize: size,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      );

  @override
  Widget build(BuildContext context) {
    final TextStyle quiet = _quiet(context);
    final TextStyle value = _value(context, 17);
    final Widget words = entries.length == 1
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Swatch(
                color: entries.single.color,
                dashed: entries.single.dashed,
              ),
              const SizedBox(width: _swatchGap),
              Text(entries.single.value, style: value),
              const SizedBox(width: _dateGap),
              Text(title, style: quiet),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: quiet),
              const SizedBox(height: 5),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, entry) in entries.indexed) ...[
                    if (index > 0)
                      Container(
                        width: 1,
                        height: 24,
                        margin: const EdgeInsets.symmetric(
                          horizontal: (_columnGap - 1) / 2,
                        ),
                        color: quiet.color!.withValues(alpha: 0.22),
                      ),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: _columnWidth(context, entry),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _Swatch(color: entry.color, dashed: entry.dashed),
                              const SizedBox(width: 5),
                              Text(entry.label, style: quiet),
                            ],
                          ),
                          Text(entry.value, style: value),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ],
          );
    return _TipWords(child: words);
  }
}

/// The words in the tooltip between two fingers: how far attendance moved from
/// one date to the other.
class GlassRangeTip extends StatelessWidget {
  const GlassRangeTip({
    super.key,
    required this.title,
    required this.color,
    required this.dates,
    required this.values,
  });

  final String title;
  final Color color;
  final String dates;
  final String values;

  static Size sizeFor(BuildContext context) =>
      const Size(184, 78) * GlassTip.scaleOf(context);

  @override
  Widget build(BuildContext context) => _TipWords(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: GlassTip._value(context, 18).copyWith(color: color)),
        const SizedBox(height: 1),
        Text(values, style: GlassTip.textStyle(context)),
        Text(dates, style: GlassTip._quiet(context)),
      ],
    ),
  );
}

/// Large text, or three lines on a narrow phone, shrinks to fit. So do words
/// whose capsule is still growing.
class _TipWords extends StatelessWidget {
  const _TipWords({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: FittedBox(fit: BoxFit.scaleDown, child: child),
    ),
  );
}

/// A line of the graph in miniature, as the legend draws it.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.dashed});

  static const double width = 12;

  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 2,
    children: [
      for (int i = 0; i < (dashed ? 2 : 1); i++)
        Container(width: dashed ? 5 : width, height: 3, color: color),
    ],
  );
}

/// How far above a touch a tip stays. The touch is the middle of the fingertip,
/// which hides about 25 points more above it.
const double tipFingerClearance = 40;

/// Where a graph's tip goes so that no finger hides it: where it [wants] to be,
/// or as much higher as the fingers need. The hand is always below them, so it
/// never goes there.
///
/// Where there is no room above, inside [room], it moves beside the fingers.
/// Failing that too, it rises to [screenTop], over the status bar.
Rect tipClearOfFingers({
  required Rect wants,
  required Iterable<Offset> fingers,
  required Rect room,
  required double screenTop,
}) {
  double top = wants.top;
  for (final Offset finger in fingers) {
    top = math.min(top, finger.dy - tipFingerClearance - wants.height);
  }
  final Offset spot = Offset(wants.left, math.max(top, room.top));
  if (top >= room.top || fingers.isEmpty) return spot & wants.size;

  // Low enough to be hidden. A finger is narrower than it is tall.
  const double side = 32;
  final double right =
      fingers.map((finger) => finger.dx).reduce(math.max) + side;
  final double left =
      fingers.map((finger) => finger.dx).reduce(math.min) - side - wants.width;
  final bool fitsRight = right + wants.width <= room.right;
  final bool fitsLeft = left >= room.left;
  if (fitsLeft || fitsRight) {
    // The nearer to where it was, the less it jumps.
    final bool goesRight =
        fitsRight &&
        (!fitsLeft || (right - wants.left).abs() < (left - wants.left).abs());
    return Offset(goesRight ? right : left, room.top) & wants.size;
  }
  return Offset(wants.left, math.max(top, screenTop)) & wants.size;
}

/// Carries a graph's [tip] after the finger on springs, and keeps it out from
/// under the [fingers]. It stretches a little as it speeds up, swells out of
/// the point it belongs to, and grows from one size to the next.
///
/// It is drawn over the whole page, so that a graph scrolled up to the page's
/// title does not lose its tip behind it.
///
/// The tip has to say its left, top, width and height.
class LiquidTipLayer extends StatefulWidget {
  const LiquidTipLayer({super.key, required this.tip, required this.fingers});

  final Positioned? tip;

  /// Every finger on the graph, on the screen.
  final ValueListenable<List<Offset>> fingers;

  @override
  State<LiquidTipLayer> createState() => _LiquidTipLayerState();
}

class _LiquidTipLayerState extends State<LiquidTipLayer>
    with TickerProviderStateMixin {
  /// The middle of the tip, its bottom edge, and its size.
  late final AnimationController _x, _bottom, _width, _height;
  late final AnimationController _show;
  late final Listenable _motion = Listenable.merge([
    _x,
    _bottom,
    _width,
    _height,
    _show,
  ]);
  final OverlayPortalController _portal = OverlayPortalController();

  /// The tip on screen, kept while it leaves.
  Positioned? _last;

  /// Where the tip is headed, on the graph.
  Rect? _target;

  /// Too small to see.
  static const double _gone = 0.03;

  /// What it swells out of: across the tip, -1 to 1.
  double _from = 0;

  static final SpringDescription _follow =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 260),
        bounce: 0.3,
      );

  /// Up and down, and from size to size. These would look nervous bouncing.
  static final SpringDescription _settle =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 300),
        bounce: 0.12,
      );
  static final SpringDescription _in = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 360),
    bounce: 0.35,
  );
  static final SpringDescription _out = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 200),
  );

  @override
  void initState() {
    super.initState();
    AnimationController part() =>
        AnimationController.unbounded(vsync: this, value: 0);
    _x = part();
    _bottom = part();
    _width = part();
    _height = part();
    _show = part()..addListener(_syncPortal);
    widget.fingers.addListener(_fingersMoved);
  }

  @override
  void dispose() {
    widget.fingers.removeListener(_fingersMoved);
    _x.dispose();
    _bottom.dispose();
    _width.dispose();
    _height.dispose();
    _show.dispose();
    super.dispose();
  }

  /// Opens the way over the page only while there is a tip to show.
  void _syncPortal() {
    final bool needed = widget.tip != null || _show.value >= _gone;
    if (needed == _portal.isShowing) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      // It cannot change in the middle of a build.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncPortal();
      });
      return;
    }
    needed ? _portal.show() : _portal.hide();
  }

  void _fingersMoved() {
    // A finger that lifts takes the tip with it. The tip should not drop first.
    if (widget.fingers.value.isNotEmpty) _place();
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
    if (old.fingers != widget.fingers) {
      old.fingers.removeListener(_fingersMoved);
      widget.fingers.addListener(_fingersMoved);
    }
    final Positioned? tip = widget.tip;
    if (tip == null) {
      if (old.tip != null) _go(_show, _out, 0);
      return;
    }
    _last = tip;
    _place();
    if (old.tip == null) {
      _syncPortal();
      _go(_show, _in, 1);
    }
  }

  void _place() {
    final Positioned? tip = widget.tip;
    if (tip == null) return;
    final RenderObject? box = context.findRenderObject();
    final OverlayState overlay = Overlay.of(context);
    final RenderObject? page = overlay.context.findRenderObject();
    if (box is! RenderBox || page is! RenderBox) return;
    final Offset origin = box.globalToLocal(page.localToGlobal(Offset.zero));
    final Rect screen = (origin & page.size).deflate(4);
    final double statusBar = MediaQuery.viewPaddingOf(overlay.context).top;

    final List<Offset> fingers = [
      for (final Offset touch in widget.fingers.value) box.globalToLocal(touch),
    ];
    final Rect wants = Rect.fromLTWH(
      tip.left!,
      tip.top!,
      tip.width!,
      tip.height!,
    );
    final Rect target = tipClearOfFingers(
      wants: wants,
      fingers: fingers,
      room: Rect.fromLTRB(
        screen.left + 4,
        screen.top + statusBar,
        screen.right - 4,
        screen.bottom,
      ),
      screenTop: screen.top,
    );
    final Rect? before = _target;
    _target = target;
    if (fingers.isNotEmpty) {
      final double across = fingers.first.dx - target.left;
      _from = (across / target.width * 2 - 1).clamp(-0.9, 0.9);
    }
    if (_show.value < 0.05 || before == null) {
      // It appears in place. Only a tip already there moves.
      _x.value = target.center.dx;
      _bottom.value = target.bottom;
      _width.value = target.width;
      _height.value = target.height;
      return;
    }
    if (before.center.dx != target.center.dx) {
      _go(_x, _follow, target.center.dx);
    }
    if (before.bottom != target.bottom) _go(_bottom, _settle, target.bottom);
    if (before.width != target.width) _go(_width, _settle, target.width);
    if (before.height != target.height) _go(_height, _settle, target.height);
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    child: const SizedBox.expand(),
    overlayChildBuilder: (context, info) {
      final Offset origin = MatrixUtils.transformPoint(
        info.childPaintTransform,
        Offset.zero,
      );
      return IgnorePointer(
        child: AnimatedBuilder(
          animation: _motion,
          builder: (context, _) {
            final Positioned? tip = _last;
            final double shown = _show.value;
            if (tip == null || shown < _gone) return const SizedBox.shrink();
            final double rush = (_x.velocity.abs() / 4000).clamp(0.0, 0.18);
            final double width = math.max(1, _width.value);
            final double height = math.max(1, _height.value);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: origin.dx + _x.value - width / 2,
                  top: origin.dy + _bottom.value - height,
                  width: width,
                  height: height,
                  child: Transform.scale(
                    scale: shown,
                    alignment: Alignment(_from, 1),
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.diagonal3Values(
                        1 + rush,
                        1 - rush * 0.6,
                        1,
                      ),
                      // Scaled, never faded: glass inside a fade has no page to
                      // bend.
                      child: LiquidPane(
                        child: Opacity(
                          opacity: ((shown - 0.3) / 0.5).clamp(0.0, 1.0),
                          child: DefaultTextStyle.merge(
                            style: const TextStyle(
                              decoration: TextDecoration.none,
                            ),
                            child: tip.child,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
    },
  );
}
