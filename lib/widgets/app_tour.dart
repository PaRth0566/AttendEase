import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';

/// App-wide guided tour: one walkthrough across Dashboard → Calendar → Profile.
///
/// [RootScreen] owns the tabs, so it drives the sequence (switching tabs
/// between segments) and listens to [instance] for replay requests. Individual
/// screens only wrap their targets with [AppTour.step]; they don't start or
/// orchestrate anything.
class AppTour extends ChangeNotifier {
  AppTour._();
  static final AppTour instance = AppTour._();

  /// Ask [RootScreen] to (re)play the tour from the start. Fired by the
  /// "Take a tour" tile in Profile.
  void requestStart() => notifyListeners();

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
  static final GlobalKey dashUpload = GlobalKey();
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
  static final GlobalKey profReports = GlobalKey();
  static final GlobalKey profSync = GlobalKey();
  static final GlobalKey profAccount = GlobalKey();
  static final GlobalKey profTour = GlobalKey();

  /// Wraps [child] as one tour step, themed to the app and advancing on a tap
  /// *anywhere* — the highlighted target advances by default, and the
  /// [onBarrierClick] below makes the dimmed area advance too. At rest (no tour
  /// running) a [Showcase] just renders its [child], so this is free to leave
  /// in the tree permanently.
  static Showcase step(
    BuildContext context, {
    required GlobalKey key,
    required String title,
    required String description,
    required Widget child,
    // Off by default. The whole app sits inside a horizontal PageView (the tab
    // strip), and showcaseview's auto-scroll calls Scrollable.ensureVisible,
    // which scrolls *every* scrollable ancestor — including that PageView — to
    // centre the target. For a small, off-centre target (an AppBar button, the
    // nav bar) that lurches the page sideways and snaps back on every step.
    // Enable it only for targets that sit below the fold in a vertical list
    // (Profile), where the target is full-width so the PageView never moves and
    // only the list scrolls.
    bool autoScroll = false,
  }) {
    final theme = Theme.of(context);
    return Showcase(
      key: key,
      title: title,
      description: description,
      tooltipBackgroundColor: theme.cardColor,
      textColor:
          theme.textTheme.bodyLarge?.color ?? theme.colorScheme.onSurface,
      tooltipBorderRadius: BorderRadius.circular(12),
      targetBorderRadius: BorderRadius.circular(12),
      enableAutoScroll: autoScroll,
      onBarrierClick: () => ShowcaseView.get().next(),
      child: child,
    );
  }
}
