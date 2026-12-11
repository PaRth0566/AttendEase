import 'package:sqflite/sqflite.dart';

import '../models/timetable_entry.dart';
import 'db_helper.dart';

class TimetableDao {
  /// Keep IDs for matching subject occurrences. Retired slots with marks
  /// remain as historical parents outside the active weekday range.
  Future<void> replaceLearnedDay(
    DatabaseExecutor db,
    int semester,
    int day,
    List<int> subjects,
  ) async {
    final old = (await db.rawQuery(
      '''
      SELECT t.id, t.subject_id FROM timetable t JOIN subjects s ON s.id = t.subject_id
      WHERE s.semester = ? AND t.day_of_week = ? ORDER BY t.lecture_order
    ''',
      [semester, day],
    )).toList();
    for (final (index, subject) in subjects.indexed) {
      final match = old.indexWhere((row) => row['subject_id'] == subject);
      if (match < 0) {
        await db.insert('timetable', {
          'subject_id': subject,
          'day_of_week': day,
          'lecture_order': index + 1,
        });
      } else {
        await db.update(
          'timetable',
          {'lecture_order': index + 1},
          where: 'id = ?',
          whereArgs: [old.removeAt(match)['id']],
        );
      }
    }
    for (final row in old) {
      final id = row['id'];
      final deleted = await db.rawDelete(
        'DELETE FROM timetable WHERE id = ? AND NOT EXISTS (SELECT 1 FROM attendance_records WHERE timetable_entry_id = ?)',
        [id, id],
      );
      if (deleted == 0) {
        await db.update(
          'timetable',
          {'day_of_week': -1},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    }
  }

  // INSERT TIMETABLE ENTRY
  Future<void> insertEntry(TimetableEntry entry) async {
    final Database db = await DBHelper.instance.database;
    await db.insert('timetable', entry.toMap());
  }

  // ✅ GET ENTRIES ONLY FOR THE ACTIVE SEMESTER
  Future<List<TimetableEntry>> getEntriesForDay(
    int dayOfWeek,
    int semester,
  ) async {
    final Database db = await DBHelper.instance.database;

    final List<Map<String, dynamic>> result = await db.rawQuery(
      '''
      SELECT timetable.* FROM timetable
      INNER JOIN subjects ON timetable.subject_id = subjects.id
      WHERE timetable.day_of_week = ? AND subjects.semester = ?
      ORDER BY timetable.lecture_order ASC
    ''',
      [dayOfWeek, semester],
    );

    return result.map((e) => TimetableEntry.fromMap(e)).toList();
  }

  // ✅ DELETE ENTRIES ONLY FOR THE ACTIVE SEMESTER
  Future<void> deleteEntriesForDay(int dayOfWeek, int semester) async {
    final Database db = await DBHelper.instance.database;

    await db.rawDelete(
      '''
      DELETE FROM timetable 
      WHERE day_of_week = ? AND subject_id IN (
        SELECT id FROM subjects WHERE semester = ?
      )
    ''',
      [dayOfWeek, semester],
    );
  }

  // Returns the recurring weekly timetable for a semester as
  // weekday (1=Mon … 7=Sun) -> list of subjectIds (one entry per lecture, so a
  // subject taught twice on a day appears twice). Excludes the day=0 seed slots.
  Future<Map<int, List<int>>> getWeeklyTimetable(
    int semester, {
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await DBHelper.instance.database;
    final rows = await db.rawQuery(
      '''
      SELECT t.day_of_week AS day, t.subject_id AS subject_id
      FROM timetable t
      INNER JOIN subjects s ON t.subject_id = s.id
      WHERE t.day_of_week BETWEEN 1 AND 7 AND s.semester = ?
      ORDER BY t.day_of_week ASC, t.lecture_order ASC
    ''',
      [semester],
    );

    final map = <int, List<int>>{};
    for (final r in rows) {
      final day = (r['day'] as num).toInt();
      final sid = (r['subject_id'] as num).toInt();
      (map[day] ??= <int>[]).add(sid);
    }
    return map;
  }

  // Ensures each subject has a seed timetable slot (day=0) used for storing
  // attendance records when no real timetable is configured.
  // Creates one if it doesn't exist, then returns the entry id.
  Future<int> ensureSeedEntry(
    int subjectId, {
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await DBHelper.instance.database;
    final existing = await db.rawQuery(
      'SELECT id FROM timetable WHERE day_of_week = 0 AND subject_id = ?',
      [subjectId],
    );
    if (existing.isNotEmpty) return existing.first['id'] as int;
    return await db.insert('timetable', {
      'day_of_week': 0,
      'subject_id': subjectId,
      'lecture_order': 0,
    });
  }
}
