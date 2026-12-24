import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';

import '../services/haptics.dart';
import '../theme/glass_button.dart';

/// App-wide guided tour: one walkthrough across Dashboard → Calendar → Profile.
///
/// [RootScreen] owns the tabs, so it drives the sequence (switching tabs
/// between segments) and listens to [instance] for replay requests. Individual
/// screens only wrap their targets with [AppTour.step]; they don't start or
/// orchestrate anything.
///
/// The look is the "minimal bubble": a compact card with a pointer at the
/// target, a step counter and navigation buttons, over a dimmed
/// screen with a rounded cut-out and a softly pulsing ring around the target.
/// A welcome card opens the tour and a finish card closes it ([showCard]).
class AppTour extends ChangeNotifier {
  AppTour._();
  static final AppTour instance = AppTour._();

  /// Ask [RootScreen] to (re)play the tour from the start. Fired by the
  /// "Take a tour" tile in Profile.
  void requestStart() => notifyListeners();

  /// RootScreen handles Back so it can return to the previous tab if needed.
  VoidCallback? onBack;

  /// The step on screen right now, or null between and outside steps. Set by
  /// [RootScreen] from the controller's start / finish / dismiss callbacks;
  /// each target's pulsing ring listens to it.
  final ValueNotifier<GlobalKey?> active = ValueNotifier<GlobalKey?>(null);

  /// SharedPreferences flag: has the tour run (or been dismissed) once.
  static const String seenKey = 'has_seen_app_tour';
  static Future<bool> seen() async =>
      (await SharedPreferences.getInstance()).getBool(seenKey) ?? false;
  static Future<void> markSeen() async =>
      (await SharedPreferences.getInstance()).setBool(seenKey, true);

  // One GlobalKey per step. In showcaseview 5 these are registry identifiers,
  // not widget-element keys, so holding them statically and reusing them across
  // rebuilds (and across the three always-alive tab pages) is safe.
  static final GlobalKey dashOverall = GlobalKey();
  static final GlobalKey dashFetch = GlobalKey();
  static final GlobalKey dashPortal = GlobalKey();
  static final GlobalKey navBar = GlobalKey();

  /// The nav bar's step points at this marker, not at the bar's layout box.
  ///
  /// `RootScreen` overlays a transparent, input-ignoring box exactly where the
  /// glass capsule is painted; the Showcase wraps *that*. Highlighting the bar
  /// itself would include the capsule's [GlassNavTheme.verticalInset] of empty
  /// space above it, and the tooltip, pinned a fixed gap above its target,
  /// would float that much higher than the pill it points at.
  static final GlobalKey navBarTarget = GlobalKey();
  static final GlobalKey calCalendar = GlobalKey();
  static final GlobalKey calEdit = GlobalKey();
  static final GlobalKey profAttendance = GlobalKey();
  static final GlobalKey profSync = GlobalKey();
  static final GlobalKey profAccount = GlobalKey();
  static final GlobalKey profTour = GlobalKey();

  /// Targets grouped by the tab RootScreen must show for each segment.
  static final List<({int tab, List<GlobalKey> keys})> segments = [
    (tab: 0, keys: [dashOverall, dashFetch, dashPortal, navBar]),
    (tab: 1, keys: [calCalendar, calEdit]),
    (tab: 2, keys: [profAttendance, profSync, profAccount, profTour]),
  ];

  /// Every step in the order the tour plays them, for the "3 of 10" counter.
  static final List<GlobalKey> order = [
    for (final segment in segments) ...segment.keys,
  ];

  /// Space between the target and the edge of its cut-out.
  static const double _targetPad = 6;

  /// How long the cut-out takes to glide from one target to the next.
  static const Duration glideDuration = Duration(milliseconds: 520);

  // Where each step's target is drawn. showcaseview keeps the step keys as
  // registry ids, not widget keys, so `key.currentContext` is always null; each
  // target registers its own context here instead (see [_TourAnchor]).
  static final Map<GlobalKey, BuildContext> _anchors = {};
  static final Map<GlobalKey, double> _radii = {};
  static final Map<GlobalKey, EdgeInsets> _insets = {};

