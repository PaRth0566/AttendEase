import '../models/attendance_schedule.dart';
import '../models/subject.dart';
import 'calculation_utils.dart';

DateTime _day(DateTime date) =>
    (!date.isUtc && // equal to no local date, whatever its time
        date.hour == 0 &&
        date.minute == 0 &&
        date.second == 0 &&
        date.millisecond == 0 &&
        date.microsecond == 0)
    ? date
    : DateTime(date.year, date.month, date.day);

DateTime firstPlannableAbsence(DateTime lastRecord, DateTime now) {
  final latest = lastRecord.isAfter(now) ? lastRecord : now;
  return DateTime(latest.year, latest.month, latest.day + 1);
}

class AbsencePlan {
  AbsencePlan.specific(Iterable<DateTime> days)
    : dates = Set.unmodifiable(days.map(_day)),
      range = null;

  AbsencePlan.range(DateTime start, DateTime end)
    : dates = const {},
      range = (start: _day(start), end: _day(end));

  final Set<DateTime> dates;
  final ({DateTime start, DateTime end})? range;

  bool get isEmpty => range == null && dates.isEmpty;

  bool includes(DateTime date) {
    final day = _day(date);
    final bounds = range;
    return bounds == null
        ? dates.contains(day)
        : !day.isBefore(bounds.start) && !day.isAfter(bounds.end);
  }

  AbsencePlan? within(DateTime first, DateTime last) {
    if (last.isBefore(first)) return null;
    final bounds = range;
    if (bounds == null) {
      if (dates.isEmpty) return null;
      if (dates.every((d) => !d.isBefore(first) && !d.isAfter(last))) {
        return this;
      }
      final days = dates.where((d) => !d.isBefore(first) && !d.isAfter(last));
      return days.isEmpty ? null : AbsencePlan.specific(days);
    }
    final start = bounds.start.isBefore(first) ? first : bounds.start;
    final end = bounds.end.isAfter(last) ? last : bounds.end;
    if (end.isBefore(start)) return null;
    if (start == bounds.start && end == bounds.end) return this;
    return AbsencePlan.range(start, end);
  }
}

class AbsenceImpact {
  const AbsenceImpact({
    required this.name,
    required this.target,
    required this.finalAttended,
    required this.finalTotal,
    required this.currentPct,
    required this.missed,
    required this.lowestOnMissedDay,
    required this.recoveryDays,
    required this.recoveryDate,
    required this.daysToKeep,
  });

  final String name;
  final double? target;
  final int finalAttended;
  final int finalTotal;
  final double? currentPct;
  final int missed;
  final double? lowestOnMissedDay;
  final int? recoveryDays;
  final DateTime? recoveryDate;
  final int? daysToKeep;

  double get finalPct => calculatePercentage(finalAttended, finalTotal);
  double get attendAllPct =>
      calculatePercentage(finalAttended + missed, finalTotal);

  bool get dipsBelowTarget {
    final minimum = target;
    final low = lowestOnMissedDay;
    return minimum != null && low != null && low < minimum - 1e-9;
  }

  int get shortfall => _shortfall(finalAttended, finalTotal, target);
}

int _shortfall(int attended, int total, double? target) {
  if (target == null || total == 0) return 0;
  final required = (target / 100 * total - 1e-9).ceil();
  return required > attended ? required - attended : 0;
}

class AbsenceImpactSummary {
  const AbsenceImpactSummary(
    this.overall,
    this.subjects,
    this.schoolDaysMissed,
  );

  final AbsenceImpact overall;
  final List<AbsenceImpact> subjects;
  final int schoolDaysMissed;

