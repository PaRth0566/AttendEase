import 'package:flutter/foundation.dart' show listEquals;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../database/attendance_dao.dart';
import '../database/db_helper.dart';
import '../database/subject_dao.dart';
import '../database/timetable_dao.dart';
import '../models/subject.dart';
import 'app_refresh_bus.dart';
import 'timetable_learner.dart';
import 'timetable_matcher.dart';
import 'timetable_memory.dart';

/// Keeps the stored timetable in step with what [TimetableLearner] makes of
/// the attendance on record, and takes in what the student says about it.
class TimetableService {
  const TimetableService();

  /// SharedPreferences key prefix, one entry per semester. Backed up with the
  /// account, so another phone doesn't ask the same questions again.
  static const memoryKeyPrefix = 'timetable_memory_';

  static String _key(int semester) => '$memoryKeyPrefix$semester';

  static TimetableMemory memoryOf(SharedPreferences prefs, int semester) =>
      TimetableMemory.decode(prefs.getString(_key(semester)));

  static Future<void> saveMemory(
    SharedPreferences prefs,
    int semester,
    TimetableMemory memory,
  ) => prefs.setString(_key(semester), memory.encode());

  /// Every lecture SAP has recorded for [semester], in the learner's shape.
  ///
  /// Only SAP's rows carry a start time, so lectures added by hand stay out.
  /// The status is the one SAP gave, not the student's correction of it: the
  /// lecture took place either way.
  static Future<List<Map<String, String>>> recordedLectures(
    DatabaseExecutor db,
    int semester,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT s.name AS subject, a.date, a.lecture_time,
             COALESCE(a.original_status, a.status) AS status
      FROM attendance_records a
      INNER JOIN timetable t ON a.timetable_entry_id = t.id
      INNER JOIN subjects s ON t.subject_id = s.id
      WHERE s.semester = ? AND a.date NOT LIKE 'pad_%'
        AND COALESCE(a.lecture_time, '') != ''
      ORDER BY a.date
      ''',
      [semester],
    );
    return [
      for (final r in rows)
        {
          'subject': r['subject'] as String,
          'date': r['date'] as String,
          'time': r['lecture_time'] as String,
          'status': r['status'] as String,
        },
    ];
  }

  /// Works the timetable out afresh and stores it. Runs inside the import's
  /// transaction; the caller saves the returned memory once that commits.
  ///
  /// A weekday nothing is known about yet is left as it is.
  static Future<LearnedTimetable> relearn(
    DatabaseExecutor db,
    int semester,
    SharedPreferences prefs, {
    TimetableMemory? memory,
  }) async {
    final dao = TimetableDao();
    final records = await recordedLectures(db, semester);
    final stored = await dao.getWeeklyTimetable(semester, executor: db);
    final subjects = await SubjectDao().getSubjectsBySemester(
      semester,
      executor: db,
    );
    var known =
        memory ??
        (prefs.containsKey(_key(semester))
            ? memoryOf(prefs, semester)
            : _fromBeforeLearning(records, stored, subjects));
    // An uploaded lecture SAP hadn't recorded at the time may have turned up.
    known = known.named(
      matchSubjects(
        known.plans,
        subjects: [for (final s in subjects) s.name],
        records: records,
      ),
    );
    final learned = TimetableLearner.learn(records, memory: known);

    final ids = {for (final s in subjects) subjectKey(s.name): s.id!};
    for (final MapEntry(key: day, value: slots) in learned.days.entries) {
      final want = [for (final slot in slots) ?ids[subjectKey(slot.subject)]];
      final have = stored[day] ?? const <int>[];
      if (listEquals(want, have)) continue;
      // The student chose the order of a day they edited themselves.
      final plan = learned.memory.plans[day];
      if (plan != null &&
          !plan.uploaded &&
          listEquals([...want]..sort(), [...have]..sort())) {
        continue;
      }
      await dao.replaceLearnedDay(db, semester, day, want);
    }
    return learned;
  }

  /// A timetable from before the app kept notes. Where SAP has said too little
  /// about a weekday to argue with it, the student's copy stands until later
  /// weeks disagree.
  static TimetableMemory _fromBeforeLearning(
    List<Map<String, String>> records,
    Map<int, List<int>> stored,
    List<Subject> subjects,
  ) {
    if (stored.isEmpty) return const TimetableMemory();
    final dates = {for (final r in records) r['date']!.split('_').first};
    final taught = <int, int>{};
    var last = '';
    for (final date in dates) {
      final day = DateTime.parse(date).weekday;
      taught[day] = (taught[day] ?? 0) + 1;
      if (date.compareTo(last) > 0) last = date;
    }
    final names = {for (final s in subjects) s.id!: s.name};
    return TimetableMemory(
      plans: {
        for (final MapEntry(key: day, value: lectures) in stored.entries)
          if ((taught[day] ?? 0) < 3)
            day: DayPlan(
              since: last,
              slots: [
                for (final id in lectures)
                  if (names[id] case final name?)
                    PlannedLecture(name, name, null),
              ],
            ),
      },
    );
  }

  /// The open semester's timetable, with whatever needs asking about it.
  Future<LearnedTimetable> load(int semester) async {
    final db = await DBHelper.instance.database;
    final prefs = await SharedPreferences.getInstance();
    return TimetableLearner.learn(
      await recordedLectures(db, semester),
      memory: memoryOf(prefs, semester),
    );
  }

  /// What to ask the student about the semester they have open. Empty once it
  /// is over: a finished timetable is nothing to bother them with.
  Future<List<TimetableQuestion>> openQuestions({DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    final semester = prefs.getInt('semester') ?? 1;
    final learned = await load(semester);
    final today = now ?? DateTime.now();
    final bounds = await AttendanceDao().getAttendanceDateBoundsForSemester(
      semester,
    );
    final last = bounds.lastDate;
    if (last == null || today.difference(last).inDays > 21) return const [];
    return learned.questions;
  }

  /// Records [answers] and brings the timetable in line with them.
  Future<void> answer(int semester, List<SlotAnswer> answers) => _change(
    semester,
    (memory, _) => answers.fold(memory, (m, answer) => m.withAnswer(answer)),
  );

  /// Takes [days] (weekday → subject names in order) as the student edited
  /// them. From here on only later lectures can disagree.
  Future<void> saveEditedDays(int semester, Map<int, List<String>> days) =>
      _change(semester, order: days, (memory, records) {
        final learned = TimetableLearner.learn(records, memory: memory);
        final last = records.fold('', (last, r) {
          final date = r['date']!.split('_').first;
          return date.compareTo(last) > 0 ? date : last;
        });
        return memory.withPlans({
          for (final MapEntry(key: day, value: names) in days.entries)
            day: DayPlan(since: last, slots: _timed(names, learned.days[day])),
        });
      });

  /// Each lecture with the start time SAP has for it that day, if any.
  static List<PlannedLecture> _timed(
    List<String> names,
    List<InferredSlot>? slots,
  ) {
    final open = [
      for (final s in slots ?? const <InferredSlot>[])
        if (s.time.isNotEmpty) s,
    ];
    return [
      for (final name in names)
        () {
          final i = open.indexWhere(
            (s) => subjectKey(s.subject) == subjectKey(name),
          );
          return PlannedLecture(
            name,
            name,
            i < 0 ? null : open.removeAt(i).minute,
          );
        }(),
    ];
  }

  /// Keeps the student's days and answers pointing at subjects they renamed,
  /// old name → new. The stored timetable goes by id and needs nothing.
  Future<void> renameSubjects(int semester, Map<String, String> names) async {
    if (names.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_key(semester))) return;
    await saveMemory(prefs, semester, memoryOf(prefs, semester).renamed(names));
  }

  /// Takes an uploaded timetable for the days it covers.
  Future<void> saveUpload(int semester, Map<int, DayPlan> plans) =>
      _change(semester, (memory, _) => memory.withPlans(plans));

  /// [order] days are stored as listed first, so that relearning, which leaves
  /// a day with the right lectures alone, keeps the student's order.
  Future<void> _change(
    int semester,
    TimetableMemory Function(
      TimetableMemory memory,
      List<Map<String, String>> records,
    )
    change, {
    Map<int, List<String>> order = const {},
  }) async {
    final db = await DBHelper.instance.database;
    final prefs = await SharedPreferences.getInstance();
    final learned = await db.transaction((txn) async {
      final records = await recordedLectures(txn, semester);
      if (order.isNotEmpty) {
        final ids = {
          for (final s in await SubjectDao().getSubjectsBySemester(
            semester,
            executor: txn,
          ))
            subjectKey(s.name): s.id!,
        };
        for (final MapEntry(key: day, value: names) in order.entries) {
          await TimetableDao().replaceLearnedDay(txn, semester, day, [
            for (final name in names) ?ids[subjectKey(name)],
          ]);
        }
      }
      final result = await relearn(
        txn,
        semester,
        prefs,
        memory: change(memoryOf(prefs, semester), records),
      );
      await AttendanceDao().refreshNotConductedWith(txn, semester);
      return result;
    });
    await saveMemory(prefs, semester, learned.memory);
    AppRefreshBus.instance.refreshAll();
  }
}
