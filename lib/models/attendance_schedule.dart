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

  String get baseDate {
    final sep = date.indexOf('_');
    return sep == -1 ? date : date.substring(0, sep);
  }

  DateTime? get day => parseLectureDay(date);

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

final _lectureTimePattern = RegExp(
  r'(\d{1,2}):(\d{2})(?::\d{2})?\s*([AP]M)',
  caseSensitive: false,
);
final _lectureSecondsPattern = RegExp(r'^(\d{1,2}:\d{2}):\d{2}');

bool _isDigit(int code) => code >= 48 && code <= 57;

/// Parses a `yyyy-MM-dd` (or `yyyy-MM-dd_n`) lecture date without regex or
/// `split` allocations on the common path.
DateTime? parseLectureDay(String date) {
  final sep = date.indexOf('_');
  final len = sep == -1 ? date.length : sep;
  if (len == 10 &&
      date.codeUnitAt(4) == 45 &&
      date.codeUnitAt(7) == 45 &&
      _isDigit(date.codeUnitAt(0)) &&
      _isDigit(date.codeUnitAt(1)) &&
      _isDigit(date.codeUnitAt(2)) &&
      _isDigit(date.codeUnitAt(3)) &&
      _isDigit(date.codeUnitAt(5)) &&
      _isDigit(date.codeUnitAt(6)) &&
      _isDigit(date.codeUnitAt(8)) &&
      _isDigit(date.codeUnitAt(9))) {
    final y =
        (date.codeUnitAt(0) - 48) * 1000 +
        (date.codeUnitAt(1) - 48) * 100 +
        (date.codeUnitAt(2) - 48) * 10 +
        (date.codeUnitAt(3) - 48);
    final m = (date.codeUnitAt(5) - 48) * 10 + (date.codeUnitAt(6) - 48);
    final d = (date.codeUnitAt(8) - 48) * 10 + (date.codeUnitAt(9) - 48);
    if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
      final parsed = DateTime(y, m, d);
      if (parsed.year == y && parsed.month == m && parsed.day == d) {
        return parsed;
      }
      return null;
    }
    return null;
  }
  return DateTime.tryParse(sep == -1 ? date : date.substring(0, sep));
}

/// Formats a calendar date as `yyyy-MM-dd` without `intl` locale lookup.
String formatIsoDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// Minutes since midnight from a timed SAP lecture or timetable entry.
int lectureMinuteOfDay(String time) {
  final m = _lectureTimePattern.firstMatch(time);
  if (m == null) return 0;
  var h = int.parse(m.group(1)!) % 12;
  if (m.group(3)!.toUpperCase() == 'PM') h += 12;
  return h * 60 + int.parse(m.group(2)!);
}

String shortLectureTime(String time) =>
    time.replaceFirstMapped(_lectureSecondsPattern, (match) => match.group(1)!);
