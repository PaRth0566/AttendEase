import 'dart:async' show scheduleMicrotask, unawaited;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every vibration the app makes, and the one switch that turns them off.
///
/// Most screens never call this. Anything drawn with ink — buttons, icon
/// buttons, list tiles, chips, menu items, cards — gets [tap] from the theme's
/// splash (see `HapticSplashFactory`), so a new button has haptics the moment
/// it is written. Call this class directly for what ink cannot see (switches,
/// bare `GestureDetector`s, swipes) or when a tap means more than "tapped":
///
/// * [selection] — a value changed: a tab, a day, a switch.
/// * [impact] — something was recorded: a lecture marked present or absent.
/// * [heavy] — something was removed: a delete, a log out.
/// * [success] / [error] — how it turned out, next to the message saying so.
///
/// App only. Browsers mostly cannot vibrate, so on web every call is a no-op.
class Haptics {
  Haptics._();

  static const String preferenceKey = 'haptics_enabled';

  static const MethodChannel _channel = MethodChannel(
    'com.parthm.attendease/haptics',
  );

  static bool _enabled = true;
  static bool _tapPending = false;

  /// Whether the student wants haptics. On until they turn it off.
  static bool get enabled => _enabled;

  /// Restores the saved choice. Called once, before the first frame.
  static void initialize(SharedPreferences prefs) {
    _enabled = prefs.getBool(preferenceKey) ?? true;
    if (!_enabled) unawaited(_applyToWindow());
  }

  /// Turns haptics on or off and remembers it.
  static Future<void> setEnabled(bool value) async {
    _enabled = value;
    await _applyToWindow();
    // Turning it on answers with the thing just turned on.
    if (value) selection();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(preferenceKey, value);
  }

  /// A plain button press.
  ///
  /// Held until the tap's own handler has run, so a handler that asks for
  /// something more specific replaces this rather than buzzing on top of it.
  static void tap() {
    if (!_enabled || kIsWeb || _tapPending) return;
    _tapPending = true;
    scheduleMicrotask(() {
      if (!_tapPending) return;
      _tapPending = false;
      if (_enabled) unawaited(HapticFeedback.lightImpact());
    });
  }

  static void selection() => _play(HapticFeedback.selectionClick);

  static void impact() => _play(HapticFeedback.mediumImpact);

  // Not `heavyImpact`: on Android that is CONTEXT_CLICK, which most phones play
  // softer than a plain tap. `vibrate` is LONG_PRESS, the firm one.
  static void heavy() => _play(HapticFeedback.vibrate);

  static void success() => _play(HapticFeedback.successNotification);

  static void error() => _play(HapticFeedback.errorNotification);

  static void _play(Future<void> Function() feedback) {
    _tapPending = false;
    if (!_enabled || kIsWeb) return;
    unawaited(feedback());
  }

  /// Flutter's own widgets vibrate without asking this class — the date and
  /// time pickers, long-pressing text — so "off" is also set on the Android
  /// window, which every one of those goes through. See MainActivity.
  static Future<void> _applyToWindow() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('setEnabled', _enabled);
    } catch (error) {
      debugPrint('[Haptics] window setting skipped: $error');
    }
  }
}
