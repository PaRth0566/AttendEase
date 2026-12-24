// The scope is experimental, but vendored.
// ignore_for_file: experimental_member_use

import 'package:attend_ease/widgets/device_glass_scope.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/utils/glass_quality_adapter.dart';

void main() {
  test('Android 13 and up gets the new look, older ones the simpler one', () {
    for (var api = 24; api <= 32; api++) {
      expect(DeviceGlassScope.tierFor(api), GlassQuality.standard, reason: '$api');
    }
    for (var api = 33; api <= 40; api++) {
      expect(DeviceGlassScope.tierFor(api), GlassQuality.premium, reason: '$api');
    }
    expect(DeviceGlassScope.tierFor(null), GlassQuality.premium);
  });

  group('the version', () {
    const channel = MethodChannel('com.parthm.attendease/device');
    final messenger = TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('comes from the phone', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'androidVersion' ? 34 : null,
      );
      expect(await DeviceGlassScope.readAndroidVersion(), 34);
    });

    test('is unknown rather than an error when it cannot be read', () async {
      expect(await DeviceGlassScope.readAndroidVersion(), isNull);
    });
  });

  group('while the app is open', () {
    // The headless renderer has no shaders, which pins the simplest tier.
    setUp(() => GlassQualityAdapter.skipStaticProbeForTesting = true);
    tearDown(() {
      GlassQualityAdapter.skipStaticProbeForTesting = false;
      GlassQualityAdapter.clearSessionCache();
    });

    for (final (version, tier) in [
      (32, GlassQuality.standard),
      (33, GlassQuality.premium),
    ]) {
      testWidgets('API $version keeps its look, here and back again', (
        tester,
      ) async {
        late GlassQuality shown;
        await tester.pumpWidget(
          DeviceGlassScope(
            androidVersion: version,
            child: Builder(
              builder: (context) {
                shown = GlassAdaptiveScopeData.of(context).effectiveQuality;
                return const SizedBox();
              },
            ),
          ),
        );
        expect(shown, tier);
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.paused,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pumpAndSettle();
        }
        expect(shown, tier);
        // Nothing above or below it to move to.
        final scope = tester.widget<GlassAdaptiveScope>(
          find.byType(GlassAdaptiveScope),
        );
        expect(scope.maxQuality, tier);
        expect(scope.allowStepUp, isFalse);
      });
    }
  });
}
