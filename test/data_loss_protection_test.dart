import 'package:attend_ease/database/attendance_dao.dart';
import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/router/app_router.dart';
import 'package:attend_ease/screens/setup/add_subjects_screen.dart';
import 'package:attend_ease/screens/setup/basic_info_screen.dart';
import 'package:attend_ease/screens/setup/restore_failed_screen.dart';
import 'package:attend_ease/services/cloud_sync_service.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/sync_conflict_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;

  late Database db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'full_name': 'Test Student',
      'course': 'BSc IT',
      'year': '2026-2027',
      'college_type': 'degree',
      'semester': 3,
      'semester_start_3': '2026-07-01',
      'semester_end_3': '2026-11-30',
    });
    DBHelper.databaseFileName = 'data_loss_protection_test.db';
    await DBHelper.resetForTest();
    await deleteDatabase(
      path.join(await getDatabasesPath(), DBHelper.databaseFileName),
    );
    db = await DBHelper.instance.database;
  });

  tearDown(DBHelper.resetForTest);

  /// One subject with a normal day, a repeat lecture, and a totals row.
  Future<void> seed() async {
    await db.insert('subjects', {
      'id': 1, 'name': 'Maths', 'required_percent': 70.0, 'semester': 3,
    });
    await db.insert('timetable', {
      'id': 1, 'day_of_week': 0, 'subject_id': 1, 'lecture_order': 0,
    });
    for (final date in ['2026-07-10', '2026-09-10', '2026-09-10_2', 'pad_1_1']) {
      await db.insert('attendance_records', {
        'timetable_entry_id': 1, 'date': date, 'status': 'P',
      });
    }
  }

  Future<int> recordCount() async =>
      (await db.query('attendance_records')).length;

  group('choosing a sync direction', () {
    final synced = DateTime.utc(2026, 12, 1, 10);
    final newer = DateTime.utc(2026, 12, 2, 10);
    final older = DateTime.utc(2026, 11, 1, 10);

    SyncAction decide(DateTime? cloud, List<DateTime> known, bool dirty) =>
        CloudSyncService.decide(
          cloudHasData: true, cloudTime: cloud, known: known, dirty: dirty,
        );

    test('uploads only over the copy it last matched', () {
      expect(decide(synced, [synced], true), SyncAction.backUp);
      expect(decide(synced.toLocal(), [synced], true), SyncAction.backUp);
    });

    test('a stale device with nothing new loads the cloud copy', () {
      expect(decide(newer, [synced], false), SyncAction.restore);
    });

    test('changes on both sides are a conflict, whatever the clocks say', () {
      expect(decide(newer, [synced], true), SyncAction.conflict);
      expect(decide(older, [synced], true), SyncAction.conflict);
    });

    test('a device that never synced cannot replace a backup', () {
      expect(decide(newer, [], true), SyncAction.conflict);
      expect(decide(null, [], true), SyncAction.conflict);
    });

    test('recognises its own upload when the result never came back', () {
      expect(decide(newer, [synced, newer], true), SyncAction.backUp);
    });

    test('an account without a backup gets one', () {
      expect(
        CloudSyncService.decide(
          cloudHasData: false, cloudTime: newer, known: [], dirty: true,
        ),
        SyncAction.backUp,
      );
    });
  });

  group('unsynced changes', () {
    test('an empty device has none; unrecorded data counts', () async {
      expect(await CloudSyncService.hasUnsyncedChanges(), isFalse);
      await seed();
      expect(await CloudSyncService.hasUnsyncedChanges(), isTrue);
    });

    test('only the student\'s data counts after a sync', () async {
      await seed();
      await CloudSyncService.markSynced(DateTime.utc(2026, 12));
      expect(await CloudSyncService.hasUnsyncedChanges(), isFalse);

      // What screens write on their own.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('semester', 2);
      await db.insert('timetable', {
        'day_of_week': 0, 'subject_id': 1, 'lecture_order': 1,
      });
      expect(await CloudSyncService.hasUnsyncedChanges(), isFalse);

      await db.update('attendance_records', {'status': 'A'},
          where: 'date = ?', whereArgs: ['2026-07-10']);
      expect(await CloudSyncService.hasUnsyncedChanges(), isTrue);
    });
  });

  group('looking for setup data', () {
    Future<bool?> lookUp(RestoreOutcome outcome) =>
        AppRouter.lookUpSetupData(() async => outcome);

    test('an unreachable backup is not a new student', () async {
      expect(await lookUp(RestoreOutcome.failed), isNull);
      expect(
        await AppRouter.lookUpSetupData(() async => throw StateError('x')),
        isNull,
      );
      expect(await lookUp(RestoreOutcome.noData), isFalse);
      expect(await lookUp(RestoreOutcome.restored), isTrue);
    });

    test('data on the device needs no cloud check', () async {
      await seed();
      expect(
        await AppRouter.lookUpSetupData(() async => throw StateError('x')),
        isTrue,
      );
    });
  });

  test('date bounds cover repeat lectures and spare totals rows', () async {
    await seed();
    final dao = AttendanceDao();
    expect(await dao.countOutsideDates(3, '2026-07-01', '2026-11-30'), 0);
    // The last day's repeat lecture is inside the range.
    expect(await dao.countOutsideDates(3, '2026-07-01', '2026-09-10'), 0);
    expect(await dao.countOutsideDates(3, '2026-07-01', '2026-08-01'), 2);
    expect(await dao.countOutsideDates(4, '2026-07-01', '2026-08-01'), 0);
    await dao.deleteOutsideDates(3, '2026-07-01', '2026-08-01');
    final left = await db.query('attendance_records', orderBy: 'id');
    expect(left.map((r) => r['date']), ['2026-07-10', 'pad_1_1']);
  });

  testWidgets('cancelling a date change saves and deletes nothing',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(seed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('semester_end_3', '2026-08-01');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const BasicInfoScreen(isEditMode: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Changed Name');
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('2 attendance records fall'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    // The answer resumes a save that began in runAsync, behind a spinner.
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(prefs.getString('full_name'), 'Test Student');
    expect(await tester.runAsync(recordCount), 4);
  });

  testWidgets('another semester does not inherit these dates', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const BasicInfoScreen(isEditMode: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('01 Jul 2026'), findsOneWidget);
    await tester.tap(find.text('Semester 3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Semester 4').last);
    await tester.pumpAndSettle();
    expect(find.text('01 Jul 2026'), findsNothing);
    expect(find.text('Semester Start Date *'), findsOneWidget);
  });

  testWidgets('deleting a subject with attendance asks first', (tester) async {
    await tester.runAsync(seed);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        const MaterialApp(home: AddSubjectsScreen(isEditMode: true)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    // Renaming keeps the subject and its place in the list.
    await tester.tap(find.text('Maths'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Maths II');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(find.text('Maths II'), findsOneWidget);
    await tester.tap(find.text('Maths II'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Maths');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    Future<void> tapDelete() async {
      await tester.runAsync(() async {
        await tester.tap(find.byIcon(Icons.delete_outline_rounded));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(find.text('Delete Maths?'), findsOneWidget);
    }

    await tapDelete();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Maths'), findsOneWidget);

    await tapDelete();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    // The answer resumes a call that began in runAsync.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('Maths'), findsNothing);
    // Nothing is deleted until the screen is saved.
    expect(await tester.runAsync(recordCount), 4);
  });

  testWidgets('the restore screen stays put until the backup is reachable',
      (tester) async {
    var retries = 0;
    await tester.pumpWidget(MaterialApp(
      home: RestoreFailedScreen(
        onRetry: () async {
          retries++;
          return false;
        },
        onSetUp: () {},
      ),
    ));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(retries, 1);
    expect(find.textContaining('Still can\'t reach'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a sync conflict can be put off or settled either way',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        context = c;
        return const Scaffold();
      }),
    ));
    for (final (label, choice) in [
      ('Decide later', null),
      ('Use cloud backup', SyncConflictChoice.useCloud),
      ('Keep this device', SyncConflictChoice.keepDevice),
    ]) {
      final answer = askSyncConflict(context);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(await answer, choice);
    }
    expect(tester.takeException(), isNull);
  });
}
