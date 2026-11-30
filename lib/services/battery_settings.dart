import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/services.dart';

/// Whether Android lets AttendEase run in the background unhindered, and a
/// shortcut to the screen that changes it (see MainActivity's battery
/// channel).
///
/// The nightly SAP fetch depends on it: with battery optimization on, Android
/// won't fire its alarm on the minute (up to 10 minutes late), refuses a
/// foreground service, and can kill it on a phone short of memory. Android
/// only; elsewhere it reports "fine" so nothing nags.
class BatterySettings {
  BatterySettings._();

  static const MethodChannel _channel = MethodChannel('com.parthm.attendease/battery');

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// True when the app is exempt from battery optimization ("Unrestricted").
  static Future<bool> isUnrestricted() async {
    if (!_android) return true;
    try {
      return await _channel.invokeMethod<bool>('isUnrestricted') ?? true;
    } catch (e) {
      debugPrint('[Battery] check failed: $e');
      return true;
    }
  }

  /// Opens this app's App info page, where Battery → Unrestricted lives.
  /// False if it couldn't be opened.
  static Future<bool> openAppSettings() async {
    if (!_android) return false;
    try {
      return await _channel.invokeMethod<bool>('openAppBatterySettings') ?? false;
    } catch (e) {
      debugPrint('[Battery] open failed: $e');
      return false;
    }
  }
}
