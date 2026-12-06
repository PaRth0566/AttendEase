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
    bool inScope(ProjectionLecture l) =>
        subjectId == null || l.subjectId == subjectId;
    // "So far" is the report itself. Simulated days are the user's guess at
    // the future, so they are folded into the lines below, on their own days.
    final counted = [
      for (final l in report.lectures)
        if (!l.simulated &&
            (l.status == 'P' || l.status == 'A') &&
            l.day != null &&
            inScope(l))
          l,
    ];
    if (counted.isEmpty) return null;

    // Start from the report's last day, not the last simulated one: every
    // timetable lecture in between still has to happen.
    final from = report.lastRecordedDay;
    if (from == null) return null;
    final pending = report.lectures
        .where((l) => !l.simulated && l.status == 'NU' && inScope(l))
        .length;
    final absence = custom.absence;
    // A date-based what-if starts from real marks and assumes full attendance
    // outside the selection, independently of saved Calendar simulations.
    final simulated = {
      if (absence == null)
        for (final l in report.lectures)
          if (l.simulated && (l.status == 'P' || l.status == 'A')) l.key: l,
    };

    final byDay = <DateTime, List<ProjectionLecture>>{};
    for (final l in counted) {
      (byDay[l.day!] ??= []).add(l);
    }
    final days = byDay.keys.toList()..sort();
    var a = 0, t = 0;
    final history = <ProjPoint>[];
    for (final d in days) {
      for (final l in byDay[d]!) {
        t++;
        if (l.status == 'P') a++;
      }
      history.add(ProjPoint(d, calculatePercentage(a, t)));
    }

    final allFuture = end.isAfter(from)
        ? report.expectedBetween(from, end)
        : const <ProjectionLecture>[];
    final slots = <int, String>{};
    final weekdays = <int>{};
    for (final l in allFuture) {
      if (l.time.isNotEmpty) slots[l.minuteOfDay] ??= shortLectureTime(l.time);
      weekdays.add(l.day!.weekday);
    }
    final futureDays = <DateTime, List<ProjectionLecture>>{};
    for (final l in allFuture.where(inScope)) {
      (futureDays[l.day!] ??= []).add(l);
    }
    final fDays = futureDays.keys.toList()..sort();
    var left = 0, fixedA = 0, fixedT = 0;
    for (final d in fDays) {
      for (final l in futureDays[d]!) {
        final sim = simulated[l.key];
        if (sim == null) {
          left++;
        } else {
          fixedT++;
          if (sim.status == 'P') fixedA++;
        }
      }
    }
    bool open(ProjectionLecture l) => !simulated.containsKey(l.key);

    // Recent pace: real records in the 30 days before the last one.
    final cutoff = from.subtract(const Duration(days: 30));
    var ra = 0, rt = 0;
    for (final l in counted) {
      if (!l.day!.isAfter(cutoff)) continue;
      rt++;
      if (l.status == 'P') ra++;
    }
    final pace = rt > 0 ? ra / rt : a / t;

    final maxMiss = target == null
        ? null
        : (a + fixedA + left - target / 100 * (t + fixedT + left) + 1e-9)
              .floor();
    final missCount = (custom.missCount ?? maxMiss ?? 0).clamp(0, left);

    bool skips(ProjectionLecture l) =>
        (l.time.isNotEmpty && custom.skipMinutes.contains(l.minuteOfDay)) ||
        custom.skipWeekdays.contains(l.day!.weekday);

    ProjLine line(
      String label,
      String short,
      double Function(List<ProjectionLecture> day, int before) take,
    ) {
      var att = a.toDouble(), tot = t, seen = 0;
      var extra = 0.0;
      final pts = [ProjPoint(from, calculatePercentage(a, t))];
      for (final d in fDays) {
        final day = futureDays[d]!;
        // Simulated lectures keep their marked outcome under every scenario;
        // the scenario only decides the rest.
        final free = day.where(open).toList();
        final k =
            take(free, seen) +
            day.where((l) => simulated[l.key]?.status == 'P').length;
        extra += k;
        att += k;
        tot += day.length;
        seen += free.length;
        pts.add(ProjPoint(d, att / tot * 100));
      }
      return ProjLine(label, short, pts, extra);
    }

    int missedBy(int k) => left == 0 ? 0 : k * missCount ~/ left;

    final ProjLine? third;
    if (absence != null) {
      final skipped = fDays
          .where(absence.includes)
          .fold<int>(0, (n, d) => n + futureDays[d]!.length);
      final label = absence.range == null
          ? 'Skip selected dates'
          : 'Skip date range';
      third = absence.isEmpty
          ? null
          : line(
              '$label ($skipped ${skipped == 1 ? 'lecture' : 'lectures'})',
              absence.range == null ? 'Selected dates' : 'Date range',
              (l, _) => l.isEmpty || absence.includes(l.first.day!)
                  ? 0
                  : l.length.toDouble(),
            );
    } else if (custom.countMode) {
      third = line(
        'Miss $missCount of $left, spread evenly',
        'Miss $missCount',
        (l, before) =>
            (l.length - (missedBy(before + l.length) - missedBy(before)))
                .toDouble(),
      );
    } else {
      final skipped = fDays.fold<int>(
        0,
        (n, d) => n + futureDays[d]!.where((l) => open(l) && skips(l)).length,
      );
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
        (l, _) => l.where((x) => !skips(x)).length.toDouble(),
      );
    }

    return Projection._(
      history: history,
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
          (l, _) => l.length.toDouble(),
        ),
        line(
          'Keep your 30-day pace (${(pace * 100).round()}%)',
          '30-day pace',
          (l, _) => l.length * pace,
        ),
        ?third,
      ],
      slots: Map.fromEntries(
        slots.entries.toList()..sort((x, y) => x.key.compareTo(y.key)),
      ),
      weekdays: weekdays.toList()..sort(),
      pending: pending,
      simulatedAhead: fixedT,
    );
  }
}

/// How long after the last record term is assumed to run until the user
/// sets a real end date.
const kTermEstimateWeeks = 6;