  /// [key]'s visible target on screen, in global coordinates, or null when it
  /// isn't laid out (another tab, or not built yet). Live: follows scrolling.
  /// The step's `targetInsets` are trimmed off, so it is the drawn shape, not
  /// the padding or spacing around it.
  static Rect? targetRect(GlobalKey key) {
    final box = _anchors[key]?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final whole = box.localToGlobal(Offset.zero) & box.size;
    final inset = _insets[key] ?? EdgeInsets.zero;
    return Rect.fromLTRB(
      whole.left + inset.left,
      whole.top + inset.top,
      whole.right - inset.right,
      whole.bottom - inset.bottom,
    );
  }

  static double radiusOf(GlobalKey key) => _radii[key] ?? 16;

  // The tour's own dimmed layer, under showcaseview's (fully transparent)
  // overlay and bubble: it draws the cut-out so that it can glide between
  // targets, which showcaseview's own overlay can't — it just jumps.
  static OverlayEntry? _spotlight;
  static final ValueNotifier<bool> _spotlightClosing = ValueNotifier(false);

  /// Puts the dimmed layer up for the length of a tour. Call before the first
  /// step (and before the welcome card, which sits on it).
  static void openSpotlight(BuildContext context) {
    if (_spotlight != null) {
      _spotlightClosing.value = false;
      return;
    }
    _spotlightClosing.value = false;
    _spotlight = OverlayEntry(
      builder: (_) => _TourSpotlightLayer(
        closing: _spotlightClosing,
        onClosed: () {
          _spotlight?.remove();
          _spotlight = null;
        },
      ),
    );
    // The root overlay, where showcaseview inserts its own layer on every
    // step; inserting ours first keeps it underneath the bubble.
    Overlay.of(context, rootOverlay: true).insert(_spotlight!);
  }

  /// Fades the dimmed layer out and removes it.
  static void closeSpotlight() {
    if (_spotlight != null) _spotlightClosing.value = true;
  }

  /// Wraps [child] as one tour step. Tapping anywhere advances — the target by
  /// default, the dimmed area through [onBarrierClick], and the bubble's text
  /// and Next button. At rest (no tour running) a [Showcase] just renders its
  /// [child], so this is free to leave in the tree permanently.
  ///
  /// [targetRadius] is the target's own corner radius, so the cut-out and ring
  /// follow its shape (a round button, the nav capsule). [targetInsets] is the
  /// padding or margin [child] has around its visible shape (an AppBar
  /// button's padding, a tile's bottom gap), trimmed off so the ring hugs what
  /// is drawn. [above] puts the bubble above the target instead of below it —
  /// for targets near the bottom of the screen.
  static Showcase step(
    BuildContext context, {
    required GlobalKey key,
    required String title,
    required String description,
    required Widget child,
    double targetRadius = 16,
    EdgeInsets targetInsets = EdgeInsets.zero,
    bool above = false,
    // Off by default. The whole app sits inside a horizontal PageView (the tab
    // strip), and showcaseview's auto-scroll calls Scrollable.ensureVisible,
    // which scrolls *every* scrollable ancestor — including that PageView — to
    // centre the target. For a small, off-centre target (an AppBar button, the
    // nav bar) that lurches the page sideways and snaps back on every step.
    // Enable it for full-width targets in the Calendar and Profile scroll views
    // so returning to a step can reveal it without moving the PageView.
    bool autoScroll = false,
  }) {
    final index = order.indexOf(key);
    _radii[key] = targetRadius;
    _insets[key] = targetInsets;
    return Showcase.withWidget(
      key: key,
      container: TourBubble(
        title: title,
        body: description,
        counter: index < 0 ? null : '${index + 1} of ${order.length}',
        pointer: above ? TourPointer.down : TourPointer.up,
        targetKey: key,
        onBack: index > 0 ? () => instance.onBack?.call() : null,
        onNext: () => ShowcaseView.get().next(),
        onSkip: () => ShowcaseView.get().dismiss(),
      ),
      targetPadding: const EdgeInsets.all(_targetPad),
      targetBorderRadius: BorderRadius.circular(targetRadius + _targetPad),
      targetShapeBorder: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(targetRadius + _targetPad),
      ),
      // Transparent: the tour's own layer does the dimming and the cut-out
      // (see [openSpotlight]); showcaseview still catches the taps.
      overlayColor: Colors.transparent,
      overlayOpacity: 0,
      tooltipPosition: above ? TooltipPosition.top : TooltipPosition.bottom,
      targetTooltipGap: 14,
      enableAutoScroll: autoScroll,
      // While it scrolls a target into view (Profile's steps), showcaseview
      // swaps the bubble for a centred loading circle. The tour's spotlight
      // already glides along with the scroll, and the bubble fades in once it
      // lands, so show nothing in between.
      scrollLoadingWidget: const SizedBox.shrink(),
      // showcaseview's own target tap, plus the haptic.
      disposeOnTap: false,
      onTargetClick: () {
        Haptics.tap();
        final view = ShowcaseView.get();
        if (!view.isShowCaseCompleted) view.completed(key);
      },
      onBarrierClick: () {
        Haptics.tap();
        ShowcaseView.get().next();
      },
      child: _TourAnchor(stepKey: key, child: child),
    );
  }

  /// A centred tour card with no target — the welcome before the first step
  /// and the "you're all set" after the last. Resolves true for the primary
  /// action (or a tap on the dimmed area, which moves on like every step),
  /// false for Skip.
  static Future<bool> showCard(
    BuildContext context, {
    required String eyebrow,
    required String title,
    required String body,
    required String primaryLabel,
    String? counter,
    bool showSkip = true,
  }) {
    // Shown in the same top-level overlay as the dimmed layer and the step
    // bubbles, and above the dim. A dialog route would sit in the navigator's
    // overlay, one level lower, and the dim would darken the card.
    final done = Completer<bool>();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _TourCardLayer(
        onDone: (result) {
          if (done.isCompleted) return;
          entry.remove();
          done.complete(result);
        },
        builder: (finish) => TourBubble(
          eyebrow: eyebrow,
          title: title,
          body: body,
          counter: counter,
          pointer: TourPointer.none,
          primaryLabel: primaryLabel,
          primaryFilled: true,
          onNext: () => finish(true),
          onSkip: showSkip ? () => finish(false) : null,
        ),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(entry);
    return done.future;
  }
}

