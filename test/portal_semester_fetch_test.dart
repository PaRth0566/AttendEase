import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/database/subject_dao.dart';
import 'package:attend_ease/services/attendance_report_sync_service.dart';
import 'package:attend_ease/services/portal/portal_scraper.dart';

/// One listbox item the way the portal's Web Dynpro renders it.
String _item(String id, String key, String label) =>
    '<div id="$id" class="lsListbox__value" data-itemid="$id" ct="LIB_I" '
    "lsdata='{}' data-itemindex=\"0\" data-itemkey=\"$key\" data-itemdisabled=\"\" "
    'data-itemvalue1="${label.replaceAll(' ', '&#x20;')}" role="option">';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SVKM semester calendar', () {
    test('the academic year starts in June', () {
      expect(academicYearStartFor(DateTime(2026, 5, 31)), 2025);
      expect(academicYearStartFor(DateTime(2026, 6, 1)), 2026);
      expect(academicYearStartFor(DateTime(2026, 11, 27)), 2026);
      expect(academicYearStartFor(DateTime(2027, 3, 15)), 2026);
    });

    test('June–October is the odd-semester season', () {
      expect(isOddSemesterSeason(DateTime(2026, 6, 1)), isTrue);
      expect(isOddSemesterSeason(DateTime(2026, 10, 31)), isTrue);
      expect(isOddSemesterSeason(DateTime(2026, 11, 1)), isFalse);
      expect(isOddSemesterSeason(DateTime(2027, 4, 20)), isFalse);
    });

    final today = DateTime(2026, 11, 27);

    test('odd semesters run 1 Jun – 31 Oct of the start year', () {
      final w = semesterWindow(semester: 1, academicYearStart: 2024, today: today)!;
      expect(formatPortalDate(w.from), '01.06.2024');
      expect(formatPortalDate(w.to), '31.10.2024');
    });

    test('even semesters run 1 Nov – 31 Mar of the next year', () {
      final w = semesterWindow(semester: 4, academicYearStart: 2025, today: today)!;
      expect(formatPortalDate(w.from), '01.11.2025');
      expect(formatPortalDate(w.to), '31.03.2026');
    });

    test('the current semester ends today', () {
      final w = semesterWindow(semester: 6, academicYearStart: 2026, today: today)!;
      expect(formatPortalDate(w.from), '01.11.2026');
      expect(formatPortalDate(w.to), '27.11.2026');
    });

    test('a semester that has not started has no window', () {
      expect(semesterWindow(semester: 7, academicYearStart: 2027, today: today), isNull);
    });
  });

  group('portal dropdown options', () {
    test('reads academic years by their start year, oldest first', () {
      final html = [
        _item('WD53', '2026', 'Acad .Year 2026-2027'),
        _item('WD51', '2024', 'Acad .Year 2024-2025'),
        _item('WD52', '2025', 'Acad .Year 2025-2026'),
        _item('WD55', '01', 'Monthly Report'),
      ].join();
      expect(parseYearOptions(html).map((y) => (y.key, y.startYear)).toList(), [
        ('2024', 2024),
        ('2025', 2025),
        ('2026', 2026),
      ]);
    });

    test('reads semesters from their Roman-numeral labels', () {
      final html = [
        _item('WD51', '2026', 'Acad .Year 2026-2027'),
        _item('WD58', '020', 'Semester V'),
        _item('WD59', '021', 'Semester VI'),
        _item('WD5A', '02', 'Detail Report'),
      ].join();
      expect(parseSemesterOptions(html).map((o) => (o.key, o.semester)).toList(), [
        ('020', 5),
        ('021', 6),
      ]);
    });

    test('finds the Detail Report key', () {
      final html = _item('WD5A', '01', 'Monthly Report') + _item('WD5B', '02', 'Detail Report');
      final detail = parsePortalOptions(html).where((o) => o.label.contains('Detail'));
      expect(detail.single.key, '02');
    });
  });

  group('importing a past semester fetched from the portal', () {
    const syncService = AttendanceReportSyncService();

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      DBHelper.databaseFileName = 'portal_semester_fetch_test.db';
      await DBHelper.resetForTest();
      await databaseFactory.deleteDatabase(
        '${await getDatabasesPath()}/${DBHelper.databaseFileName}',
      );
      SharedPreferences.setMockInitialValues({
        'college_type': 'degree',
        'semester': 1,
        'full_name': 'TEST STUDENT',
        'course': 'Bachelor of Science (Computer Science)',
        'year': '2026-2027',
      });
    });

    Map<String, dynamic> report({int? semesterNumber}) => {
          'name': 'TEST STUDENT',
          'year': '2024-2025',
          'course': 'Bachelor of Science (Computer Science)',
          'semester': semesterNumber == null ? '' : 'Semester $semesterNumber',
          'semesterNumber': semesterNumber,
          'collegeType': 'degree',
          'term': null,
          'startDate': '2024-06-01',
          'endDate': '2024-10-31',
          'subjects': ['Web Development', 'Python Programming'],
          'attendanceRecords': [
            {'date': '2024-07-01', 'subject': 'Web Development', 'status': 'P'},
            {'date': '2024-07-02', 'subject': 'Python Programming', 'status': 'A'},
          ],
          'inferredTimetable': <String, dynamic>{},
        };

    test('lands in the requested semester and keeps the profile header', () async {
      final result =
          await syncService.applyDataForTesting(report(semesterNumber: 1), null, 1, false);

      expect(result!.semester, 1);
      expect((await SubjectDao().getSubjectsBySemester(1)).length, 2);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('year'), '2026-2027');
    });

    test('a header without a semester falls back to the requested one', () async {
      SharedPreferences.setMockInitialValues({'college_type': 'degree', 'semester': 6});
      final result = await syncService.applyDataForTesting(report(), null, 1, false);
      expect(result!.semester, 1);
    });

    test('an unchanged report is skipped; a changed one imports', () async {
      final first = report(semesterNumber: 1);
      final r1 = await syncService.applyDataForTesting(first, null, 1, false, true);
      expect(r1!.unchanged, isFalse);

      // Same lectures, later "up to" date: nothing new, so nothing written.
      final same = report(semesterNumber: 1)..['endDate'] = '2024-11-15';
      final r2 = await syncService.applyDataForTesting(same, null, 1, false, true);
      expect(r2!.unchanged, isTrue);

      // One more lecture: imported.
      final more = report(semesterNumber: 1);
      (more['attendanceRecords'] as List).add(
        {'date': '2024-07-03', 'subject': 'Web Development', 'status': 'P'},
      );
      final r3 = await syncService.applyDataForTesting(more, null, 1, false, true);
      expect(r3!.unchanged, isFalse);
    });

    test('a semester emptied since the last import is imported again', () async {
      await syncService.applyDataForTesting(report(semesterNumber: 1), null, 1, false, true);
      final db = await DBHelper.instance.database;
      await db.delete('subjects');
      final again =
          await syncService.applyDataForTesting(report(semesterNumber: 1), null, 1, false, true);
      expect(again!.unchanged, isFalse);
      expect((await SubjectDao().getSubjectsBySemester(1)).length, 2);
    });

    test('a report for a different semester is refused before anything is written', () async {
      await expectLater(
        syncService.applyDataForTesting(report(semesterNumber: 2), null, 1, false),
        throwsA(isA<FormatException>()),
      );
      expect(await SubjectDao().getAllSubjects(), isEmpty);
    });
  });
}
