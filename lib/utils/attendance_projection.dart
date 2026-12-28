import '../models/attendance_point.dart';
import '../models/attendance_schedule.dart';
import 'attendance_absence.dart';
import 'calculation_utils.dart';

class ProjLine {
  final String label;
  final String short;
  final List<ProjPoint> points;

  /// Lectures attended after the last record, under this scenario.
  final double attended;

  const ProjLine(this.label, this.short, this.points, this.attended);

  double get finalPct => points.last.pct;
}

/// The user's third line can skip recurring slots, a count, or calendar dates.
class CustomScenario {
  final bool countMode;
  final Set<int> skipMinutes;
  final Set<int> skipWeekdays;
  final AbsencePlan? absence;

  /// Null defaults to the target-based budget, or zero without a target.
  final int? missCount;

  const CustomScenario({
    this.countMode = false,
    this.skipMinutes = const {},
    this.skipWeekdays = const {},
    this.absence,
    this.missCount,
  });
}

const _weekdayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekdayLong = [
  'Mondays',
  'Tuesdays',
  'Wednesdays',
  'Thursdays',
  'Fridays',
  'Saturdays',
  'Sundays',
];

// A null minute represents a slot with no time. It can still be missed by weekday.
class _ForecastDay {
  final DateTime date;
  final openMinutes = <int?>[];
  int held = 0;
  int fixedPresent = 0;

  _ForecastDay(this.date);
}

/// Pre-indexed recorded history and future schedule for one `(report, subject, end)`.
/// Reusing this across scenario edits avoids re-scanning the entire report and
/// re-expanding the timetable on every slider drag or chip toggle.
class ProjectionBase {
  final ProjectionSchedule report;
  final int? subjectId;
  final DateTime from;
  final DateTime end;
  final int attended;
  final int total;
  final double pace;
  final List<ProjPoint> history;
  final Map<int, String> slots;
  final List<int> weekdays;
  final List<_ForecastDay> _days;
  final int _fixedPresent;
  final int _fixedTotal;
  final int _scheduled;
  final int pending;

  ProjectionBase._({
    required this.report,
    required this.subjectId,
    required this.from,
    required this.end,
    required this.attended,
    required this.total,
    required this.pace,
    required this.history,
    required this.slots,
    required this.weekdays,
    required List<_ForecastDay> days,
    required int fixedPresent,
    required int fixedTotal,
    required int scheduled,
    required this.pending,
  }) : _days = days,
       _fixedPresent = fixedPresent,
       _fixedTotal = fixedTotal,
       _scheduled = scheduled;