/// Which way the bubble's pointer faces: up at a target above the bubble,
/// down at one below it, or none for a centred card.
enum TourPointer { up, down, none }

/// The tour's colours, per theme (see the "Bubble spec" design board).
class TourPalette {
  const TourPalette._({
    required this.bubble,
    required this.border,
    required this.title,
    required this.body,
    required this.muted,
    required this.overlay,
    required this.overlayOpacity,
    required this.accent,
  });

  final Color bubble;
  final Color border;
  final Color title;
  final Color body;
  final Color muted;
  final Color overlay;
  final double overlayOpacity;
  final Color accent;

  static TourPalette of(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    if (theme.brightness == Brightness.dark) {
      return TourPalette._(
        bubble: const Color(0xFF1C1C20),
        border: const Color(0xFF33333A),
        title: Colors.white,
        body: Colors.white.withValues(alpha: 0.74),
        muted: const Color(0xFF9CA3AF),
        overlay: Colors.black,
        overlayOpacity: 0.74,
        accent: accent,
      );
    }
    return TourPalette._(
      bubble: Colors.white,
      border: const Color(0xFFE2E8F0),
      title: const Color(0xFF1E293B),
      body: const Color(0xFF475569),
      muted: const Color(0xFF64748B),
      overlay: const Color(0xFF0F172A),
      overlayOpacity: 0.58,
      accent: accent,
    );
  }
}

/// The minimal tour bubble: optional eyebrow, title, body, and
/// a footer with the step counter and navigation buttons. Tapping the text also moves
/// on, like the dimmed area around it.
class TourBubble extends StatefulWidget {
  const TourBubble({
    super.key,
    required this.title,
    required this.body,
    required this.onNext,
    this.onBack,
    this.onSkip,
    this.eyebrow,
    this.counter,
    this.pointer = TourPointer.none,
    this.targetKey,
    this.primaryLabel = 'Next',
    this.primaryFilled = false,
  });

