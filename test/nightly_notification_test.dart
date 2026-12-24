import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/services/auto_refresh_service.dart';
import 'package:attend_ease/services/fetch_change.dart';
import 'package:attend_ease/services/pdf_attendance_import_service.dart';
import 'package:attend_ease/services/scheduled_fetch_service.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    DBHelper.databaseFileName = 'nightly_notification_test.db';
    await DBHelper.resetForTest();
    await deleteDatabase(
      p.join(await getDatabasesPath(), DBHelper.databaseFileName),
    );
  });

  group('what a notification says', () {
    final next = DateTime(2026, 12, 25, 1, 12);
    ({String title, String body})? say(
      NightlyOutcome outcome, {
      String? message,
      DateTime? since,
    }) => ScheduledFetchService.notificationFor(
      NightlyFetchResult(outcome, message),
      next: next,
      since: since,
      summary: 'Sem 6 · 82.4% overall (311/377 lectures).',
    );

    test('names what is new, and where that leaves the student', () {
      final n = say(NightlyOutcome.updated, message: '3 new lectures.')!;
      expect(n.title, 'Attendance updated');
      expect(n.body, '3 new lectures.\nSem 6 · 82.4% overall (311/377 lectures).');
    });

    test('says since when there has been nothing new', () {
      expect(
        say(NightlyOutcome.upToDate, since: DateTime(2026, 12, 24, 20, 4))!.body,
        startsWith('Nothing new on SAP since Thu, 8:04 PM.'),
      );
    });

    test('gives the real time of the next try, not "tomorrow night"', () {
      for (final outcome in [NightlyOutcome.failed, NightlyOutcome.offline]) {
        final body = say(outcome)!.body;
        expect(body, contains('Next try: Fri, 1:12 AM.'));
        expect(body, isNot(contains('82.4%')), reason: 'it was not refreshed');
      }
    });

    test('says nothing about a run that was skipped', () {
      expect(say(NightlyOutcome.skipped), isNull);
    });
  });

  group('what counts as news from SAP', () {
    Future<void> import(List<(String, String, String)> rows) =>
        PdfAttendanceImportService().replaceSemesterFromParsedPdf(
          semester: 6,
          data: {
            'startDate': '2026-11-15',
            'endDate': '2026-12-23',
            'subjects': {for (final r in rows) r.$2}.toList(),
            'attendanceRecords': [
              for (final (date, subject, status) in rows)
                {
                  'date': date,
                  'subject': subject,
                  'status': status,
                  'time': '9:00:01 AM',
                },
            ],
          },
        );
    Future<SapRecords> read() async =>
        SapRecords.read(await DBHelper.instance.database);

    const first = [
      ('2026-12-21', 'Maths', 'P'),
      ('2026-12-22', 'Physics', 'NU'),
    ];

    test('the same report again is nothing', () async {
      await import(first);
      final before = await read();
      await import(first);
      expect(before.changeTo(await read()).isNothing, isTrue);
    });

    test('new lectures and changed marks are counted apart', () async {
      await import(first);
      final before = await read();
      await import([
        first[0],
        ('2026-12-22', 'Physics', 'A'),
        ('2026-12-23', 'Maths', 'P'),
        ('2026-12-23', 'Physics', 'P'),
      ]);
      final change = before.changeTo(await read());
      expect(change.summary, '2 new lectures, 1 mark updated.');
    });

    test('records from before times were kept are not new', () async {
      await import(first);
      final db = await DBHelper.instance.database;
      await db.rawUpdate('UPDATE attendance_records SET lecture_time = NULL');
      final before = await read();
      await import(first);
      expect(before.changeTo(await read()).isNothing, isTrue);
    });

    test('the student\'s own correction is not', () async {
      await import(first);
      final before = await read();
      final db = await DBHelper.instance.database;
      await db.rawUpdate(
        "UPDATE attendance_records SET status = 'P', source = 'manual' "
        "WHERE original_status = 'NU'",
      );
      expect(before.changeTo(await read()).isNothing, isTrue);
    });
  });

  group('a run that fails', () {
    final nine = DateTime.utc(2026, 11, 28, 15, 30).toLocal(); // 9 PM IST
    const nightly = MethodChannel('com.parthm.attendease/nightly');
    const notifications = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<SharedPreferences> start(Map<String, Object> extra) async {
      SharedPreferences.setMockInitialValues({
        'is_setup_complete': true,
        'nightly_fetch_enabled': true,
        'nightly_fetch_hour': nine.hour,
        'nightly_fetch_minute': nine.minute,
        'nightly_fetch_time_settled': true,
        ...extra,
      });
      FlutterSecureStorage.setMockInitialValues({
        'svkm_portal_username': 'test1234',
        'svkm_portal_password': 'example',
      });
      messenger.setMockMethodCallHandler(nightly, (_) async => true);
      messenger.setMockMethodCallHandler(notifications, (_) async => null);
      addTearDown(() {
        messenger.setMockMethodCallHandler(nightly, null);
        messenger.setMockMethodCallHandler(notifications, null);
      });
      return SharedPreferences.getInstance();
    }

    /// The portal shows its login form again, whatever is sent.
    Future<void> runAgainstLoginForm(DateTime at) => http.runWithClient(
      () => ScheduledFetchService.runScheduled(at: at),
      () => MockClient(
        (_) async => http.Response('<input name="j_salt" value="x">', 200),
      ),
    );

    test('a login that has worked is doubted once before it is rejected', () async {
      final prefs = await start({
        'auto_refresh_last_fetched_at':
            nine.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      });
      await runAgainstLoginForm(nine);
      expect(AutoRefreshService.credentialsRejected(prefs), isFalse);
      final retry = ScheduledFetchService.nextAttempt(prefs)!;
      expect(retry, nine.add(const Duration(minutes: 15)));

      await runAgainstLoginForm(retry);
      expect(AutoRefreshService.credentialsRejected(prefs), isTrue);
    });

    test('a login that never worked is rejected straight away', () async {
      final prefs = await start({});
      await runAgainstLoginForm(nine);
      expect(AutoRefreshService.credentialsRejected(prefs), isTrue);
    });

    test('the missed-night pop-up stays away if the app fetched since', () async {
      final now = DateTime.now();
      await start({
        'nightly_fetch_missed': 'offline',
        'auto_refresh_last_fetched_at': now.millisecondsSinceEpoch,
      });
      expect(await ScheduledFetchService.takeMissedFetch(), isNull);
    });

    test('a run in progress is not called missed, one that vanished is', () async {
      Future<MissedFetch?> openApp(Duration ago) async {
        final now = DateTime.now();
        await start({
          'nightly_fetch_started_at': now.subtract(ago).millisecondsSinceEpoch,
          'nightly_fetch_next_at': now.add(const Duration(hours: 20)).millisecondsSinceEpoch,
        });
        await ScheduledFetchService.ensureScheduled();
        return ScheduledFetchService.takeMissedFetch();
      }

      expect(await openApp(const Duration(minutes: 1)), isNull);
      expect((await openApp(const Duration(hours: 2)))?.reason, MissedFetchReason.notRun);
    });

    test('is followed by the next night even if Android cuts it short', () async {
      final prefs = await start({});
      late DateTime? armed;
      await http.runWithClient(
        () => ScheduledFetchService.runScheduled(at: nine),
        () => MockClient((_) async {
          armed = ScheduledFetchService.nextAttempt(prefs);
          throw http.ClientException('cut short');
        }),
      );
      expect(armed!.difference(nine).inHours, inInclusiveRange(23, 24));
      expect(TimeOfDay.fromDateTime(armed!), TimeOfDay.fromDateTime(nine));
    });
  });
}