  static ProjectionBase? prepare({
    required ProjectionSchedule report,
    required DateTime end,
    int? subjectId,
  }) {
    bool inScope(ProjectionLecture l) =>
        subjectId == null || l.subjectId == subjectId;
    final from = report.lastRecordedDay;
    if (from == null) return null;

    // Several lectures normally share each date. Parse it once per forecast.
    final parsed = <String, DateTime?>{};
    DateTime? dayOf(ProjectionLecture l) =>
        parsed.putIfAbsent(l.baseDate, () => l.day);

    final byDay = <DateTime, ({int attended, int total})>{};
    final allSimulated = <String, ProjectionLecture>{};
    var pending = 0;

    for (final l in report.lectures) {
      if (l.simulated) {
        if (l.status == 'P' || l.status == 'A') {
          allSimulated[l.key] = l;
        }
        continue;
      }
      if (!inScope(l)) continue;
      if (l.status == 'NU') {
        pending++;
        continue;
      }
      if (l.status != 'P' && l.status != 'A') continue;
      final d = dayOf(l);
      if (d == null) continue;
      final counts = byDay[d] ?? (attended: 0, total: 0);
      byDay[d] = (
        attended: counts.attended + (l.status == 'P' ? 1 : 0),
        total: counts.total + 1,
      );
    }
    if (byDay.isEmpty) return null;

    final cutoff = from.subtract(const Duration(days: 30));
    var a = 0, t = 0, ra = 0, rt = 0;
    final history = <ProjPoint>[];
    for (final d in byDay.keys.toList()..sort()) {
      final counts = byDay[d]!;
      a += counts.attended;
      t += counts.total;
      if (d.isAfter(cutoff)) {
        ra += counts.attended;
        rt += counts.total;
      }
      history.add(ProjPoint(d, calculatePercentage(a, t)));
    }
    final pace = rt > 0 ? ra / rt : a / t;

    final allFuture = end.isAfter(from)
        ? report.expectedBetween(from, end)
        : const <ProjectionLecture>[];
    final slots = <int, String>{};
    final weekdays = <int>{};
    final futureDays = <DateTime, _ForecastDay>{};
    var scheduled = 0, fixedTotal = 0, fixedPresent = 0;
    for (final l in allFuture) {
      final d = dayOf(l)!;
      final minute = l.time.isEmpty ? null : l.minuteOfDay;
      if (minute != null) slots[minute] ??= shortLectureTime(l.time);
      weekdays.add(d.weekday);
      if (!inScope(l)) continue;
      final day = futureDays[d] ??= _ForecastDay(d);
      day.held++;
      scheduled++;
      final mark = allSimulated.isEmpty ? null : allSimulated[l.key];
      if (mark == null) {
        day.openMinutes.add(minute);
      } else {
        fixedTotal++;
        if (mark.status == 'P') {
          day.fixedPresent++;
          fixedPresent++;
        }
      }
    }

    return ProjectionBase._(
      report: report,
      subjectId: subjectId,
      from: from,
      end: end,
      attended: a,
      total: t,
      pace: pace,
      history: List.unmodifiable(history),
      slots: Map.unmodifiable(
        Map.fromEntries(
          slots.entries.toList()..sort((x, y) => x.key.compareTo(y.key)),
        ),
      ),
      weekdays: List.unmodifiable(weekdays.toList()..sort()),
      days: futureDays.values.toList()
        ..sort((a, b) => a.date.compareTo(b.date)),
      fixedPresent: fixedPresent,
      fixedTotal: fixedTotal,
      scheduled: scheduled,
      pending: pending,
    );
  }
}

/// Running percentage up to the last record, and where three scenarios land
/// by [end]. Future lectures come from the timetable the report implies.
class Projection {
  final List<ProjPoint> history;
  final DateTime from;
  final DateTime end;
  final int attended;
  final int total;
  final double? target;
  final int left;

  /// Most lectures that can be missed before [end] and still finish on
  /// [target]. Negative when even full attendance falls short. Null for a
  /// view with no attendance target.
  final int? maxMiss;

  /// The slider value actually used, clamped to [left].
  final int missCount;

  /// Attend all, recent pace, then the custom line when configured.
  final List<ProjLine> lines;

  /// minuteOfDay -> display time, for every slot the timetable holds.
  final Map<int, String> slots;

  /// Weekdays (DateTime.monday…) that hold lectures.
  final List<int> weekdays;

  /// Lectures before [from] the portal hasn't marked yet. They will count
  /// once marked, but nobody knows which way, so they sit outside every line.
  final int pending;

  /// Lectures ahead that the user has already simulated. Every line takes
  /// their marked outcome as given; [left] is only what is still undecided.
  final int simulatedAhead;

  const Projection._({
    required this.history,
    required this.from,
    required this.end,
    required this.attended,
    required this.total,
    required this.target,
    required this.left,
    required this.maxMiss,
    required this.missCount,
    required this.lines,
    required this.slots,
    required this.weekdays,
    required this.pending,
    required this.simulatedAhead,
  });

  double get pct => calculatePercentage(attended, total);

  /// Null when there is nothing to project from (no daily records yet).
  static Projection? build({
    required ProjectionSchedule report,
    required double? target,
    required DateTime end,
    int? subjectId,
    CustomScenario custom = const CustomScenario(),
  }) {
    final base = ProjectionBase.prepare(
      report: report,
      end: end,
      subjectId: subjectId,
    );
    if (base == null) return null;
    return buildFromBase(base: base, target: target, custom: custom);
  }

