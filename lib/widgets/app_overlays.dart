import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import '../theme/glass_surface.dart';

/// Dialogs and bottom sheets that open with the same motion language as the
/// app's container-transform page transitions.
///
/// Flutter's stock `showDialog` uses a fixed 150ms fade + 0.7→1.0 scale that
/// reads noticeably snappier and springier than the rest of AttendEase. These
/// helpers route everything through [AppMotion] so durations, curves and
/// reduced-motion handling live in one place.

/// Max width of a dialog, matching Material's own dialog maximum.
///
/// Flutter's `Dialog` enforces a *minimum* width of 280 and no maximum, so a
/// dialog whose content has unbounded intrinsic width grows to fill the
/// viewport. Phone viewports are narrower than this, so the cap is a no-op
/// there.
const double maxDialogWidth = 560;

/// Drop-in replacement for `showDialog` with the app's scale + fade motion.
///
/// Also clamps text scaling inside the dialog. `AlertDialog` lays its `content`
/// out at intrinsic height with no scroll view of its own, so at large OS font
/// scales a content Column can exceed the viewport and overflow. Clamping the
/// upper bound keeps dialogs legible without letting them grow unbounded;
/// individual dialogs with genuinely long content should still pass a
/// `SingleChildScrollView` as their `content`.
///
/// Width is capped at [maxDialogWidth] for every dialog in the app. This is the
/// single funnel for all of them, so the cap belongs here rather than on each
/// `AlertDialog`.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  bool useRootNavigator = true,
  double maxTextScaleFactor = 1.4,
}) {
  final bool reduceMotion = MediaQuery.of(context).disableAnimations;
  final bool isDark = Theme.of(context).brightness == Brightness.dark;

  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierDismissible
        ? MaterialLocalizations.of(context).modalBarrierDismissLabel
        : null,
    barrierColor:
        barrierColor ??
        (isDark
            ? Colors.black.withValues(alpha: 0.5)
            : const Color(0x4D0F172A)),
    // Dialogs keep the shorter duration — a dialog is small and often
    // dismissed in a hurry, so the smoothness here comes from the easing, not
    // from stretching the timing out. (RawDialogRoute reuses this for the
    // reverse; there is no separate close duration to set.)
    transitionDuration: reduceMotion ? Duration.zero : AppMotion.standard,
    pageBuilder: (context, animation, secondaryAnimation) =>
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: maxTextScaleFactor,
          // Flutter's Dialog has no max width. A dialog whose content has unbounded
          // intrinsic width — the delete-account confirmation's bare TextField, for
          // one — therefore grows to the viewport minus insetPadding: measured
          // 1000 px wide at a 1080 px viewport, overlapping the page behind it.
          // [maxDialogWidth] is Material's dialog max; below that this is a no-op,
          // so phone layouts are untouched.
          //
          // The Center is load-bearing: without it the ConstrainedBox inherits the
          // route's tight constraints and the dialog pins to the left edge.
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: maxDialogWidth),
              child: _GlassDialogTheme(
                child: OneTouchAtATime(child: Builder(builder: builder)),
              ),
            ),
          ),
        ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final Widget frost = _PageFrost(animation: animation);
      if (reduceMotion) {
        return Stack(fit: StackFit.expand, children: [frost, child]);
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: AppMotion.morph,
        reverseCurve: AppMotion.settleReverse,
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          // Outside the fade: a blur inside it sees only the dialog's own layer,
          // and would snap in once the fade ended.
          frost,
          FadeTransition(
            // Opacity leads the scale slightly, so the dialog is already legible
            // as it settles instead of popping into place at the last moment.
            opacity: CurvedAnimation(
              parent: animation,
              curve: const Interval(
                0,
                0.7,
                curve: AppMotion.emphasizedDecelerate,
              ),
              reverseCurve: AppMotion.exit,
            ),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
              child: child,
            ),
          ),
        ],
      );
    },
  );
}

