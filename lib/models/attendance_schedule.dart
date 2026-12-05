import 'package:flutter/foundation.dart';

/// The recorded lectures and recurring schedule used by attendance forecasts.
abstract interface class ProjectionSchedule {
  Iterable<ProjectionLecture> get lectures;
  DateTime? get lastRecordedDay;

  Iterable<ProjectionLecture> expectedBetween(DateTime from, DateTime end);
}

/// One recorded or scheduled lecture used by an attendance forecast.
///
/// [date] keeps the parser's `yyyy-MM-dd` form, including the `_n` suffix it
/// adds to a second lecture of the same subject on one day, so the shape stays
/// interchangeable with what `calculation_utils.dart` expects.
@immutable
class ProjectionLecture {
  final String date;
  final int subjectId;
  final String time;

  /// `P` present, `A` absent, `NU` not updated yet, `NC` not conducted.
  final String status;

  /// A "what if" lecture the user marked on a day after the report ends. It
  /// counts toward every number exactly like a real one, but is drawn faded
  /// and can be cleared in one go.
  final bool simulated;

  const ProjectionLecture({
    required this.date,
    required this.subjectId,
    required this.time,
    required this.status,
    this.simulated = false,
  });

  /// Unique within a report: the parser already de-duplicates on
  /// subject + date + time.
  String get key => '$date|$subjectId|$time';

  String get baseDate => date.split('_').first;

  DateTime? get day => DateTime.tryParse(baseDate);

  int get minuteOfDay => lectureMinuteOfDay(time);
}

/// One recurring lecture in the weekly timetable.
@immutable
class TimetableSlot {
  final int subjectId;

  /// Display time such as `9:20:00 AM`; empty when unknown.
  final String time;

  const TimetableSlot(this.subjectId, this.time);

  int get minuteOfDay => lectureMinuteOfDay(time);

  Map<String, dynamic> toJson() => {'s': subjectId, 't': time};

  factory TimetableSlot.fromJson(Map<String, dynamic> j) =>
      TimetableSlot((j['s'] as num).toInt(), (j['t'] ?? '') as String);
}

/// Minutes since midnight from a timed SAP lecture or timetable entry.
int lectureMinuteOfDay(String time) {
  final m = RegExp(
    r'(\d{1,2}):(\d{2})(?::\d{2})?\s*([AP]M)',
    caseSensitive: false,
  ).firstMatch(time);
  if (m == null) return 0;
  var h = int.parse(m.group(1)!) % 12;
  if (m.group(3)!.toUpperCase() == 'PM') h += 12;
  return h * 60 + int.parse(m.group(2)!);
}

String shortLectureTime(String time) => time.replaceFirstMapped(
  RegExp(r'^(\d{1,2}:\d{2}):\d{2}'),
  (match) => match.group(1)!,
);