  /// Evaluates a [custom] scenario against a pre-indexed [ProjectionBase].
  static Projection buildFromBase({
    required ProjectionBase base,
    required double? target,
    CustomScenario custom = const CustomScenario(),
  }) {
    final a = base.attended;
    final t = base.total;
    final from = base.from;
    final end = base.end;
    final pace = base.pace;
    final slots = base.slots;
    final days = base._days;
    final absence = custom.absence;
    // Date plans deliberately ignore saved marks, including on the pace line.
    final fixedT = absence == null ? base._fixedTotal : 0;
    final fixedA = absence == null ? base._fixedPresent : 0;
    final left = base._scheduled - fixedT;

    final maxMiss = target == null
        ? null
        : (a + fixedA + left - target / 100 * (t + fixedT + left) + 1e-9)
              .floor();
    final missCount = (custom.missCount ?? maxMiss ?? 0).clamp(0, left);

    ProjLine line(
      String label,
      String short,
      double Function(_ForecastDay day, int free, int before) take,
    ) {
      var att = a.toDouble(), tot = t, seen = 0;
      var extra = 0.0;
      final pts = [ProjPoint(from, calculatePercentage(a, t))];
      for (final day in days) {
        final free = absence == null ? day.openMinutes.length : day.held;
        final fixed = absence == null ? day.fixedPresent : 0;
        final k = take(day, free, seen) + fixed;
        extra += k;
        att += k;
        tot += day.held;
        seen += free;
        pts.add(ProjPoint(day.date, att / tot * 100));
      }
      return ProjLine(label, short, pts, extra);
    }

    int missedBy(int k) => left == 0 ? 0 : k * missCount ~/ left;

    final ProjLine? third;
    if (absence != null) {
      final skipped = days
          .where((day) => absence.includes(day.date))
          .fold<int>(0, (n, day) => n + day.held);
      final label = absence.range == null
          ? 'Skip selected dates'
          : 'Skip date range';
      third = absence.isEmpty
          ? null
          : line(
              '$label ($skipped ${skipped == 1 ? 'lecture' : 'lectures'})',
              absence.range == null ? 'Selected dates' : 'Date range',
              (day, free, _) =>
                  absence.includes(day.date) ? 0 : free.toDouble(),
            );
    } else if (custom.countMode) {
      third = line(
        'Miss $missCount of $left, spread evenly',
        'Miss $missCount',
        (_, free, before) =>
            (free - (missedBy(before + free) - missedBy(before))).toDouble(),
      );
    } else {
      final skippedByDay = <_ForecastDay, int>{};
      var skipped = 0;
      for (final day in days) {
        final count = custom.skipWeekdays.contains(day.date.weekday)
            ? day.openMinutes.length
            : day.openMinutes.where(custom.skipMinutes.contains).length;
        skippedByDay[day] = count;
        skipped += count;
      }
      final full = [
        for (final m in custom.skipMinutes.toList()..sort())
          if (slots[m] != null) slots[m]!,
        for (final w in custom.skipWeekdays.toList()..sort())
          _weekdayLong[w - 1],
      ];
      final short = [
        for (final m in custom.skipMinutes.toList()..sort())
          if (slots[m] != null) slots[m]!,
        for (final w in custom.skipWeekdays.toList()..sort())
          _weekdayShort[w - 1],
      ];
      String join(List<String> p) => p.length == 1
          ? p.single
          : '${p.sublist(0, p.length - 1).join(', ')} and ${p.last}';
      third = line(
        full.isEmpty
            ? 'Pick slots or days to skip'
            : 'Skip ${join(full)} ($skipped lecture${skipped == 1 ? '' : 's'})',
        short.isEmpty
            ? 'Skip nothing'
            : short.length > 2
            ? 'Skip ${short.length} picks'
            : 'Skip ${short.join(' + ')}',
        (day, free, _) => (free - skippedByDay[day]!).toDouble(),
      );
    }

    return Projection._(
      history: base.history,
      from: from,
      end: end,
      attended: a,
      total: t,
      target: target,
      left: left,
      maxMiss: maxMiss,
      missCount: missCount,
      lines: [
        line(
          'Attend every lecture',
          'Attend all',
          (_, free, _) => free.toDouble(),
        ),
        line(
          'Keep your 30-day pace (${(pace * 100).round()}%)',
          '30-day pace',
          (_, free, _) => free * pace,
        ),
        ?third,
      ],
      slots: slots,
      weekdays: base.weekdays,
      pending: base.pending,
      simulatedAhead: fixedT,
    );
  }
}

/// How long after the last record term is assumed to run until the user
/// sets a real end date.
const kTermEstimateWeeks = 6;
