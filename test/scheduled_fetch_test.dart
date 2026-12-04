import 'dart:math' show Random;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attend_ease/screens/setup/fetch_sap_screen.dart';
import 'package:attend_ease/services/auto_refresh_service.dart';
import 'package:attend_ease/services/notification_service.dart';
import 'package:attend_ease/services/scheduled_fetch_service.dart';
import 'package:attend_ease/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('this phone\'s own fetch time', () {
    const ninePm = TimeOfDay(hour: 21, minute: 0);

    test('spreads a college over the night, mostly after midnight', () {
      final random = Random(1);
      const phones = 50000;
      final perMinute = <int, int>{};
      var afterMidnight = 0;
      for (var i = 0; i < phones; i++) {
        final time = ScheduledFetchService.randomTime(random);
        expect(time.hour >= 19 || time.hour < 6, isTrue, reason: '$time');
        if (time.hour < 6) afterMidnight++;
        perMinute.update(time.hour * 60 + time.minute, (n) => n + 1, ifAbsent: () => 1);
      }
      expect(afterMidnight / phones, closeTo(0.8, 0.02));
      // Every minute used, and none by more than half a percent of them.
      expect(perMinute, hasLength(11 * 60));
      expect(perMinute.values.reduce((a, b) => a > b ? a : b), lessThan(phones * 0.005));
    });

    test('leaves the latest of them room for both retries', () {
      // 5:59 AM IST, then 15 minutes after each try.
      final latest = DateTime.utc(2026, 12, 4, 0, 29);
      const quarter = Duration(minutes: 15);
      expect(ScheduledFetchService.retryFitsWindow(latest, quarter), isTrue);
      expect(ScheduledFetchService.retryFitsWindow(latest.add(quarter), quarter), isTrue);
    });

    test('is chosen once and kept', () async {
      SharedPreferences.setMockInitialValues({});
      final first = (await ScheduledFetchService.load()).time;
      for (var i = 0; i < 20; i++) {
        expect((await ScheduledFetchService.load()).time, first);
      }
      expect(await ScheduledFetchService.takeMovedTime(), isNull);
    });

    test('replaces the old shared 9:00 PM, and says so once', () async {
      SharedPreferences.setMockInitialValues({
        'nightly_fetch_enabled': true,
        'nightly_fetch_hour': 21,
        'nightly_fetch_minute': 0,
        'nightly_fetch_next_at': DateTime(2099).millisecondsSinceEpoch,
      });
      final time = (await ScheduledFetchService.load()).time;
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('nightly_fetch_next_at'), isNull);
      expect(await ScheduledFetchService.takeMovedTime(), time);
      expect(await ScheduledFetchService.takeMovedTime(), isNull);
    });

    test('says nothing to a student who has the nightly fetch off', () async {
      SharedPreferences.setMockInitialValues({
        'nightly_fetch_enabled': false,
        'nightly_fetch_hour': 21,
        'nightly_fetch_minute': 0,
      });
      expect(await ScheduledFetchService.takeMovedTime(), isNull);
    });

    test('never replaces a time the student picked', () async {
      SharedPreferences.setMockInitialValues({
        'nightly_fetch_enabled': true,
        'nightly_fetch_hour': 22,
        'nightly_fetch_minute': 15,
      });
      expect((await ScheduledFetchService.load()).time, const TimeOfDay(hour: 22, minute: 15));

      // 9:00 PM included, now that it is a choice rather than the default.
      await ScheduledFetchService.enable(ninePm);
      expect((await ScheduledFetchService.load()).time, ninePm);
      expect(await ScheduledFetchService.takeMovedTime(), isNull);

      SharedPreferences.setMockInitialValues({});
      await ScheduledFetchService.enable(ninePm);
      expect((await ScheduledFetchService.load()).time, ninePm);
    });

    testWidgets('is the one the SAP sign-in screen offers', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final time = (await ScheduledFetchService.load()).time;
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.lightTheme, home: const FetchSapScreen()),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(FetchSapScreen));
      expect(find.text(time.format(context)), findsOneWidget);
      expect(find.textContaining('Random for each student'), findsOneWidget);
    });
  });

  test('notifications are silent from 10 PM to 7 AM', () {
    bool quiet(int h, [int m = 0]) =>
        NotificationService.isQuietHour(DateTime(2026, 12, 4, h, m));
    expect([quiet(21, 59), quiet(22), quiet(0), quiet(3), quiet(6, 59), quiet(7)],
        [false, true, true, true, true, false]);
  });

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
        'nightly_fetch_time_settled': true,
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
      expect(scheduled.take(2), [nine.add(quarter), nine.add(quarter * 2)]);
      // The next night's run starts at a random second of the chosen minute.
      expect(scheduled, hasLength(3));
      expect(scheduled.last.difference(tomorrow).inSeconds, inInclusiveRange(0, 59));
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
