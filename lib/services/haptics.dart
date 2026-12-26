import 'dart:async' show scheduleMicrotask, unawaited;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sounds.dart';

/// How firm the app's vibrations are, softest first. The names are saved on
/// phones and sent to MainActivity.
enum HapticStrength {
  /// Barely there.
  faint,

  /// A small tick.
  light,

  /// A crisp click.
  normal,

  /// A short, solid knock.
  firm,

  /// A full-force thump, long enough to feel through a case.
  strong,
}

/// Every vibration the app makes, the one switch that turns them off, and how
/// firm they are.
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
///   These play their sound too, which has its own switch. See [Sounds].
///
/// App only. Browsers mostly cannot vibrate, so on web every call is a no-op.
class Haptics {
  Haptics._();

  static const String preferenceKey = 'haptics_enabled';
  static const String strengthKey = 'haptics_strength';

  /// What this phone's owner chose, kept when an account signs out.
  static const Set<String> preferenceKeys = {preferenceKey, strengthKey};

  static const MethodChannel _channel = MethodChannel(
    'com.parthm.attendease/haptics',
  );

  static bool _enabled = true;
  static HapticStrength _strength = HapticStrength.normal;
  static bool _tapPending = false;

  /// Whether the student wants haptics. On until they turn it off.
  static bool get enabled => _enabled;

  static HapticStrength get strength => _strength;

  /// Restores the saved choice. Called once, before the first frame.
  static void initialize(SharedPreferences prefs) {
    _enabled = prefs.getBool(preferenceKey) ?? true;
    _strength =
        HapticStrength.values.asNameMap()[prefs.getString(strengthKey)] ??
        HapticStrength.normal;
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

  /// Changes how firm every vibration is, and answers with a sample of it.
  static Future<void> setStrength(HapticStrength value) async {
    _strength = value;
    impact();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(strengthKey, value.name);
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
      if (_enabled) unawaited(_perform('tap', HapticFeedback.lightImpact));
    });
  }

  static void selection() => _play('selection', HapticFeedback.selectionClick);

  static void impact() => _play('impact', HapticFeedback.mediumImpact);

  // Not `heavyImpact`: on Android that is CONTEXT_CLICK, which most phones play
  // softer than a plain tap. `vibrate` is LONG_PRESS, the firm one.
  static void heavy() => _play('heavy', HapticFeedback.vibrate);

  static void success() {
    Sounds.success();
    _play('success', HapticFeedback.successNotification);
  }

  static void error() {
    Sounds.error();
    _play('error', HapticFeedback.errorNotification);
  }

  static void _play(String kind, Future<void> Function() system) {
    _tapPending = false;
    if (!_enabled || kIsWeb) return;
    unawaited(_perform(kind, system));
  }

  /// Android's touch feedback has one fixed strength, and how hard that is
  /// differs by phone, so MainActivity plays every level to keep them apart.
  static Future<void> _perform(
    String kind,
    Future<void> Function() system,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.android) return system();
    try {
      await _channel.invokeMethod<void>('play', {
        'kind': kind,
        'strength': _strength.name,
      });
    } catch (error) {
      debugPrint('[Haptics] strength skipped: $error');
      await system();
    }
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
