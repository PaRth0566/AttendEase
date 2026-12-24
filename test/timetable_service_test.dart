import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/database/subject_dao.dart';
import 'package:attend_ease/database/timetable_dao.dart';
import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/models/timetable_entry.dart';
import 'package:attend_ease/services/attendance_forecast_service.dart';
import 'package:attend_ease/services/cloud_sync_service.dart';
import 'package:attend_ease/services/local_data_reset_service.dart';
import 'package:attend_ease/services/pdf_attendance_import_service.dart';
import 'package:attend_ease/services/timetable_learner.dart';
import 'package:attend_ease/services/timetable_memory.dart';
import 'package:attend_ease/services/timetable_photo_reader.dart';
import 'package:attend_ease/services/timetable_service.dart';
import 'package:attend_ease/services/timetable_upload.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures/printed_timetable.dart';
import 'fixtures/semester_start_report.dart';

/// The timetable as the app stores it, through real imports: what the forecast
/// and the calendar will read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const semester = 6;
  const service = TimetableService();

  setUp(() async {
    SharedPreferences.setMockInitialValues({'semester': semester});
    DBHelper.databaseFileName = 'timetable_service_test.db';
    await DBHelper.resetForTest();
    await deleteDatabase(
      p.join(await getDatabasesPath(), DBHelper.databaseFileName),
    );
  });

  Future<void> sync(List<Map<String, String>> rows, {bool newCourse = false}) =>
      PdfAttendanceImportService().replaceSemesterFromParsedPdf(
        semester: semester,
        replaceAllAcademicData: newCourse,
        data: {
          'startDate': '2026-11-15',
          'endDate': '2026-12-31',
          'subjects': {for (final r in rows) r['subject']!}.toList(),
          'attendanceRecords': rows,
        },
      );
  List<Map<String, String>> upTo(String date) => [
    for (final r in semesterStartReport)
      if (r['date']!.split('_').first.compareTo(date) <= 0) r,
  ];
  Future<Map<int, List<String>>> stored() async {
    final names = {
      for (final s in await SubjectDao().getSubjectsBySemester(semester))
        s.id!: s.name,
    };
    return {
      for (final e in (await TimetableDao().getWeeklyTimetable(semester)).entries)
        e.key: [for (final id in e.value) names[id]!],
    };
  }

  test('a sync a day from the first one ends at the college\'s timetable', () async {
    final errors = <String, int>{};
    for (final date in {
      for (final r in semesterStartReport) r['date']!.split('_').first,
    }) {
      await sync(upTo(date));
      errors[date] = timetableErrors(await stored());
    }
    expect(errors['2026-11-21'], lessThan(16));
    expect(errors['2026-12-05'], 2);
    expect({
      for (final e in errors.entries)
        if (e.key.compareTo('2026-12-08') >= 0) e.value,
    }, {0});
    expect(await stored(), collegeTimetable, reason: 'in order, too');

    final forecast = await const AttendanceForecastService().load();
    expect(forecast.stillLearning, isFalse);
    expect(
      forecast.weeklySlots[DateTime.tuesday]!.map((s) => s.time),
      ['7:00:01 AM', '8:00:01 AM', '9:20:01 AM', '11:00:01 AM', '12:00:01 PM'],
    );
  });

  test('a day edited by hand is not undone by the next syncs', () async {
    await sync(upTo('2026-12-05'));
    await service.saveEditedDays(semester, {
      DateTime.tuesday: [iot, cis, cis],
      DateTime.saturday: [],
    });
    expect((await stored())[DateTime.tuesday], [iot, cis, cis]);
    expect((await stored())[DateTime.saturday], isNull);
    await sync(upTo('2026-12-10'));
    expect((await stored())[DateTime.tuesday], [iot, cis, cis]);
    expect((await stored())[DateTime.monday], collegeTimetable[DateTime.monday]);

    // Two more Tuesdays with the practical: it goes on, and is asked about.
    await sync(upTo('2026-12-23'));
    final questions = await service.openQuestions(now: DateTime(2026, 12, 24));
    expect(
      [for (final q in questions) if (q.day == DateTime.tuesday) (q.kind, q.options.first.subject)],
      [(TimetableQuestionKind.extra, prac11)],
    );
    await service.answer(semester, [questions.first.answer(prac11)]);
    expect((await stored())[DateTime.tuesday]!.where((s) => s == prac11), hasLength(2));
    expect(
      (await service.openQuestions(now: DateTime(2026, 12, 24)))
          .where((q) => q.day == DateTime.tuesday),
      isEmpty,
    );
  });

  test('a renamed subject stays on the days it was put on', () async {
    await sync(upTo('2026-12-05'));
    await service.saveEditedDays(semester, {DateTime.sunday: [or]});
    final dao = SubjectDao();
    final subject = (await dao.getSubjectsBySemester(semester)).singleWhere((s) => s.name == or);
    await service.renameSubjects(semester, {or: 'OR'});
    await dao.updateSubject(
      Subject(id: subject.id, name: 'OR', requiredPercent: 75, semester: semester),
    );
    await service.answer(semester, const []);
    expect((await stored())[DateTime.sunday], ['OR']);
  });

  test('a timetable from before the app took notes is kept until SAP knows better', () async {
    final dao = SubjectDao();
    final maths = await dao.insertSubject(
      Subject(name: 'Maths', requiredPercent: 75, semester: semester),
    );
    for (final day in [DateTime.monday, DateTime.friday]) {
      await TimetableDao().insertEntry(
        TimetableEntry(dayOfWeek: day, subjectId: maths, lectureOrder: 1),
      );
    }
    // SAP has six Mondays to go by, and no Friday at all.
    await sync([
      for (final r in semesterStartReport)
        if (DateTime.parse(r['date']!.split('_').first).weekday != DateTime.friday) r,
    ]);
    final week = await stored();
    expect(week[DateTime.monday], collegeTimetable[DateTime.monday]);
    expect(week[DateTime.friday], ['Maths']);
  });

  group('an uploaded timetable', () {
    Future<void> upload(String date) async {
      await sync(upTo(date));
      final db = await DBHelper.instance.database;
      await const TimetableUpload().save(
        TimetableDraft.from(
          readTimetable(printedTimetable)!,
          semester: semester,
          subjects: [
            for (final s in await SubjectDao().getSubjectsBySemester(semester)) s.name,
          ],
          records: await TimetableService.recordedLectures(db, semester),
        ),
      );
    }

    test('fixes the first week at once, and practicals join by themselves', () async {
      await upload('2026-11-21');
      final week = await stored();
      // All the theory lectures, bar the misprint SAP hasn't contradicted yet.
      expect(timetableErrors(week), 8 + 2);
      expect((await const AttendanceForecastService().load()).stillLearning, isFalse);

      await sync(upTo('2026-11-25'));
      expect((await stored())[DateTime.monday], collegeTimetable[DateTime.monday]);
      expect((await stored())[DateTime.wednesday], collegeTimetable[DateTime.wednesday]);
      await sync(upTo('2026-12-08'));
      expect(await stored(), collegeTimetable);
    });

    test('late in the semester gives exactly the real week, with nothing to ask', () async {
      await upload('2026-12-23');
      expect(await stored(), collegeTimetable);
      expect(await service.openQuestions(now: DateTime(2026, 12, 24)), isEmpty);
    });
  });

  test('a semester that is over is not asked about', () async {
    await sync([
      for (var week = 0; week < 6; week++)
        {
          'date': DateTime.utc(2026, 11, 16 + week * 7).toIso8601String().substring(0, 10),
          'subject': week.isEven ? 'Maths' : 'Physics',
          'time': '9:00:00 AM',
          'status': 'P',
        },
    ]);
    expect(await service.openQuestions(now: DateTime(2026, 12, 23)), hasLength(1));
    expect(await service.openQuestions(now: DateTime(2027, 2, 1)), isEmpty);
  });

  test('notes follow the account, and go with the old course', () async {
    const key = '${TimetableService.memoryKeyPrefix}$semester';
    expect(CloudSyncService.isPrefKeyAllowed(key), isTrue);
    await sync(upTo('2026-12-23'));
    await service.saveEditedDays(semester, {DateTime.monday: [ai]});
    final prefs = await SharedPreferences.getInstance();
    expect(TimetableMemory.decode(prefs.getString(key)).plans, isNotEmpty);

    await sync([
      {'date': '2026-12-21', 'subject': 'Law', 'time': '9:00:00 AM', 'status': 'P'},
    ], newCourse: true);
    expect(TimetableMemory.decode(prefs.getString(key)).isEmpty, isTrue);
    await const LocalDataResetService().clearAllAcademicData();
    expect(prefs.containsKey(key), isFalse);
  });
}