  static AbsenceImpactSummary build({
    required ProjectionSchedule report,
    required DateTime end,
    required AbsencePlan plan,
    required double overallTarget,
    required Iterable<Subject> subjects,
    required bool overallOnlyTarget,
  }) {
    final overall = _AttendanceCounts('Overall', overallTarget);
    final bySubject = {
      for (final subject in subjects)
        ?subject.id: _AttendanceCounts(
          subject.name,
          overallOnlyTarget || subject.requiredPercent <= 0
              ? null
              : subject.requiredPercent,
        ),
    };
    final parsed = <String, DateTime?>{};
    DateTime? dayOf(ProjectionLecture lecture) =>
        parsed.putIfAbsent(lecture.baseDate, () => lecture.day);

    for (final lecture in report.lectures) {
      if (lecture.simulated) continue;
      if (lecture.status != 'P' && lecture.status != 'A') continue;
      if (dayOf(lecture) == null) continue;
      overall.record(lecture.status == 'P');
      bySubject[lecture.subjectId]?.record(lecture.status == 'P');
    }
    final from = report.lastRecordedDay;
    if (from != null && end.isAfter(from)) {
      for (final lecture in report.expectedBetween(from, end)) {
        final day = dayOf(lecture);
        if (day == null) continue;
        overall.schedule(day);
        bySubject[lecture.subjectId]?.schedule(day);
      }
    }
    final impacts = bySubject.values.map((s) => s.project(plan)).toList();
    impacts.sort((a, b) {
      if ((a.shortfall > 0) != (b.shortfall > 0)) {
        return a.shortfall > 0 ? -1 : 1;
      }
      final gapA = a.finalPct - (a.target ?? 0);
      final gapB = b.finalPct - (b.target ?? 0);
      return gapA.compareTo(gapB);
    });
    return AbsenceImpactSummary(
      overall.project(plan),
      impacts,
      overall.days.keys.where(plan.includes).length,
    );
  }
}

class _AttendanceCounts {
  _AttendanceCounts(this.name, this.target);

  final String name;
  final double? target;
  final days = <DateTime, int>{};
  int attended = 0;
  int total = 0;

  void record(bool present) {
    if (present) attended++;
    total++;
  }

  void schedule(DateTime day) =>
      days.update(day, (count) => count + 1, ifAbsent: () => 1);

  AbsenceImpact project(AbsencePlan plan) {
    var runningAttended = attended;
    var runningTotal = total;
    var missed = 0;
    double? lowest;
    int? recoveryDays;
    DateTime? recoveryDate;
    var daysSinceAbsence = 0;
    var belowAfterAbsence = false;
    final missedPerDay = <int>[];
    for (final day in days.keys.toList()..sort()) {
      final count = days[day]!;
      runningTotal += count;
      if (plan.includes(day)) {
        missed += count;
        missedPerDay.add(count);
        final pct = calculatePercentage(runningAttended, runningTotal);
        if (lowest == null || pct < lowest) lowest = pct;
        belowAfterAbsence = target != null && pct < target! - 1e-9;
        if (belowAfterAbsence) {
          daysSinceAbsence = 0;
          recoveryDays = null;
          recoveryDate = null;
        }
      } else {
        runningAttended += count;
        if (belowAfterAbsence && recoveryDate == null) {
          daysSinceAbsence++;
          if (calculatePercentage(runningAttended, runningTotal) >=
              target! - 1e-9) {
            recoveryDays = daysSinceAbsence;
            recoveryDate = day;
          }
        }
      }
    }
    final shortfall = _shortfall(runningAttended, runningTotal, target);
    int? daysToKeep;
    if (shortfall > 0 && shortfall <= missed) {
      // The most lecture-heavy days give the fewest days needed for this target.
      missedPerDay.sort((a, b) => b.compareTo(a));
      var covered = 0;
      var kept = 0;
      while (covered < shortfall) {
        covered += missedPerDay[kept];
        kept++;
      }
      daysToKeep = kept;
    }
    return AbsenceImpact(
      name: name,
      target: target,
      finalAttended: runningAttended,
      finalTotal: runningTotal,
      currentPct: total == 0 ? null : calculatePercentage(attended, total),
      missed: missed,
      lowestOnMissedDay: lowest,
      recoveryDays: recoveryDays,
      recoveryDate: recoveryDate,
      daysToKeep: daysToKeep,
    );
  }
}
