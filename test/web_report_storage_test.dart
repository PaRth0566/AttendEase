import 'package:attend_ease/services/web_report_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _FailingPreferences extends InMemorySharedPreferencesStore {
  _FailingPreferences() : super.empty();

  bool failWrites = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      failWrites ? false : super.setValue(valueType, key, value);

  @override
  Future<bool> remove(String key) async =>
      failWrites ? false : super.remove(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = WebReportStore.instance;
  final original = WebReport.fromJson({'studentName': 'Student', 'v': 1});

  test('a failed write or delete preserves the last saved report', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = _FailingPreferences();
    SharedPreferencesStorePlatform.instance = preferences;
    await store.load();
    expect(await store.save(original), isTrue);
    preferences.failWrites = true;

    expect(await store.setOverallTarget(80), isFalse);
    expect(await store.clear(), isFalse);
    expect(store.report, same(original));
    await store.load();
    expect(store.report!.overallTarget, original.overallTarget);

    preferences.failWrites = false;
    expect(await store.clear(), isTrue);
    await store.load();
    expect(store.hasReport, isFalse);
  });

  test(
    'an empty custom week persists alongside a concurrent target edit',
    () async {
      SharedPreferences.setMockInitialValues({});
      await store.load();
      expect(await store.save(original), isTrue);
      expect(
        await Future.wait([store.setTimetable({}), store.setOverallTarget(80)]),
        [true, true],
      );

      await store.load();
      expect(store.report!.hasCustomTimetable, isTrue);
      expect(store.report!.weeklySlots, isEmpty);
      expect(store.report!.overallTarget, 80);
      expect(await store.setTimetable(null), isTrue);
      expect(store.report!.hasCustomTimetable, isFalse);
    },
  );
}