  final String title;
  final String body;
  final VoidCallback onNext;
  final VoidCallback? onBack;
  final VoidCallback? onSkip;
  final String? eyebrow;

  final String? counter;
  final TourPointer pointer;

  /// The highlighted target, for aiming the pointer at its centre.
  final GlobalKey? targetKey;
  final String primaryLabel;
  final bool primaryFilled;

  static const double width = 300;

  @override
  State<TourBubble> createState() => _TourBubbleState();
}

class _TourBubbleState extends State<TourBubble> {
  /// The pointer's centre, from the bubble's left edge. Null until measured;
  /// the pointer stays hidden until then rather than flash in the wrong place.
  double? _pointerX;
  int _aimTries = 0;

  @override
  void didUpdateWidget(covariant TourBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetKey != widget.targetKey) {
      _pointerX = null;
      _aimTries = 0;
    }
  }

  /// showcaseview centres the bubble on the target and then pushes it inside
  /// the screen edges, so the pointer can't simply sit in the middle: after
  /// layout, aim it at the target's centre from wherever the bubble landed.
  void _aimPointer() {
    if (!mounted || widget.pointer == TourPointer.none) return;
    final me = context.findRenderObject();
    final key = widget.targetKey;
    final target = key == null ? null : AppTour.targetRect(key);
    if (me is! RenderBox || !me.hasSize || target == null) {
      // The target may still be scrolling into view; try again next frame
      // (for a few seconds at most).
      if (mounted && _aimTries++ < 180) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _aimPointer());
      }
      return;
    }
    final myLeft = me.localToGlobal(Offset.zero).dx;
    final targetCentre = target.center.dx;
    final x = (targetCentre - myLeft).clamp(22.0, math.max(22.0, me.size.width - 22)).toDouble();
    if (_pointerX == null || (x - _pointerX!).abs() > 0.5) setState(() => _pointerX = x);
  }

  @override
  Widget build(BuildContext context) {
    final p = TourPalette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final width = math.min(TourBubble.width, screenWidth - 32);
    if (widget.pointer != TourPointer.none) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _aimPointer());
    }

    // Every tour card, the welcome and finish cards included, has the same
    // neutral hairline border — no blue outline or glow.
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: p.bubble,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
        boxShadow: const [
          BoxShadow(color: Color(0x73000000), blurRadius: 40, offset: Offset(0, 14)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    button: true,
                    label: 'Next',
                    excludeSemantics: false,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        Haptics.tap();
                        widget.onNext();
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (widget.eyebrow != null) ...[
                            Text(
                              widget.eyebrow!.toUpperCase(),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.6,
                                color: p.accent,
                              ),
                            ),
                            const SizedBox(height: 6),
                          ],
                          Text(
                            widget.title,
                            style: TextStyle(
                              fontSize: 15,
                              height: 20 / 15,
                              fontWeight: FontWeight.w600,
                              color: p.title,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.body,
                            style: TextStyle(fontSize: 13.5, height: 19 / 13.5, color: p.body),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (widget.counter != null)
                        Text(widget.counter!, style: TextStyle(fontSize: 12, color: p.muted)),
                      Expanded(
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 4,
                          children: [
                            if (widget.onSkip != null)
                              _FooterButton(
                                label: 'Skip',
                                color: p.muted,
                                onTap: widget.onSkip!,
                              ),
                            if (widget.onBack != null)
                              _FooterButton(
                                label: 'Back',
                                color: p.muted,
                                onTap: widget.onBack!,
                              ),
                            _FooterButton(
                              label: widget.primaryLabel,
                              color: GlassButtons.enabled
                                  ? GlassButtons.accent(
                                      Theme.of(context).brightness,
                                    )
                                  : widget.primaryFilled
                                  ? Colors.white
                                  : p.accent,
                              background: !widget.primaryFilled
                                  ? null
                                  : GlassButtons.enabled
                                  ? GlassButtons.choiceFill(
                                      Theme.of(context).brightness,
                                      selected: true,
                                    )
                                  : p.accent,
                              bold: true,
                              onTap: widget.onNext,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    Widget bubble = SizedBox(
      width: width,
      child: widget.pointer == TourPointer.none
          ? card
          : Stack(
              clipBehavior: Clip.none,
              children: [
                card,
                if (_pointerX != null)
                  Positioned(
                    left: _pointerX! - 8,
                    top: widget.pointer == TourPointer.up ? -7 : null,
                    bottom: widget.pointer == TourPointer.down ? -7 : null,
                    child: CustomPaint(
                      size: const Size(16, 8),
                      painter: _PointerPainter(
                        up: widget.pointer == TourPointer.up,
                        fill: p.bubble,
                        stroke: p.border,
                      ),
                    ),
                  ),
              ],
            ),
    );

    if (reduceMotion || widget.pointer == TourPointer.none) return bubble;
    // The step's bubble waits for the cut-out to finish gliding onto its
    // target, then fades and settles in: the eye follows the cut-out first,
    // and the bubble never appears next to an empty spot.
    const settle = Duration(milliseconds: 360);
    final glide = AppTour.glideDuration;
    final total = glide + settle;
    return TweenAnimationBuilder<double>(
      key: ValueKey(widget.targetKey ?? widget.title),
      tween: Tween(begin: 0, end: 1),
      duration: total,
      curve: Interval(
        glide.inMilliseconds * 0.8 / total.inMilliseconds,
        1,
        curve: Curves.easeOutCubic,
      ),
      builder: (_, t, child) {
        final dy = (1 - t) * (widget.pointer == TourPointer.down ? -8 : 8);
        return Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, dy), child: child),
        );
      },
      child: bubble,
    );
  }
}

class _FooterButton extends StatelessWidget {
  const _FooterButton({
    required this.label,
    required this.color,
    required this.onTap,
    this.background,
    this.bold = false,
  });

  final String label;
  final Color color;
  final Color? background;
  final bool bold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background ?? Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          // A comfortable tap height without making the bubble taller.
          constraints: const BoxConstraints(minHeight: 32, minWidth: 44),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: background != null ? 14 : 10, vertical: 7),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: bold ? FontWeight.w600 : FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PointerPainter extends CustomPainter {
  const _PointerPainter({required this.up, required this.fill, required this.stroke});

  final bool up;
  final Color fill;
  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    // Tip, then the two base corners; the base overlaps the card's border by
    // a pixel so the seam disappears.
    final tip = up ? Offset(w / 2, 0) : Offset(w / 2, h);
    final left = up ? Offset(0, h + 1) : Offset(0, -1);
    final right = up ? Offset(w, h + 1) : Offset(w, -1);
    final path = Path()
      ..moveTo(left.dx, left.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(right.dx, right.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
      Path()
        ..moveTo(left.dx, left.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(right.dx, right.dy),
      Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _PointerPainter old) =>
      old.up != up || old.fill != fill || old.stroke != stroke;
}

/// Registers where a step's target is drawn, for the spotlight and the
/// bubble's pointer (see [AppTour.targetRect]).
class _TourAnchor extends StatefulWidget {
  const _TourAnchor({required this.stepKey, required this.child});

  final GlobalKey stepKey;
  final Widget child;

  @override
  State<_TourAnchor> createState() => _TourAnchorState();
}

class _TourAnchorState extends State<_TourAnchor> {
  @override
  void initState() {
    super.initState();
    AppTour._anchors[widget.stepKey] = context;
  }

  @override
  void didUpdateWidget(covariant _TourAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stepKey != widget.stepKey) {
      if (AppTour._anchors[oldWidget.stepKey] == context) {
        AppTour._anchors.remove(oldWidget.stepKey);
      }
      AppTour._anchors[widget.stepKey] = context;
    }
  }

  @override
  void dispose() {
    if (AppTour._anchors[widget.stepKey] == context) {
      AppTour._anchors.remove(widget.stepKey);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The tour's dimmed layer, with a rounded cut-out and a pulsing ring that
/// glide from one target to the next.
///
/// Each glide starts from wherever the cut-out is drawn right now and ends on
/// the target's *live* position, so it lands correctly even while Profile's
/// list is still scrolling the target into view. Between steps (a tab change,
/// or a welcome / finish card) the cut-out closes where it is; the next step
/// opens it from there.
class _TourSpotlightLayer extends StatefulWidget {
  const _TourSpotlightLayer({required this.closing, required this.onClosed});

  final ValueListenable<bool> closing;
  final VoidCallback onClosed;

  @override
  State<_TourSpotlightLayer> createState() => _TourSpotlightLayerState();
}

class _TourSpotlightLayerState extends State<_TourSpotlightLayer>
    with TickerProviderStateMixin {
  static const double _pad = AppTour._targetPad;

  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  late final AnimationController _glide = AnimationController(
    vsync: this,
    duration: AppTour.glideDuration,
  );
  /// Keeps the cut-out on its target after a glide lands, while Profile's list
  /// may still be scrolling it into view — and then stops. It runs only from a
  /// retarget until the target has held still for [_settleFrames] frames, and
  /// asks for a repaint only when the target actually moved. A ticker left
  /// running for the whole tour redrew the full-screen blur on every frame of
  /// a step where nothing moves (measured: a frame presented continuously).
  late final Ticker _watch = createTicker(_onWatchTick);
  final ValueNotifier<int> _moved = ValueNotifier(0);
  RRect? _lastLive;
  int _stillFrames = 0;
  static const int _settleFrames = 30; // about half a second

  /// Where the current glide started, and the step it is heading for (null:
  /// closing the cut-out in place).
  RRect _from = RRect.zero;
  GlobalKey? _to;

  /// What was drawn last frame — the start of the next glide.
  RRect _drawn = RRect.zero;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    AppTour.instance.active.addListener(_retarget);
    widget.closing.addListener(_onClosing);
    _fade.forward();
    _retarget();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _glide.duration = _reduceMotion ? Duration.zero : AppTour.glideDuration;
  }

  void _retarget() {
    _from = _drawn;
    _to = AppTour.instance.active.value;
    _glide.forward(from: 0);
    _stillFrames = 0;
    _lastLive = null;
    if (!_watch.isActive) _watch.start();
  }

  void _onWatchTick(Duration _) {
    final live = _holeFor(_to);
    if (live != _lastLive) {
      _lastLive = live;
      _stillFrames = 0;
      // The glide repaints on its own; after it lands, a moving target
      // (scrolling into view) is what needs a repaint.
      if (!_glide.isAnimating) _moved.value++;
    } else if (!_glide.isAnimating && ++_stillFrames >= _settleFrames) {
      _watch.stop();
    }
  }

  void _onClosing() {
    if (!widget.closing.value) {
      _fade.forward();
      return;
    }
    _fade.reverse().whenComplete(() {
      if (mounted && widget.closing.value) widget.onClosed();
    });
  }

  /// The cut-out for [key]'s target right now, or null when it isn't laid out.
  RRect? _holeFor(GlobalKey? key) {
    if (key == null) return null;
    final rect = AppTour.targetRect(key);
    if (rect == null) return null;
    return RRect.fromRectAndRadius(
      rect.inflate(_pad),
      Radius.circular(AppTour.radiusOf(key) + _pad),
    );
  }

  /// The cut-out shrunk to nothing at its own centre: "closed in place". A
  /// cut-out that has never opened closes at the middle of the screen.
  RRect _closed(RRect from, Size screen) {
    final centre = from.width == 0 && from.height == 0 && from.center == Offset.zero
        ? screen.center(Offset.zero)
        : from.center;
    return RRect.fromRectAndRadius(Rect.fromCenter(center: centre, width: 0, height: 0), Radius.zero);
  }

  RRect _current(Size screen) {
    final t = Curves.easeInOutCubic.transform(_glide.value);
    final end = _holeFor(_to) ?? _closed(_from, screen);
    // From a closed cut-out (the first step on a new tab, or after the
    // welcome card) it opens in place, growing out of the target's own
    // centre. Growing from wherever it last closed sent a small square
    // sliding across the screen to the target, which read as a glitch.
    final startClosed = _from.width == 0 && _from.height == 0;
    final start = startClosed ? _closed(end, screen) : _from;
    final drawn = RRect.lerp(start, end, t) ?? end;
    _drawn = drawn;
    return drawn;
  }

  @override
  void dispose() {
    AppTour.instance.active.removeListener(_retarget);
    widget.closing.removeListener(_onClosing);
    _fade.dispose();
    _glide.dispose();
    _watch.dispose();
    _moved.dispose();
    super.dispose();
  }

  /// How soft everything outside the cut-out goes: a light blur, enough to
  /// push the rest of the screen back without making it unreadable.
  static const double _blurSigma = 2;

  @override
  Widget build(BuildContext context) {
    final palette = TourPalette.of(context);
    final frame = Listenable.merge([_glide, _moved]);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The blur, clipped to everything except the cut-out so the target
          // stays sharp. It fades in and out with the dim (by strength, not
          // opacity, which a backdrop blur doesn't take reliably).
          AnimatedBuilder(
            animation: _fade,
            builder: (_, _) {
              final sigma = _blurSigma * Curves.easeOut.transform(_fade.value);
              if (sigma < 0.05) return const SizedBox.expand();
              return ClipPath(
                clipper: _OutsideHoleClipper(hole: _current, reclip: frame),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                  child: const SizedBox.expand(),
                ),
              );
            },
          ),
          FadeTransition(
            opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOut),
            child: CustomPaint(
              size: Size.infinite,
              painter: _SpotlightPainter(
                repaint: frame,
                hole: _current,
                dim: palette.overlay.withValues(alpha: palette.overlayOpacity),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The whole screen minus the spotlight's cut-out, re-clipped every frame as
/// the cut-out glides (or follows a scrolling target).
class _OutsideHoleClipper extends CustomClipper<Path> {
  _OutsideHoleClipper({required this.hole, required Listenable reclip})
      : super(reclip: reclip);

  final RRect Function(Size screen) hole;

  @override
  Path getClip(Size size) {
    final screen = Path()..addRect(Offset.zero & size);
    final r = hole(size);
    if (r.width <= 1 || r.height <= 1) return screen;
    return Path.combine(PathOperation.difference, screen, Path()..addRRect(r));
  }

  @override
  bool shouldReclip(covariant _OutsideHoleClipper oldClipper) => true;
}

class _SpotlightPainter extends CustomPainter {
  _SpotlightPainter({
    required Listenable repaint,
    required this.hole,
    required this.dim,
  }) : super(repaint: repaint);

  final RRect Function(Size screen) hole;
  final Color dim;

  @override
  void paint(Canvas canvas, Size size) {
    final r = hole(size);
    final screen = Offset.zero & size;
    final open = r.width > 1 && r.height > 1;
    if (!open) {
      canvas.drawRect(screen, Paint()..color = dim);
      return;
    }
    // Just the dim with its cut-out: no outline around the target (a blue ring
    // used to pulse here; removed by request).
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(screen), Path()..addRRect(r)),
      Paint()..color = dim,
    );
  }

  // Repaints are driven by the glide and the frame ticker.
  @override
  bool shouldRepaint(covariant _SpotlightPainter old) => old.dim != dim;
}

/// A centred tour card ([AppTour.showCard]) in the top-level overlay: fades
/// and scales in, and out again before reporting. A tap anywhere moves on,
/// like every tour step; Skip reports false.
class _TourCardLayer extends StatefulWidget {
  const _TourCardLayer({required this.onDone, required this.builder});

  final ValueChanged<bool> onDone;
  final Widget Function(void Function(bool result) finish) builder;

  @override
  State<_TourCardLayer> createState() => _TourCardLayerState();
}

class _TourCardLayerState extends State<_TourCardLayer> with SingleTickerProviderStateMixin {
  late final AnimationController _show = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    reverseDuration: const Duration(milliseconds: 220),
  )..forward();
  bool _finishing = false;

  void _finish(bool result) {
    if (_finishing) return;
    _finishing = true;
    _show.reverse().whenComplete(() => widget.onDone(result));
  }

  @override
  void dispose() {
    _show.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(
      parent: _show,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return Stack(
      children: [
        Positioned.fill(
          child: Semantics(
            button: true,
            label: 'Continue',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Haptics.tap();
                _finish(true);
              },
            ),
          ),
        ),
        SafeArea(
          child: Center(
            child: Material(
              type: MaterialType.transparency,
              child: FadeTransition(
                opacity: curved,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
                  child: widget.builder(_finish),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