/// Drop-in replacement for `showModalBottomSheet` whose slide-up is timed with
/// [AppMotion] instead of Flutter's default 250ms/200ms pair.
///
/// By default the sheet is height-capped at [maxHeightFactor] of the viewport
/// and its content is wrapped in a scroll view, so a tall sheet — or a short one
/// that grows past the viewport at large OS font scales — scrolls instead of
/// overflowing. The wrapper also lifts content above the soft keyboard *and*
/// above the Android 3-button navigation bar, so call sites should *not* add
/// their own `viewInsets.bottom` or safe-area padding.
///
/// Pass `selfSizing: true` for sheets that manage their own height and expect a
/// bounded constraint — e.g. a frame whose child is `Flexible` around a
/// `ListView`. Those break under the scroll view, which offers infinite height.
/// They still get the same bottom inset applied.
Future<T?> showAppModalSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useSafeArea = false,
  Color? backgroundColor,
  Color? barrierColor,
  ShapeBorder? shape,
  EdgeInsets? padding,
  double maxHeightFactor = 0.85,
  bool selfSizing = false,
}) {
  final bool reduceMotion = MediaQuery.of(context).disableAnimations;
  final bool isDark = Theme.of(context).brightness == Brightness.dark;

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: useSafeArea,
    // The sheet draws its own pane of glass, a little in from the screen's
    // edges, so the route's surface stays out of the way.
    backgroundColor: Colors.transparent,
    barrierColor:
        barrierColor ??
        (isDark
            ? Colors.black.withValues(alpha: 0.55)
            : const Color(0x590F172A)),
    shape: const RoundedRectangleBorder(),
    // Retimed via sheetAnimationStyle rather than by handing in our own
    // transitionAnimationController: the route disposes controllers it creates
    // itself, whereas one we supply would be ours to dispose — and the only
    // hook for that (the future below) fires when the pop *starts*, so
    // disposing there kills the slide-down and strands the sheet on screen.
    sheetAnimationStyle: AnimationStyle(
      duration: reduceMotion ? Duration.zero : AppMotion.morphOpen,
      reverseDuration: reduceMotion ? Duration.zero : AppMotion.morphClose,
    ),
    builder: (context) {
      final Widget content = padding == null
          ? builder(context)
          : Padding(padding: padding, child: builder(context));
      Widget pane(Widget child) => FrostedGlass(
        borderRadius: const BorderRadius.all(Radius.circular(30)),
        color: backgroundColor,
        child: OneTouchAtATime(
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );

      // How much of the sheet's own bottom edge the system covers.
      //
      // The app renders edge-to-edge, so a bottom sheet's box extends to the
      // *physical* screen edge — underneath Android's 3-button navigation bar
      // where one is present. Without this the last rows of a sheet (Semester 8
      // in the Profile semester picker) were painted behind the back / home /
      // recents glyphs.
      //
      // `viewPadding`, not `padding`: `padding` is consumed by ancestor
      // `SafeArea`s and collapses to 0 while the keyboard is up, whereas
      // `viewPadding` is the raw inset the OS reports and nothing can eat it.
      // It is 0 on gesture-navigation and opaque-bar devices — there the OS
      // shrinks the window itself — so this is a no-op and those layouts are
      // unchanged. (Same reasoning as the nav capsule's inset in RootScreen.)
      //
      // `max`, not a sum: an open keyboard is drawn *over* the navigation bar,
      // so the two insets overlap rather than stack. Adding them would leave a
      // nav-bar-sized gap above the keyboard.
      final double bottomInset = math.max(
        MediaQuery.viewInsetsOf(context).bottom,
        MediaQuery.viewPaddingOf(context).bottom,
      );

      // Padding *outside* the pane, so it floats clear of the system bar and
      // the keyboard, and rows never travel underneath either mid-scroll.
      final EdgeInsets margin = const EdgeInsets.all(
        sheetMargin,
      ).copyWith(bottom: sheetMargin + bottomInset);
      if (selfSizing) {
        return Padding(
          padding: margin,
          child: pane(content),
        );
      }
      // Cap at a fraction of the viewport and scroll the overflow. The
      // ConstrainedBox alone is not enough — without the scroll view a Column
      // taller than the cap still throws. The inset comes off the cap so the
      // sheet's overall height (content + inset) still honours it.
      return Padding(
        padding: margin,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight:
                (MediaQuery.sizeOf(context).height * maxHeightFactor -
                        bottomInset)
                    .clamp(0.0, double.infinity),
          ),
          child: pane(SingleChildScrollView(child: content)),
        ),
      );
    },
  );
}

