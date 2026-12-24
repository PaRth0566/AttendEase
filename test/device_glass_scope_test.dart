import 'package:attend_ease/widgets/device_glass_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime(2026, 12, 24, 12);

  Future<GlassQuality?> remembered(String? quality, Duration? age) async {
    SharedPreferences.setMockInitialValues({
      DeviceGlassScope.qualityKey: ?quality,
      if (age != null)
        DeviceGlassScope.measuredAtKey: now
            .subtract(age)
            .millisecondsSinceEpoch,
    });
    return DeviceGlassScope.remembered(
      await SharedPreferences.getInstance(),
      now,
    );
  }

  test('a new phone is measured', () async {
    expect(await remembered(null, null), isNull);
  });

  test('a measured phone opens on its own tier', () async {
    for (final quality in GlassQuality.values) {
      expect(await remembered(quality.name, const Duration(hours: 2)), quality);
    }
  });

  test('an old, future or unknown result is measured again', () async {
    final stale = DeviceGlassScope.remeasureAfter + const Duration(minutes: 1);
    expect(await remembered('minimal', stale), isNull);
    expect(await remembered('minimal', const Duration(days: -1)), isNull);
    expect(await remembered('ultra', const Duration(hours: 2)), isNull);
  });

  test('a faster screen leaves less time for each frame', () {
    expect(DeviceGlassScope.frameBudget(60), 16);
    expect(DeviceGlassScope.frameBudget(90), 11);
    expect(DeviceGlassScope.frameBudget(120), 8);
    // Rates outside the range the glass is tuned for are held to its ends.
    expect(DeviceGlassScope.frameBudget(1), 16);
    expect(DeviceGlassScope.frameBudget(165), 8);
  });
}
