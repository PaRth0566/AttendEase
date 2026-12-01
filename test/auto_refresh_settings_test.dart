import 'package:attend_ease/screens/profile/auto_refresh_settings_screen.dart';
import 'package:attend_ease/services/auto_refresh_service.dart';
import 'package:attend_ease/services/portal/portal_credentials_store.dart';
import 'package:attend_ease/services/scheduled_fetch_service.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'pause persists, resume restores nightly fetch, and disconnect removes the login',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'is_setup_complete': true,
        'nightly_fetch_enabled': true,
        'nightly_fetch_hour': 22,
        'nightly_fetch_minute': 15,
        'nightly_fetch_next_at': DateTime(2099).millisecondsSinceEpoch,
      });
      FlutterSecureStorage.setMockInitialValues({
        'svkm_portal_username': 'test1234',
        'svkm_portal_password': 'example',
      });
      const nightlyChannel = MethodChannel('com.parthm.attendease/nightly');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(nightlyChannel, (call) async {
        calls.add(call);
        return call.method == 'schedule' ? true : null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(nightlyChannel, null),
      );

      Future<void> openSettings() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: const AutoRefreshSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tap(String label) async {
        final button = find.text(label);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      const refresh = AutoRefreshService();
      const credentials = PortalCredentialsStore();
      await openSettings();
      await tap('Pause Auto-Refresh');
      expect(await credentials.has(), isTrue);
      expect(await refresh.status(), containsPair('paused', true));
      expect((await ScheduledFetchService.load()).enabled, isTrue);
      expect(calls.map((call) => call.method), ['cancel']);

      await ScheduledFetchService.ensureScheduled();
      await ScheduledFetchService.runScheduled();
      expect(calls.map((call) => call.method), ['cancel']);
      final evening = DateTime.utc(2026, 11, 28, 15, 30);
      expect(
        (await refresh.scheduledFetch(now: evening)).outcome,
        NightlyOutcome.skipped,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await openSettings();
      final fetchNow = find.widgetWithText(OutlinedButton, 'Fetch Now');
      expect(tester.widget<OutlinedButton>(fetchNow).onPressed, isNotNull);
      await tap('Resume Auto-Refresh');
      expect(await refresh.status(), containsPair('paused', false));
      expect(calls.map((call) => call.method), ['cancel', 'schedule']);
      final scheduledAt = DateTime.fromMillisecondsSinceEpoch(
        calls.last.arguments['at'] as int,
      );
      expect(
        TimeOfDay.fromDateTime(scheduledAt),
        const TimeOfDay(hour: 22, minute: 15),
      );

      await tap('Pause Auto-Refresh');
      await tap('Disconnect SAP Portal');
      await tap('Cancel');
      expect(await credentials.has(), isTrue);
      await tap('Disconnect SAP Portal');
      await tap('Disconnect');
      expect(await credentials.read(), isNull);
      expect(await refresh.status(), {'enrolled': false});
      expect((await ScheduledFetchService.load()).enabled, isFalse);
      expect(find.text('Enable Auto-Refresh'), findsOneWidget);

      await credentials.write('test5678', 'example');
      expect(await refresh.status(), containsPair('paused', false));
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
