// The scope is marked experimental, but this app vendors the package, so it
// cannot change underneath.
// ignore_for_file: experimental_member_use

import 'dart:math' as math;
import 'dart:ui' show Display;

import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Gives each phone the best glass it can draw without dropping frames.
///
/// * `premium` bends the page through the glass.
/// * `standard` frosts it, with a lit rim.
/// * `minimal` is a blur and a tint, with no shader at all.
///
/// A new phone is measured over its first few seconds, then watched: two slow
/// seconds in a row drop it a tier. It never climbs back within a session, or a
/// phone on the border would flicker between two looks. The result is
/// remembered, so the next launch opens on the right tier instead of stuttering
/// through the measurement again.
class DeviceGlassScope extends StatefulWidget {
  const DeviceGlassScope({super.key, required this.prefs, required this.child});

  final SharedPreferences prefs;
  final Widget child;

  /// Holds the app at one tier, to look at it on a machine too slow to keep it:
  /// `--dart-define=GLASS_QUALITY=premium` on an emulator. Off in normal builds.
  static final GlassQuality? pinned = GlassQuality.values
      .asNameMap()[const String.fromEnvironment('GLASS_QUALITY')];

  static const String qualityKey = 'glass_quality';
  static const String measuredAtKey = 'glass_quality_measured_at';

  /// A phone that was only hot, or busy, gets another chance after this long.
  static const Duration remeasureAfter = Duration(days: 3);

  /// The remembered tier, or null when the phone should be measured.
  static GlassQuality? remembered(SharedPreferences prefs, DateTime now) {
    final int? measuredAt = prefs.getInt(measuredAtKey);
    if (measuredAt == null) return null;
    final Duration age = now.difference(
      DateTime.fromMillisecondsSinceEpoch(measuredAt),
    );
    if (age.isNegative || age > remeasureAfter) return null;
    return GlassQuality.values.asNameMap()[prefs.getString(qualityKey)];
  }

  /// Time to draw one frame at [refreshRate], in whole milliseconds. A 120 Hz
  /// screen has half the time a 60 Hz one does.
  static int frameBudget(double refreshRate) =>
      (1000 / refreshRate.clamp(60.0, 120.0)).floor();

  @override
  State<DeviceGlassScope> createState() => _DeviceGlassScopeState();
}

class _DeviceGlassScopeState extends State<DeviceGlassScope>
    with WidgetsBindingObserver {
  late GlassQuality? _quality = DeviceGlassScope.remembered(
    widget.prefs,
    DateTime.now(),
  );

  /// The fastest rate seen. Adaptive panels slow down when nothing moves, and
  /// following them down would restart the measurement every time.
  double _refreshRate = 60;

  @override
  void initState() {
    super.initState();
    _readRefreshRate();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final double before = _refreshRate;
    _readRefreshRate();
    if (_refreshRate != before) setState(() {});
  }

  void _readRefreshRate() {
    for (final Display display
        in WidgetsBinding.instance.platformDispatcher.displays) {
      _refreshRate = math.max(_refreshRate, display.refreshRate);
    }
  }

  void _remember(GlassAdaptiveDiagnostic change) {
    if (DeviceGlassScope.pinned != null) return;
    if (change.reason != GlassQualityChangeReason.warmupComplete &&
        change.reason != GlassQualityChangeReason.thermalDegradation) {
      return;
    }
    _quality = change.to;
    widget.prefs
      ..setString(DeviceGlassScope.qualityKey, change.to.name)
      ..setInt(
        DeviceGlassScope.measuredAtKey,
        DateTime.now().millisecondsSinceEpoch,
      );
  }

  @override
  Widget build(BuildContext context) {
    final int budget = DeviceGlassScope.frameBudget(_refreshRate);
    return GlassAdaptiveScope(
      minQuality: DeviceGlassScope.pinned ?? GlassQuality.minimal,
      initialQuality: DeviceGlassScope.pinned ?? _quality,
      targetFrameMs: budget,
      // 20 ms at 60 Hz, 10 ms at 120 Hz.
      warmupPremiumThresholdMs: budget * 1.25,
      allowStepUp: false,
      onDiagnostic: _remember,
      child: widget.child,
    );
  }
}
