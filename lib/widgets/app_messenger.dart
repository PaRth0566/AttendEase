import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'app_toast.dart';
import 'toast_message.dart';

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
///
/// It also draws them: screens show a plain [SnackBar], with text alone or with
/// an icon beside it, and it appears as an [AppToast]. The website draws its
/// own.
class AppMessenger extends ScaffoldMessenger {
  const AppMessenger({super.key, required super.child});

  @override
  ScaffoldMessengerState createState() => _AppMessengerState();
}

class _AppMessengerState extends ScaffoldMessengerState {
  /// The message a repeat would be a copy of, or null when a repeat should show.
  ({SnackBar bar, _SnackController controller})? _current;
  Timer? _currentTimer;

  /// The toast on screen, or null once it is on its way out.
  ToastLife? _life;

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
    final AppToast? toast = kIsWeb ? null : _toastOf(snackBar);
    final shown = super.showSnackBar(
      toast ?? snackBar,
      // Always the same one in the app: a change of style replaces Flutter's
      // animation, which strands a message that is still leaving on it.
      snackBarAnimationStyle: kIsWeb ? snackBarAnimationStyle : AppToast.style,
    );
    _life = toast?.life;
    if (toast != null) unawaited(shown.closed.then((_) => toast.life.stop()));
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
    _endLife();
    super.hideCurrentSnackBar(reason: reason);
  }

  @override
  void removeCurrentSnackBar({
    SnackBarClosedReason reason = SnackBarClosedReason.remove,
  }) {
    _forgetCurrent();
    _endLife();
    super.removeCurrentSnackBar(reason: reason);
  }

  void _forgetCurrent() {
    _currentTimer?.cancel();
    _currentTimer = null;
    _current = null;
  }

  void _endLife() {
    _life?.stop();
    _life = null;
  }

  @override
  void dispose() {
    _currentTimer?.cancel();
    _endLife();
    super.dispose();
  }

  /// Bars with an action are never repeats: two "deleted" bars can read the
  /// same while their Undo buttons restore different records.
  static bool _isRepeat(SnackBar shown, SnackBar next) {
    if (shown.action != null || next.action != null) return false;
    final text = _textOf(next.content);
    return text != null && text == _textOf(shown.content);
  }

  /// [bar] as the app draws it, or null if it holds something other than words.
  AppToast? _toastOf(SnackBar bar) {
    final String? text = _textOf(bar.content);
    if (text == null) return null;
    final Widget? beside = switch (bar.content) {
      Row(:final children) when children.first is! Flexible => children.first,
      _ => null,
    };
    late final ToastLife life;
    life = ToastLife(
      duration: bar.duration,
      waits: bar.action == null,
      end: (reason) {
        // Another message may have taken its place by now.
        if (!mounted || !identical(_life, life)) return;
        switch (reason) {
          case SnackBarClosedReason.swipe || SnackBarClosedReason.dismiss:
            removeCurrentSnackBar(reason: reason);
          case _:
            hideCurrentSnackBar(reason: reason);
        }
      },
    );
    return AppToast(
      message: ToastMessage.of(
        text,
        kind: beside is Icon ? ToastMessage.kindOfIcon(beside.icon) : null,
      ),
      leading: beside is Icon ? null : beside,
      action: bar.action,
      margin: bar.margin,
      width: bar.width,
      duration: bar.duration,
      life: life,
    );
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