/// Covers the page with [child] while something runs. Call the returned function
/// when it has finished.
///
/// Android's back button closes an ordinary dialog even when a tap beside it
/// does not. The work then ended by closing "the dialog" again, and took the
/// page underneath instead, which on a tab left a black screen. This one stays
/// until it is told to go, and closes itself and nothing else.
VoidCallback showProgressOverlay(
  BuildContext context, {
  Widget child = const Center(
    child: CircularProgressIndicator(color: Colors.white),
  ),
}) {
  final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
  ModalRoute<Object?>? route;
  bool closed = false;
  showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      route = ModalRoute.of(dialogContext);
      return PopScope(canPop: false, child: child);
    },
  );
  return () {
    if (closed) return;
    closed = true;
    if (!navigator.mounted) return;
    final ModalRoute<Object?>? own = route;
    // Not built yet, so nothing can have been opened on top of it.
    if (own == null || own.isCurrent) {
      navigator.pop();
    } else if (own.isActive) {
      navigator.removeRoute(own);
    }
  };
}

extension PopOnce on BuildContext {
  /// Closes this page or dialog, unless it is already on its way out. Closing
  /// twice would take the page underneath with it.
  void popOnce<T extends Object?>([T? result]) {
    if (ModalRoute.of(this)?.isCurrent ?? false) {
      Navigator.of(this).pop(result);
    }
  }
}

/// Lets [child] take one finger at a time.
///
/// Two fingers on two buttons of a dialog pressed both, and each closed what it
/// thought was the dialog: the second one closed the page underneath.
class OneTouchAtATime extends StatefulWidget {
  const OneTouchAtATime({super.key, required this.child});

  final Widget child;

  @override
  State<OneTouchAtATime> createState() => _OneTouchAtATimeState();
}

class _OneTouchAtATimeState extends State<OneTouchAtATime> {
  final Set<int> _down = {};

  void _lift(PointerEvent event) {
    if (_down.remove(event.pointer) && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) => setState(() => _down.add(event.pointer)),
    onPointerUp: _lift,
    onPointerCancel: _lift,
    child: AbsorbPointer(absorbing: _down.isNotEmpty, child: widget.child),
  );
}

/// Space between a sheet and the edges of the screen.
const double sheetMargin = 8;

/// The page behind a dialog, losing focus as the dialog arrives.
class _PageFrost extends StatelessWidget {
  const _PageFrost({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    if (!Glass.blurs(context)) return const SizedBox.shrink();
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final double sigma = 14 * Curves.easeOut.transform(animation.value);
          if (sigma < 0.2) return const SizedBox.expand();
          return BackdropFilter(
            filter: ui.ImageFilter.blur(
              sigmaX: sigma,
              sigmaY: sigma,
              tileMode: TileMode.mirror,
            ),
            child: const SizedBox.expand(),
          );
        },
      ),
    );
  }
}

/// Lets the frosted page show through the dialog standing on it.
class _GlassDialogTheme extends StatelessWidget {
  const _GlassDialogTheme({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DialogTheme(
    data: DialogTheme.of(
      context,
    ).copyWith(backgroundColor: Glass.floating(context)),
    child: child,
  );
}
