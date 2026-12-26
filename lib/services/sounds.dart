import 'dart:async' show scheduleMicrotask, unawaited;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every sound the app makes, and the one switch that turns them off.
///
/// Only the main things you can press make a sound, unlike `Haptics`, which
/// answers everything:
///
/// * [tap] — a main button. Every `ElevatedButton` and `FilledButton` gets it
///   from the theme (see `HapticSplashFactory`). Call it only for a main button
///   that is neither.
/// * [toggle] — a switch. `LensSwitch` plays it.
/// * [step] — a step of the vibration strength slider.
/// * [notify] — the app has something to say that is neither good nor bad.
/// * [success] / [error] — how it turned out. `Haptics.success` and
///   `Haptics.error` play these, so nothing else should.
///
/// Android only. Only a phone on silent mutes them; see UiSounds.kt.
class Sounds {
  Sounds._();

  static const String preferenceKey = 'sounds_enabled';

  static const MethodChannel _channel = MethodChannel(
    'com.parthm.attendease/sounds',
  );

  static bool _enabled = true;
  static bool _tapPending = false;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Whether the student wants sounds. On until they turn it off.
  static bool get enabled => _enabled;

  /// Restores the saved choice. Called once, before the first frame.
  static void initialize(SharedPreferences prefs) {
    _enabled = prefs.getBool(preferenceKey) ?? true;
    if (_enabled) unawaited(_send('load'));
  }

  /// Turns sounds on or off and remembers it.
  static Future<void> setEnabled(bool value) async {
    _enabled = value;
    // Turning it on answers with the thing just turned on.
    if (value) toggle(true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(preferenceKey, value);
  }

  /// A main button press.
  ///
  /// Held until the tap's own handler has run, so that a handler that already
  /// knows how it turned out plays that instead of both.
  static void tap() {
    if (!_enabled || _tapPending) return;
    _tapPending = true;
    scheduleMicrotask(() {
      if (_tapPending) _play('tap');
    });
  }

  static void success() => _play('success');

  static void error() => _play('error');

  static void toggle(bool on) => _play(on ? 'toggleOn' : 'toggleOff');

  static void notify() => _play('notify');

  static void step() => _play('step');

  static void _play(String name) {
    _tapPending = false;
    if (_enabled) unawaited(_send('play', name));
  }

  static Future<void> _send(String method, [String? name]) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>(method, name);
    } catch (error) {
      debugPrint('[Sounds] $method skipped: $error');
    }
  }
}
