import 'dart:async';

import 'package:flutter/material.dart';

typedef _SnackController =
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>;

/// The app's [ScaffoldMessenger]: one message at a time, never a queue.
///
/// Flutter's own messenger lines snack bars up, so ten taps on a button that
/// answers "Please fill all fields" played that message ten times over, long
/// after the tapping stopped. Mounted once in `MaterialApp.builder`, this is
/// what `ScaffoldMessenger.of` finds on every screen, so no screen has to
/// guard against it:
///
///  * a message already on screen is not shown again;
///  * a different message replaces the one on screen instead of waiting.
class AppMessenger extends ScaffoldMessenger {
  const AppMessenger({super.key, required super.child});

  @override
  ScaffoldMessengerState createState() => _AppMessengerState();
}

class _AppMessengerState extends ScaffoldMessengerState {
  /// The message a repeat would be a copy of, or null when a repeat should show.
  ({SnackBar bar, _SnackController controller})? _current;
  Timer? _currentTimer;

  @override
  _SnackController showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    final current = _current;
    if (current != null && _isRepeat(current.bar, snackBar)) {
      return current.controller;
    }

    clearSnackBars();
    final shown = super.showSnackBar(
      snackBar,
      snackBarAnimationStyle: snackBarAnimationStyle,
    );
    _current = (bar: snackBar, controller: shown);
    // Halfway through its life a message stops blocking repeats. Otherwise a
    // retry that fails just as the first failure is leaving would say nothing.
    _currentTimer = Timer(snackBar.duration ~/ 2, _forgetCurrent);
    return shown;
  }

  // Every way a snack bar leaves (timeout, swipe, action, clear) comes through
  // one of these two.
  @override
  void hideCurrentSnackBar({
    SnackBarClosedReason reason = SnackBarClosedReason.hide,
  }) {
    _forgetCurrent();
    super.hideCurrentSnackBar(reason: reason);
  }

  @override
  void removeCurrentSnackBar({
    SnackBarClosedReason reason = SnackBarClosedReason.remove,
  }) {
    _forgetCurrent();
    super.removeCurrentSnackBar(reason: reason);
  }

  void _forgetCurrent() {
    _currentTimer?.cancel();
    _currentTimer = null;
    _current = null;
  }

  @override
  void dispose() {
    _currentTimer?.cancel();
    super.dispose();
  }

  /// Bars with an action are never repeats: two "deleted" bars can read the
  /// same while their Undo buttons restore different records.
  static bool _isRepeat(SnackBar shown, SnackBar next) {
    if (shown.action != null || next.action != null) return false;
    final text = _textOf(next.content);
    return text != null && text == _textOf(shown.content);
  }

  /// The words in [content], for the two shapes the app uses: plain text, and
  /// a row of an icon and text. Null for anything else.
  static String? _textOf(Widget content) => switch (content) {
    Text(:final data) => data,
    Flexible(:final child) => _textOf(child),
    Row(:final children) => children.map(_textOf).nonNulls.firstOrNull,
    _ => null,
  };
}
