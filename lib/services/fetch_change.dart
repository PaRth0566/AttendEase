import 'package:sqflite/sqflite.dart';

/// What SAP had on record at one moment: every lecture and the mark SAP gave
/// it. Two of these say what a fetch really changed.
///
/// Whether a report was imported doesn't: the same lectures are imported again
/// after a restore, a manual upload or an app update, and telling the student
/// "attendance updated" then is simply wrong.
class SapRecords {
  const SapRecords._(this._marks, this._sap);

  /// "semester|subject|date" → `P`, `A` or `NU`, lectures the student added
  /// included, so that SAP catching up with one of those isn't news either.
  final Map<String, String> _marks;

  /// The ones that came from SAP.
  final Set<String> _sap;

  static Future<SapRecords> read(DatabaseExecutor db) async {
    // The status SAP gave, not the student's correction of it. A row the
    // student has corrected is still SAP's: only those have a lecture time.
    final rows = await db.rawQuery('''
      SELECT s.semester, s.name, a.date,
             COALESCE(a.original_status, a.status) AS status,
             a.source = 'pdf' OR COALESCE(a.lecture_time, '') != '' AS sap
      FROM attendance_records a
      INNER JOIN timetable t ON a.timetable_entry_id = t.id
      INNER JOIN subjects s ON t.subject_id = s.id
      WHERE a.source != 'schedule' AND a.date NOT LIKE 'pad_%'
    ''');
    String key(Map<String, Object?> r) =>
        '${r['semester']}|${(r['name']! as String).toLowerCase()}|${r['date']}';
    return SapRecords._(
      {for (final r in rows) key(r): r['status']! as String},
      {
        for (final r in rows)
          if (r['sap'] == 1) key(r),
      },
    );
  }

  FetchChange changeTo(SapRecords later) {
    var lectures = 0, marks = 0;
    for (final key in later._sap) {
      final mark = later._marks[key];
      final before = _marks[key];
      if (before == null) {
        lectures++;
      } else if (before != mark) {
        marks++;
      }
    }
    return FetchChange(
      lectures: lectures,
      marks: marks,
      removed: _sap.where((k) => !later._marks.containsKey(k)).length,
    );
  }
}

/// What one fetch brought.
class FetchChange {
  const FetchChange({this.lectures = 0, this.marks = 0, this.removed = 0});

  /// Lectures that weren't there before.
  final int lectures;

  /// Lectures already there that SAP has since marked or corrected.
  final int marks;

  /// Lectures SAP has taken back.
  final int removed;

  bool get isNothing => lectures == 0 && marks == 0 && removed == 0;

  /// "3 new lectures, 1 mark updated."
  String get summary {
    String count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
    return '${[
      if (lectures > 0) count(lectures, 'new lecture', 'new lectures'),
      if (marks > 0) count(marks, 'mark updated', 'marks updated'),
      if (removed > 0) count(removed, 'lecture removed by SAP', 'lectures removed by SAP'),
    ].join(', ')}.';
  }
}
