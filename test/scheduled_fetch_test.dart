import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attend_ease/services/auto_refresh_service.dart';
import 'package:attend_ease/services/scheduled_fetch_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a night when the portal keeps failing', () {
    // 9 PM IST, in the test machine's own time zone.
    final nine = DateTime.utc(2026, 11, 28, 15, 30).toLocal();
    const quarter = Duration(minutes: 15);

    setUp(() {
      SharedPreferences.setMockInitialValues({
        'is_setup_complete': true,
        'nightly_fetch_enabled': true,
        'nightly_fetch_hour': nine.hour,
        'nightly_fetch_minute': nine.minute,
      });
      FlutterSecureStorage.setMockInitialValues({
        'svkm_portal_username': 'test1234',
        'svkm_portal_password': 'example',
      });
    });

    test('is tried three times, then left until tomorrow', () async {
      const channel = MethodChannel('com.parthm.attendease/nightly');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final scheduled = <DateTime>[];
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'schedule') {
          scheduled.add(DateTime.fromMillisecondsSinceEpoch(call.arguments['at'] as int));
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      var requests = 0;
      Future<void> run(DateTime at) => http.runWithClient(
            () => ScheduledFetchService.runScheduled(at: at),
            () => MockClient((_) async {
              requests++;
              throw http.ClientException('offline');
            }),
          );

      await run(nine);
      await run(nine.add(quarter));
      await run(nine.add(quarter * 2));
      final tomorrow = nine.add(const Duration(days: 1));
      expect(scheduled, [nine.add(quarter), nine.add(quarter * 2), tomorrow]);
      expect(requests, ScheduledFetchService.maxTries);

      // The next night starts over.
      await run(tomorrow);
      expect(scheduled.last, tomorrow.add(quarter));
    });

    test('does not carry its count into another night', () async {
      final prefs = await SharedPreferences.getInstance();
      expect(await ScheduledFetchService.countFailedTry(prefs, nine), 1);
      expect(await ScheduledFetchService.countFailedTry(prefs, nine.add(quarter)), 2);
      expect(
        await ScheduledFetchService.countFailedTry(prefs, nine.add(const Duration(days: 1))),
        1,
      );
    });
  });

  group('nightly fetch time', () {
    test('only 6:00 PM – 6:59 AM is allowed', () {
      bool ok(int h, int m) => ScheduledFetchService.isAllowedTime(TimeOfDay(hour: h, minute: m));
      expect(ok(18, 0), isTrue);
      expect(ok(21, 0), isTrue);
      expect(ok(23, 59), isTrue);
      expect(ok(0, 30), isTrue);
      expect(ok(6, 59), isTrue);
      expect(ok(7, 0), isFalse);
      expect(ok(12, 0), isFalse);
      expect(ok(17, 59), isFalse);
    });

    test('the next run is later today, or tomorrow once the time has passed', () {
      const nine = TimeOfDay(hour: 21, minute: 0);
      expect(
        ScheduledFetchService.nextRun(DateTime(2026, 11, 28, 15, 0), nine),
        DateTime(2026, 11, 28, 21, 0),
      );
      expect(
        ScheduledFetchService.nextRun(DateTime(2026, 11, 28, 21, 0), nine),
        DateTime(2026, 11, 29, 21, 0),
      );
      expect(
        ScheduledFetchService.nextRun(DateTime(2026, 11, 30, 22, 0), nine),
        DateTime(2026, 12, 1, 21, 0),
      );
    });

    test('an early-morning time runs the coming morning', () {
      const halfPastFive = TimeOfDay(hour: 5, minute: 30);
      expect(
        ScheduledFetchService.nextRun(DateTime(2026, 11, 28, 22, 0), halfPastFive),
        DateTime(2026, 11, 29, 5, 30),
      );
    });

    test('a retry only fits while the window is still open', () {
      // 9 PM IST (15:30 UTC) + 30 min: fine.
      expect(
        ScheduledFetchService.retryFitsWindow(DateTime.utc(2026, 11, 28, 15, 30), const Duration(minutes: 30)),
        isTrue,
      );
      // 6:15 AM IST (00:45 UTC) + 30 min = 6:45: too close to 7 AM.
      expect(
        ScheduledFetchService.retryFitsWindow(DateTime.utc(2026, 11, 29, 0, 45), const Duration(minutes: 30)),
        isFalse,
      );
    });
  });

  group('portal download window', () {
    test('starts at 6 PM IST today in the evening', () {
      // 9 PM IST on 28 Nov = 15:30 UTC; window opened 6 PM IST = 12:30 UTC.
      expect(
        AutoRefreshService.fetchWindowStart(DateTime.utc(2026, 11, 28, 15, 30)),
        DateTime.utc(2026, 11, 28, 12, 30),
      );
    });

    test('started at 6 PM IST yesterday in the early morning', () {
      // 2 AM IST on 29 Nov = 20:30 UTC on 28 Nov; window opened 6 PM IST on 28 Nov.
      expect(
        AutoRefreshService.fetchWindowStart(DateTime.utc(2026, 11, 28, 20, 30)),
        DateTime.utc(2026, 11, 28, 12, 30),
      );
    });
  });
}
