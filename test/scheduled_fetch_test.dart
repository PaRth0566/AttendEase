import 'dart:math' show Random;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attend_ease/screens/profile/auto_refresh_settings_screen.dart';
import 'package:attend_ease/screens/setup/fetch_sap_screen.dart';
import 'package:attend_ease/screens/setup/setup_choice_screen.dart';
import 'package:attend_ease/services/auto_refresh_service.dart';
import 'package:attend_ease/services/notification_service.dart';
import 'package:attend_ease/services/scheduled_fetch_service.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/missed_fetch_prompt.dart';
import 'package:attend_ease/theme/container_transform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('this phone\'s own fetch time', () {
    const ninePm = TimeOfDay(hour: 21, minute: 0);

    test('spreads a college over the evening, 6 PM to 10 PM', () {
      final random = Random(1);
      const phones = 50000;
      final perMinute = <int, int>{};
      for (var i = 0; i < phones; i++) {
        final time = ScheduledFetchService.randomTime(random);
        expect(time.hour, inInclusiveRange(18, 21), reason: '$time');
        perMinute.update(time.hour * 60 + time.minute, (n) => n + 1, ifAbsent: () => 1);
      }
      // Every minute used, and none by more than one percent of them.
      expect(perMinute, hasLength(4 * 60));
      expect(perMinute.values.reduce((a, b) => a > b ? a : b), lessThan(phones * 0.01));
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
        'nightly_fetch_hour': 20,
        'nightly_fetch_minute': 15,
      });
      expect((await ScheduledFetchService.load()).time, const TimeOfDay(hour: 20, minute: 15));

      // 9:00 PM included, now that it is a choice rather than the default.
      await ScheduledFetchService.enable(ninePm);
      expect((await ScheduledFetchService.load()).time, ninePm);
      expect(await ScheduledFetchService.takeMovedTime(), isNull);

      SharedPreferences.setMockInitialValues({});
      await ScheduledFetchService.enable(ninePm);
      expect((await ScheduledFetchService.load()).time, ninePm);
    });

    for (final (hour, minute) in [(22, 1), (23, 30), (0, 0), (2, 15), (6, 59)]) {
      test('moves $hour:$minute from an earlier version to 6-10 PM, once', () async {
        SharedPreferences.setMockInitialValues({
          'nightly_fetch_enabled': true,
          'nightly_fetch_time_settled': true,
          'nightly_fetch_hour': hour,
          'nightly_fetch_minute': minute,
          'nightly_fetch_next_at': DateTime(2099).millisecondsSinceEpoch,
        });
        final time = (await ScheduledFetchService.load()).time;
        expect(time.hour, inInclusiveRange(18, 21));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt('nightly_fetch_hour'), time.hour);
        expect(prefs.getInt('nightly_fetch_minute'), time.minute);
        expect(prefs.getInt('nightly_fetch_next_at'), isNull);
        expect(await ScheduledFetchService.takeMovedTime(), time);
        expect((await ScheduledFetchService.load()).time, time);
        expect(await ScheduledFetchService.takeMovedTime(), isNull);
      });
    }

    test('keeps a later time the student picks, before or after the move', () async {
      const saved = {
        'nightly_fetch_enabled': true,
        'nightly_fetch_time_settled': true,
        'nightly_fetch_hour': 23,
        'nightly_fetch_minute': 30,
      };
      for (final start in [<String, Object>{}, saved]) {
        for (final openedFirst in [true, false]) {
          for (final picked in const [
            TimeOfDay(hour: 22, minute: 15),
            TimeOfDay(hour: 0, minute: 0),
            TimeOfDay(hour: 6, minute: 59),
          ]) {
            SharedPreferences.setMockInitialValues(start);
            if (openedFirst) await ScheduledFetchService.load();
            await ScheduledFetchService.enable(picked);
            for (var i = 0; i < 3; i++) {
              expect((await ScheduledFetchService.load()).time, picked);
            }
            expect(await ScheduledFetchService.takeMovedTime(), isNull);
          }
        }
      }
    });

    test('leaves a settled time between 6 and 10 PM alone', () async {
      for (final time in const [
        TimeOfDay(hour: 18, minute: 0),
        ninePm,
        TimeOfDay(hour: 22, minute: 0),
      ]) {
        final nextAt = DateTime(2099).millisecondsSinceEpoch;
        SharedPreferences.setMockInitialValues({
          'nightly_fetch_enabled': true,
          'nightly_fetch_time_settled': true,
          'nightly_fetch_hour': time.hour,
          'nightly_fetch_minute': time.minute,
          'nightly_fetch_next_at': nextAt,
        });
        expect((await ScheduledFetchService.load()).time, time);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt('nightly_fetch_next_at'), nextAt);
        expect(await ScheduledFetchService.takeMovedTime(), isNull);
      }
    });

    test('moving the time keeps a first fetch that is still to come', () async {
      final first = DateTime(2099).millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        'nightly_fetch_enabled': true,
        'nightly_fetch_time_settled': true,
        'nightly_fetch_hour': 23,
        'nightly_fetch_minute': 0,
        'nightly_fetch_next_at': first,
        ScheduledFetchService.firstFetchKey: first,
      });
      expect((await ScheduledFetchService.load()).time.hour, inInclusiveRange(18, 21));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('nightly_fetch_next_at'), first);
    });

    testWidgets('appears in a compact, editable box on SAP sign-in', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final time = (await ScheduledFetchService.load()).time;
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: FetchSapScreen(now: () => DateTime.utc(2026, 12, 4, 14)),
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(FetchSapScreen));
      expect(find.text(time.format(context)), findsOneWidget);
      expect(find.text('Auto-assigned'), findsOneWidget);
      expect(find.byTooltip('Change nightly fetch time'), findsOneWidget);

      final label = find.text('Nightly time');
      final card = find.ancestor(of: label, matching: find.byType(InkWell));
      final field = tester.getRect(find.byType(TextFormField).first);
      final box = tester.getRect(card);
      expect(box.left, field.left);
      expect(box.width, field.width);
      expect(box.height, inInclusiveRange(48, 80));

      await tester.ensureVisible(label);
      await tester.tap(label);
      await tester.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsOneWidget);
    });
  });

  test('first fetch spreads phones across 6:00 through 6:09 IST', () {
    final random = Random(1);
    final minutes = <int>{};
    for (var i = 0; i < 500; i++) {
      final time = ScheduledFetchService.randomFirstTime(random);
      expect(time.hour, 18);
      minutes.add(time.minute);
    }
    expect(minutes, Set.of(List.generate(10, (i) => i)));
    expect(ScheduledFetchService.firstAttempt(DateTime.utc(2026, 12, 31, 5),
        const TimeOfDay(hour: 6, minute: 59), 59), DateTime.utc(2027, 1, 1, 1, 29, 59));
  });

  testWidgets('daytime signup offers an editable first time and schedules the first fetch', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme,
        home: FetchSapScreen(now: () => DateTime.utc(2026, 12, 11, 4))));
    await tester.pumpAndSettle();
    expect(find.text('First fetch time (IST)'), findsOneWidget);
    expect(find.byTooltip('Change time'), findsOneWidget);
    expect(find.text('One-time'), findsOneWidget);
    expect(find.text('Schedule first fetch'), findsOneWidget);
    expect(find.text('Fetch & Continue'), findsNothing);
    expect(find.textContaining('SAP only releases'), findsOneWidget);

    final timeCard = find.text('First fetch time (IST)');
    await tester.ensureVisible(timeCard);
    await tester.tap(timeCard);
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
  });

  testWidgets('profile setup gives all options matching card sizes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [320.0, 400.0]) {
      tester.view.physicalSize = Size(width, 1200);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.darkTheme, home: const SetupChoiceScreen()),
      );
      await tester.pumpAndSettle();

      final titles = [
        find.textContaining('Auto-Fetch from SAP'),
        find.text('Smart PDF Extraction'),
        find.text('Manual Configuration'),
      ];
      expect(find.text('Preferred'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final cards = find.byType(ContainerTransformAnchor);
      expect(cards, findsNWidgets(3));
      final firstCard = tester.getRect(cards.first);
      final titleInset = tester.getTopLeft(titles.first) - firstCard.topLeft;
      for (var index = 0; index < titles.length; index++) {
        final card = cards.at(index);
        final box = tester.getRect(card);
        final ink = tester.widget<Ink>(
          find.descendant(of: card, matching: find.byType(Ink)),
        );
        expect(box.size, firstCard.size);
        expect(box.left, firstCard.left);
        expect(tester.getTopLeft(titles[index]) - box.topLeft, titleInset);
        expect(
          (ink.decoration! as ShapeDecoration).color,
          index == 0
              ? AppTheme.darkTheme.colorScheme.primary.withValues(alpha: 0.1)
              : AppTheme.darkTheme.cardColor,
        );
      }
    }
  });

  test('a failed first import stays pending, retries, and respects cancellation', () async {
    const channel = MethodChannel('com.parthm.attendease/nightly');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    FlutterSecureStorage.setMockInitialValues({
      'svkm_portal_username': 'student',
      'svkm_portal_password': 'test',
    });
    SharedPreferences.setMockInitialValues({});
    final signup = DateTime.utc(2099, 12, 11, 8);
    await ScheduledFetchService.queueFirstFetch(signup, const TimeOfDay(hour: 18, minute: 2));
    final prefs = await SharedPreferences.getInstance();
    final due = ScheduledFetchService.nextAttempt(prefs)!;
    var attempts = 0;
    Future<void> run(DateTime now) => http.runWithClient(
      () => ScheduledFetchService.runScheduled(at: now),
      () => MockClient((_) async {
        attempts++;
        throw http.ClientException('offline');
      }),
    );
    await run(signup);
    expect(attempts, 0);
    expect(ScheduledFetchService.nextAttempt(prefs), due);
    await run(due);
    expect(attempts, 1);
    expect(ScheduledFetchService.firstPending(prefs), isTrue);
    expect(prefs.getBool('is_setup_complete'), isNot(true));
    expect(ScheduledFetchService.nextAttempt(prefs), due.add(const Duration(minutes: 15)));
    await const AutoRefreshService().disenroll();
    await ScheduledFetchService.disable();
    await run(due.add(const Duration(minutes: 15)));
    expect(attempts, 1);
    expect(ScheduledFetchService.firstPending(prefs), isFalse);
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

      final tomorrow = nine.add(const Duration(days: 1));
      // The next night's run starts at a random second of the chosen minute.
      final isTomorrow = predicate<DateTime>(
        (at) => at.difference(tomorrow).inSeconds >= 0 && at.difference(tomorrow).inSeconds < 60,
        'the next night',
      );
      await run(nine);
      await run(nine.add(quarter));
      await run(nine.add(quarter * 2));
      // Every run first makes sure of the next night, in case it is cut short.
      expect(scheduled, [
        isTomorrow, nine.add(quarter), //
        isTomorrow, nine.add(quarter * 2),
        isTomorrow, isTomorrow,
      ]);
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

  group('a night without internet', () {
    final nine = DateTime.utc(2026, 11, 28, 15, 30).toLocal(); // 9 PM IST
    const channel = MethodChannel('com.parthm.attendease/nightly');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final scheduled = <DateTime>[];

    Map<String, Object> settings() => {
          'is_setup_complete': true,
          'nightly_fetch_enabled': true,
          'nightly_fetch_hour': nine.hour,
          'nightly_fetch_minute': nine.minute,
          'nightly_fetch_time_settled': true,
        };

    setUp(() {
      scheduled.clear();
      SharedPreferences.setMockInitialValues(settings());
      FlutterSecureStorage.setMockInitialValues({
        'svkm_portal_username': 'test1234',
        'svkm_portal_password': 'example',
      });
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'schedule') {
          scheduled.add(DateTime.fromMillisecondsSinceEpoch(call.arguments['at'] as int));
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    Future<void> run(DateTime at) => http.runWithClient(
          () => ScheduledFetchService.runScheduled(at: at),
          () => MockClient((_) async => throw http.ClientException(
              "SocketException: Failed host lookup: 'portal' (OS Error: No address)")),
        );

    test('is tried every half hour until the portal closes, then remembered', () async {
      var at = nine;
      await run(at);
      while (scheduled.last.isBefore(nine.add(const Duration(hours: 12)))) {
        expect(scheduled.last, at.add(const Duration(minutes: 30)));
        expect(await ScheduledFetchService.takeMissedFetch(), isNull);
        at = scheduled.last;
        await run(at);
      }
      // The last try is at 6:30 AM; the next one is that night's.
      expect(at, nine.add(const Duration(hours: 9, minutes: 30)));
      expect(
        scheduled.last.difference(nine.add(const Duration(days: 1))).inSeconds,
        inInclusiveRange(0, 59),
      );

      final missed = await ScheduledFetchService.takeMissedFetch();
      expect(missed?.reason, MissedFetchReason.offline);
      expect(missed?.time, TimeOfDay.fromDateTime(nine));
      // Told once.
      expect(await ScheduledFetchService.takeMissedFetch(), isNull);
    });

    test('keeps a daytime signup\'s first fetch trying, without the missed-night pop-up', () async {
      await ScheduledFetchService.queueFirstFetch(
        DateTime.utc(2099, 12, 11, 8),
        const TimeOfDay(hour: 18, minute: 2),
      );
      final prefs = await SharedPreferences.getInstance();
      // More often than a portal that is down would be tried.
      for (var i = 0; i < ScheduledFetchService.maxTries + 2; i++) {
        final at = ScheduledFetchService.nextAttempt(prefs)!;
        await run(at);
        expect(ScheduledFetchService.nextAttempt(prefs), at.add(const Duration(minutes: 30)));
      }
      expect(ScheduledFetchService.firstPending(prefs), isTrue);
      expect(prefs.getInt('nightly_fetch_failed_tries'), 0);
      expect(await ScheduledFetchService.takeMissedFetch(), isNull);
    });

    test('is forgotten once the student changes the time or turns it off', () async {
      Future<void> miss() => run(nine.add(const Duration(hours: 9, minutes: 30)));
      await miss();
      await ScheduledFetchService.enable(const TimeOfDay(hour: 19, minute: 0));
      expect(await ScheduledFetchService.takeMissedFetch(), isNull);
      await miss();
      await ScheduledFetchService.disable();
      expect(await ScheduledFetchService.takeMissedFetch(), isNull);
    });

    test('is also noticed when the phone was off and nothing ran', () async {
      Future<MissedFetch?> openAppWithRunDue(Duration ago) async {
        SharedPreferences.setMockInitialValues({
          ...settings(),
          'nightly_fetch_next_at': DateTime.now().subtract(ago).millisecondsSinceEpoch,
        });
        await ScheduledFetchService.ensureScheduled();
        return ScheduledFetchService.takeMissedFetch();
      }

      expect((await openAppWithRunDue(const Duration(hours: 9)))?.reason, MissedFetchReason.notRun);
      // Android may be up to 10 minutes late, and a run takes a few.
      expect(await openAppWithRunDue(const Duration(minutes: 12)), isNull);
      // Still to come tonight.
      expect(await openAppWithRunDue(const Duration(hours: -2)), isNull);
    });

    for (final (button, opensSettings) in [('Change time', true), ('Keep', false)]) {
      testWidgets('asks on the next open whether to change the time: $button', (tester) async {
        SharedPreferences.setMockInitialValues({...settings(), 'nightly_fetch_missed': 'offline'});
        tester.view.physicalSize = const Size(800, 500);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        late BuildContext home;
        final router = GoRouter(routes: [
          GoRoute(
            path: '/',
            builder: (context, _) {
              home = context;
              return const Scaffold();
            },
          ),
          GoRoute(
            path: '/app/profile/auto-refresh',
            builder: (_, state) => AutoRefreshSettingsScreen(
              suggestNewTime: state.uri.queryParameters.containsKey('new-time'),
            ),
          ),
        ]);
        await tester.pumpWidget(
          MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
        );
        MissedFetchPrompt.maybeShow(home);
        await tester.pumpAndSettle();
        expect(find.textContaining('no internet'), findsOneWidget);

        await tester.tap(find.textContaining(button).last);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(AutoRefreshSettingsScreen), opensSettings ? findsOneWidget : findsNothing);
        if (opensSettings) {
          // Scrolled to, not left below the fold of a short window.
          expect(find.textContaining('Tap Time below').hitTestable(), findsOneWidget);
          expect(find.text('Time').hitTestable(), findsOneWidget);
        }
      });
    }
  });

  group('nightly fetch time', () {
    test('the evening is 6:00 PM – 10:00 PM', () {
      bool ok(int h, int m) => ScheduledFetchService.isEveningTime(TimeOfDay(hour: h, minute: m));
      expect(ok(17, 59), isFalse);
      expect(ok(18, 0), isTrue);
      expect(ok(21, 59), isTrue);
      expect(ok(22, 0), isTrue);
      expect(ok(22, 1), isFalse);
      expect(ok(0, 0), isFalse);
      expect(ok(6, 59), isFalse);
    });

    test('cannot be set for when the portal is closed', () async {
      SharedPreferences.setMockInitialValues({});
      await expectLater(
        ScheduledFetchService.enable(const TimeOfDay(hour: 7, minute: 0)),
        throwsArgumentError,
      );
    });

    test('the portal allows downloads from 6:00 PM to 6:59 AM', () {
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
