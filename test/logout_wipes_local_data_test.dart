import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/database/subject_dao.dart';
import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/services/auth_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  Future<void> openLocalStorage(String filename) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async => call.method == 'initialize' ? true : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.parthm.attendease/nightly'),
      (_) async => null,
    );
    DBHelper.databaseFileName = filename;
    final dbPath = path.join(await getDatabasesPath(), filename);
    await deleteDatabase(dbPath);
    addTearDown(() async {
      await DBHelper.resetForTest();
      await deleteDatabase(dbPath);
    });
  }

  test(
    'an account switch waits for local cleanup and can retry after a failure',
    () async {
      SharedPreferences.setMockInitialValues({'full_name': 'First student'});
      FlutterSecureStorage.setMockInitialValues({
        'svkm_portal_username': 'first',
      });
      await openLocalStorage('account_storage_switch_test.db');

      await SubjectDao().insertSubject(
        Subject(name: 'Original subject', requiredPercent: 75, semester: 1),
      );
      await AuthService.prepareLocalAccount('first');
      expect(await SubjectDao().getAllSubjects(), hasLength(1));
      final db = await DBHelper.instance.database;
      await db.execute('''
      CREATE TRIGGER reject_account_cleanup BEFORE DELETE ON subjects
      BEGIN SELECT RAISE(ABORT, 'simulated cleanup failure'); END
    ''');

      await expectLater(
        AuthService.prepareLocalAccount('second'),
        throwsA(isA<DatabaseException>()),
      );
      expect(await AuthService.matchesLocalAccount('second'), isFalse);
      expect(await SubjectDao().getAllSubjects(), hasLength(1));
      await db.execute('DROP TRIGGER reject_account_cleanup');
      await AuthService.prepareLocalAccount('second');

      final prefs = await SharedPreferences.getInstance();
      expect(await SubjectDao().getAllSubjects(), isEmpty);
      expect(prefs.getString('full_name'), isNull);
      expect(
        await const FlutterSecureStorage().read(key: 'svkm_portal_username'),
        isNull,
      );
    },
  );

  test(
    'a guest login interrupted by restart cannot adopt old records',
    () async {
      SharedPreferences.setMockInitialValues({'full_name': 'Previous guest'});
      FlutterSecureStorage.setMockInitialValues({});
      await openLocalStorage('guest_login_restart_test.db');
      final subjects = SubjectDao();
      await subjects.insertSubject(
        Subject(name: 'Previous subject', requiredPercent: 75, semester: 1),
      );

      // signInGuest stages this before Firebase can persist a new guest UID.
      await AuthService.markSignedOutStorage();
      // A cold launch can reach the router before the login screen finishes.
      await AuthService.prepareLocalAccount('new-guest');
      expect(await subjects.getAllSubjects(), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('full_name'), isNull);

      await subjects.insertSubject(
        Subject(name: 'New subject', requiredPercent: 75, semester: 1),
      );
      await AuthService.prepareLocalAccount('new-guest');
      expect((await subjects.getAllSubjects()).single.name, 'New subject');
    },
  );

  test(
    'web sign-out clears account preferences and keeps browser settings',
    () async {
      SharedPreferences.setMockInitialValues({
        'web_report_v1': 'uploaded report',
        'themeMode': 'dark',
        'web_android_prompt_dismissed_at': 1,
        'full_name': 'Account name',
        'is_setup_complete': true,
      });
      final prefs = await SharedPreferences.getInstance();
      await AuthService.clearAccountPreferences(
        prefs,
        preserveBrowserPreferences: true,
      );
      await prefs.reload();

      expect(prefs.getString('web_report_v1'), 'uploaded report');
      expect(prefs.getString('themeMode'), 'dark');
      expect(prefs.getInt('web_android_prompt_dismissed_at'), 1);
      expect(prefs.containsKey('full_name'), isFalse);
      expect(prefs.containsKey('is_setup_complete'), isFalse);
    },
  );
}
