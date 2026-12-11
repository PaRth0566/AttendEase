import 'dart:collection';

import 'package:firebase_core/firebase_core.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/attendance_dao.dart';
import '../database/db_helper.dart';
import '../database/subject_dao.dart';
import '../database/timetable_dao.dart';
import '../models/attendance_schedule.dart';
import '../models/subject.dart';
import 'attendance_preferences_service.dart';
import 'cloud_sync_service.dart';
import 'local_pdf_parser.dart';

class AttendanceForecast implements ProjectionSchedule {
  AttendanceForecast({
    required this.semester,
    required this.isJunior,
    required this.overallTarget,
    required this.subjects,
    required this.lectures,
    required this.weeklySlots,
    required this.termEndDay,
  });

  final int semester;
  final bool isJunior;
  final double overallTarget;
  final List<Subject> subjects;
  final Map<int, List<TimetableSlot>> weeklySlots;
  final DateTime? termEndDay;

  @override
  final List<ProjectionLecture> lectures;

  @override
  late final DateTime? lastRecordedDay = lectures
      .map((lecture) => lecture.day)
      .whereType<DateTime>()
      .fold<DateTime?>(null, (last, day) {
        return last == null || day.isAfter(last) ? day : last;
      });

  @override
  Iterable<ProjectionLecture> expectedBetween(
    DateTime from,
    DateTime end,
  ) sync* {
    final format = DateFormat('yyyy-MM-dd');
    for (
      var day = DateTime(from.year, from.month, from.day + 1);
      !day.isAfter(end);
      day = DateTime(day.year, day.month, day.day + 1)
    ) {
      final slots = weeklySlots[day.weekday];
      if (slots == null || slots.isEmpty) continue;
      final date = format.format(day);
      for (final slot in slots) {
        yield ProjectionLecture(
          date: date,
          subjectId: slot.subjectId,
          time: slot.time,
          status: 'NU',
        );
      }
    }
  }
}

/// Loads forecast inputs and settings from the app's local storage.
class AttendanceForecastService {
  const AttendanceForecastService();

  Future<AttendanceForecast> load() async {
    final prefs = await SharedPreferences.getInstance();
    final semester = prefs.getInt('semester') ?? 1;
    final isJunior = prefs.getString('college_type') == 'junior';
    final target =
        prefs.getDouble(AttendancePreferencesService.overallKey) ??
        AttendancePreferencesService.defaultOverall;
    final termEnd = prefs.getString(_termEndKey(semester)) ?? '';
    final db = await DBHelper.instance.database;
    final (subjects, history, weekly) = await db.transaction((txn) async {
      return (
        await SubjectDao().getSubjectsBySemester(semester, executor: txn),
        await AttendanceDao().getAttendanceHistoryForSemester(
          semester,
          executor: txn,
        ),
        await TimetableDao().getWeeklyTimetable(semester, executor: txn),
      );
    });

    final lectures = [
      for (final entry in history.entries)
        for (final row in entry.value)
          if (row['source'] != 'schedule')
            ProjectionLecture(
              date: row['date'] as String,
              subjectId: entry.key,
              time: row['lecture_time'] as String? ?? '',
              status: row['status'] as String,
            ),
    ];
    return AttendanceForecast(
      semester: semester,
      isJunior: isJunior,
      overallTarget: isJunior ? 75 : target,
      subjects: subjects,
      lectures: lectures,
      weeklySlots: _timedAppTimetable(subjects, lectures, weekly),
      termEndDay: DateTime.tryParse(termEnd),
    );
  }

  /// The app timetable fixes the days and lectures. Report rows supply
  /// start times for matching slots, which the app timetable does not store.
  Map<int, List<TimetableSlot>> _timedAppTimetable(
    List<Subject> subjects,
    List<ProjectionLecture> lectures,
    Map<int, List<int>> weekly,
  ) {
    if (weekly.isEmpty) return const {};
    final names = {for (final subject in subjects) subject.id: subject.name};
    final ids = {for (final subject in subjects) subject.name: subject.id!};
    final records = <Map<String, String>>[
      for (final lecture in lectures)
        if (names[lecture.subjectId] case final name?)
          {
            'subject': name,
            'date': lecture.date,
            'time': lecture.time,
            'status': lecture.status,
          },
    ];
    final inferred = {
      ...LocalPdfParser.inferWeeklySlots(records),
      ...LocalPdfParser.confirmedWeeklySlots(records),
    };
    final detected = {
      for (final entry in inferred.entries)
        entry.key: [
          for (final slot in entry.value)
            if (ids[slot.subject] case final id?) TimetableSlot(id, slot.time),
        ],
    };
    return {
      for (final day in weekly.entries)
        day.key: _withLectureTimes(day.value, detected[day.key] ?? const []),
    };
  }

  List<TimetableSlot> _withLectureTimes(
    List<int> subjects,
    List<TimetableSlot> detected,
  ) {
    final times = <int, Queue<String>>{};
    for (final slot in detected) {
      if (slot.time.isNotEmpty) {
        (times[slot.subjectId] ??= Queue()).add(slot.time);
      }
    }
    return subjects.map((id) {
      final matches = times[id];
      final time = matches != null && matches.isNotEmpty
          ? matches.removeFirst()
          : '';
      return TimetableSlot(id, time);
    }).toList();
  }

  static String _termEndKey(int semester) =>
      '${CloudSyncService.forecastTermEndPrefix}$semester';

  Future<bool> setTermEnd(int semester, DateTime? date) async {
    final key = _termEndKey(semester);
    final value = date == null ? null : DateFormat('yyyy-MM-dd').format(date);
    if (Firebase.apps.isNotEmpty) {
      return CloudSyncService().saveForecastPreference(key, value);
    }
    final prefs = await SharedPreferences.getInstance();
    return CloudSyncService.storeForecastDate(prefs, key, value);
  }
}
