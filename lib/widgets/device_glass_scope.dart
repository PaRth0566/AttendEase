// The scope is marked experimental, but this app vendors the package, so it
// cannot change underneath.
// ignore_for_file: experimental_member_use

import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Picks the glass a phone draws, by its Android version and nothing else.
///
/// * Android 13 and up gets `premium`: the jelly nav bar, and the blur behind
///   the page titles.
/// * Older ones get `standard`: a frosted nav bar, and titles the page fades
///   out under.
///
/// It used to go by how fast the phone drew. A good phone could pass one minute
/// and fail the next, and went back and forth between two navbars and two
/// headers. A version cannot change while the app is open.
class DeviceGlassScope extends StatelessWidget {
  const DeviceGlassScope({
    super.key,
    required this.androidVersion,
    required this.child,
  });

  /// The phone's API level, from [readAndroidVersion].
  final int? androidVersion;
  final Widget child;

  /// Android 13.
  static const int newLookFrom = 33;

  /// Holds the app at one tier, to look at it on another version of Android:
  /// `--dart-define=GLASS_QUALITY=standard`. Off in normal builds.
  static final GlassQuality? pinned = GlassQuality.values
      .asNameMap()[const String.fromEnvironment('GLASS_QUALITY')];

  static const MethodChannel _channel = MethodChannel(
    'com.parthm.attendease/device',
  );

  /// The phone's API level: 33 for Android 13. Null if it cannot be read.
  static Future<int?> readAndroidVersion() async {
    try {
      return await _channel.invokeMethod<int>('androidVersion');
    } catch (error) {
      debugPrint('Android version unknown: $error');
      return null;
    }
  }

  static GlassQuality tierFor(int? androidVersion) =>
      androidVersion != null && androidVersion < newLookFrom
      ? GlassQuality.standard
      : GlassQuality.premium;

  /// Whether this phone gets the new look. True where there is no scope.
  static bool hasNewLook(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Look>()?.isNew ?? true;

  @override
  Widget build(BuildContext context) {
    final GlassQuality tier = pinned ?? tierFor(androidVersion);
    return _Look(
      isNew: tier == GlassQuality.premium,
      child: GlassAdaptiveScope(
        // The same floor and ceiling: the package times each frame, but has
        // nothing to choose between. Only without shaders may it go lower.
        minQuality: ImageFilter.isShaderFilterSupported
            ? tier
            : GlassQuality.minimal,
        maxQuality: tier,
        allowStepUp: false,
        child: child,
      ),
    );
  }
}

class _Look extends InheritedWidget {
  const _Look({required this.isNew, required super.child});

  final bool isNew;

  @override
  bool updateShouldNotify(_Look old) => old.isNew != isNew;
}
