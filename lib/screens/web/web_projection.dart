import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../models/subject.dart';
import '../../services/web_report_store.dart';
import 'web_ui.dart';

// ── Model ───────────────────────────────────────────────────────────────────

class ProjPoint {
  final DateTime day;
  final double pct;
  const ProjPoint(this.day, this.pct);
}

class ProjLine {
  final String label;
  final String short;
  final List<ProjPoint> points;

  /// Lectures attended after the last record, under this scenario.
  final double attended;

  const ProjLine(this.label, this.short, this.points, this.attended);

  double get finalPct => points.last.pct;
}

/// The user's own third line: skip whole time slots and/or weekdays, or miss
/// a number of lectures spread evenly over the rest of term.
class CustomScenario {
  final bool countMode;
  final Set<int> skipMinutes;
  final Set<int> skipWeekdays;

  /// Null means "as many as still keeps the target".
  final int? missCount;

  const CustomScenario({
    this.countMode = false,
    this.skipMinutes = const {},
    this.skipWeekdays = const {},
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
  final double target;
  final int left;

  /// Most lectures that can be missed before [end] and still finish on
  /// [target]. Negative when even full attendance falls short.
  final int maxMiss;

  /// The slider value actually used, clamped to [left].
  final int missCount;

  /// Attend all, recent pace, custom — always in that order.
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

  double get pct => percentOf(attended, total);

  /// Null when there is nothing to project from (no daily records yet).
  static Projection? build({
    required WebReport report,
    required double target,
    required DateTime end,
    int? subjectId,
    CustomScenario custom = const CustomScenario(),
  }) {
    bool inScope(WebLecture l) =>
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
    final from = report.lastRecordedDay!;
    final pending = report.lectures
        .where((l) => !l.simulated && l.status == 'NU' && inScope(l))
        .length;
    final simulated = {
      for (final l in report.lectures)
        if (l.simulated && (l.status == 'P' || l.status == 'A')) l.key: l,
    };

    final byDay = <DateTime, List<WebLecture>>{};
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
      history.add(ProjPoint(d, percentOf(a, t)));
    }

    final allFuture = end.isAfter(from)
        ? report.expectedBetween(from, end)
        : const <WebLecture>[];
    final slots = <int, String>{};
    final weekdays = <int>{};
    for (final l in allFuture) {
      if (l.time.isNotEmpty) slots[l.minuteOfDay] ??= shortTime(l.time);
      weekdays.add(l.day!.weekday);
    }
    final futureDays = <DateTime, List<WebLecture>>{};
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
    bool open(WebLecture l) => !simulated.containsKey(l.key);

    // Recent pace: real records in the 30 days before the last one.
    final cutoff = from.subtract(const Duration(days: 30));
    var ra = 0, rt = 0;
    for (final l in counted) {
      if (!l.day!.isAfter(cutoff)) continue;
      rt++;
      if (l.status == 'P') ra++;
    }
    final pace = rt > 0 ? ra / rt : a / t;

    final maxMiss =
        (a + fixedA + left - target / 100 * (t + fixedT + left) + 1e-9)
            .floor();
    final missCount = (custom.missCount ?? maxMiss).clamp(0, left);

    bool skips(WebLecture l) =>
        custom.skipMinutes.contains(l.minuteOfDay) ||
        custom.skipWeekdays.contains(l.day!.weekday);

    ProjLine line(
      String label,
      String short,
      double Function(List<WebLecture> day, int before) take,
    ) {
      var att = a.toDouble(), tot = t, seen = 0;
      var extra = 0.0;
      final pts = [ProjPoint(from, percentOf(a, t))];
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

    final ProjLine third;
    if (custom.countMode) {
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
        line('Attend every lecture', 'Attend all', (l, _) => l.length.toDouble()),
        line(
          'Keep your 30-day pace (${(pace * 100).round()}%)',
          '30-day pace',
          (l, _) => l.length * pace,
        ),
        third,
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

/// The last day of term for projections, and whether it is only an estimate.
(DateTime, bool) termEndFor(WebReport r) {
  final last = r.lastRecordedDay ?? DateTime.now();
  final saved = r.termEndDay;
  if (saved != null) return (saved, false);
  return (last.add(const Duration(days: kTermEstimateWeeks * 7)), true);
}

// ── Widget ──────────────────────────────────────────────────────────────────

/// "Where you'll finish": the running percentage, then attend-all, recent
/// pace and a scenario the user builds, out to a term end they choose.
class WebProjection extends StatefulWidget {
  final WebReport report;
  final double overallTarget;

  const WebProjection({
    super.key,
    required this.report,
    required this.overallTarget,
  });

  @override
  State<WebProjection> createState() => _WebProjectionState();
}

class _WebProjectionState extends State<WebProjection> {
  int? _subject;
  bool _countMode = false;
  Set<int>? _minutes;
  final Set<int> _days = {};
  int? _miss;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = widget.report;
    final subjects = r.isJunior ? const <Subject>[] : r.subjects;
    if (_subject != null && !subjects.any((s) => s.id == _subject)) {
      _subject = null;
    }
    final subject = _subject == null
        ? null
        : subjects.firstWhere((s) => s.id == _subject);
    final target = subject?.requiredPercent ?? widget.overallTarget;

    // The term end: saved, or a plain estimate until the user sets one.
    final (end, estimated) = termEndFor(r);

    var proj = Projection.build(
      report: r,
      target: target,
      end: end,
      subjectId: _subject,
      custom: CustomScenario(
        countMode: _countMode,
        skipMinutes: _minutes ?? const {},
        skipWeekdays: _days,
        missCount: _miss,
      ),
    );
    if (proj == null) {
      return Text(
        'The projection appears once the report has lecture-by-lecture rows.',
        style: sans(14, p.muted),
      );
    }
    // First build: start the custom line on the earliest slot, the one most
    // students are tempted to skip.
    if (_minutes == null) {
      _minutes = {if (proj.slots.isNotEmpty) proj.slots.keys.first};
      proj = Projection.build(
        report: r,
        target: target,
        end: end,
        subjectId: _subject,
        custom: CustomScenario(skipMinutes: _minutes!, skipWeekdays: _days),
      )!;
    }
    final pr = proj;
    final fmt = DateFormat('d MMM yyyy');

    final toolbar = Wrap(
      spacing: 20,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (subjects.length > 1)
          _Labeled(
            label: 'Show',
            child: _Dropdown(
              value: _subject ?? -1,
              items: {
                -1: 'Overall',
                for (final s in subjects) s.id!: s.name,
              },
              onChanged: (v) => setState(() {
                _subject = v == -1 ? null : v;
                _miss = null;
              }),
            ),
          ),
        _Labeled(
          label: 'Term ends',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _OutlineButton(
                label: fmt.format(end),
                icon: Icons.calendar_today_outlined,
                onTap: () async {
                  final first = pr.history.first.day;
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: end.isBefore(first) ? first : end,
                    firstDate: first,
                    lastDate: pr.from.add(const Duration(days: 365)),
                    helpText: 'Last day of term',
                  );
                  if (picked != null) {
                    await WebReportStore.instance.setTermEnd(picked);
                  }
                },
              ),
              const SizedBox(width: 8),
              if (estimated)
                AppTooltip(
                  glass: true,
                  message:
                      'The report does not say when term ends, so this is '
                      '$kTermEstimateWeeks weeks after the last record. Set the '
                      'real date for an exact projection.',
                  child: Text('estimate', style: sans(12, p.faint)),
                )
              else
                _TextAction(
                  label: 'Clear',
                  onTap: () => WebReportStore.instance.setTermEnd(null),
                ),
            ],
          ),
        ),
        _Labeled(
          label: 'Custom line',
          child: _Segmented(
            options: const ['Skip slots or days', 'Miss a number'],
            selected: _countMode ? 1 : 0,
            onSelect: (i) => setState(() => _countMode = i == 1),
          ),
        ),
      ],
    );

    final Widget custom;
    if (_countMode) {
      custom = Row(
        children: [
          Text('Miss', style: sans(12.5, p.faint)),
          const SizedBox(width: 6),
          Flexible(
            flex: 3,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: p.series1,
                  inactiveTrackColor: p.rule,
                  thumbColor: p.series1,
                  overlayColor: p.series1.withValues(alpha: 0.12),
                  trackHeight: 4,
                ),
                child: Slider(
                  value: pr.missCount.toDouble(),
                  max: math.max(1, pr.left).toDouble(),
                  divisions: math.max(1, pr.left),
                  label: '${pr.missCount}',
                  onChanged: pr.left == 0
                      ? null
                      : (v) => setState(() => _miss = v.round()),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${pr.missCount}',
                    style: sans(13, p.ink, weight: FontWeight.w600, tabular: true),
                  ),
                  TextSpan(text: ' of ${pr.left} lectures'),
                ],
              ),
              style: sans(13, p.muted),
            ),
          ),
        ],
      );
    } else {
      custom = Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text('Skip', style: sans(12.5, p.faint)),
          ),
          for (final e in pr.slots.entries)
            _Chip(
              label: e.value,
              selected: _minutes!.contains(e.key),
              onTap: () => setState(
                () => _minutes!.contains(e.key)
                    ? _minutes!.remove(e.key)
                    : _minutes!.add(e.key),
              ),
            ),
          if (pr.slots.isNotEmpty)
            Container(
              width: 1,
              height: 18,
              margin: const EdgeInsets.symmetric(horizontal: 6),
              color: p.rule,
            ),
          for (final w in pr.weekdays)
            _Chip(
              label: _weekdayShort[w - 1],
              selected: _days.contains(w),
              onTap: () => setState(
                () => _days.contains(w) ? _days.remove(w) : _days.add(w),
              ),
            ),
        ],
      );
    }

    final who = subject == null ? '' : '${subject.name} ';
    final weeks = math.max(1, end.difference(pr.from).inDays / 7);
    final tone = pr.maxMiss < 0
        ? WebTone.bad
        : (pr.pct >= target - 1e-9 ? WebTone.good : WebTone.warn);
    final insight = pr.left == 0
        ? 'No lectures are expected before ${DateFormat('d MMM').format(end)}. '
              'Pick a later end date.'
        : null;
    final sentence = insight != null
        ? TextSpan(text: insight)
        : pr.maxMiss >= 0
        ? TextSpan(
            children: [
              const TextSpan(text: 'You can miss up to '),
              TextSpan(
                text: '${pr.maxMiss} of the ${pr.left}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              TextSpan(
                text:
                    ' ${who}lectures left before '
                    '${DateFormat('d MMM').format(end)}, about '
                    '${(pr.maxMiss / weeks).toStringAsFixed(1)} a week, and '
                    'still finish at ${formatPercent(target)}.',
              ),
            ],
          )
        : TextSpan(
            text:
                'Even attending every ${who}lecture before '
                '${DateFormat('d MMM').format(end)} leaves '
                '${subject == null ? 'you' : subject.name} below '
                '${formatPercent(target)}.',
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TimetableCheck(report: r, projection: pr),
        const SizedBox(height: 18),
        toolbar,
        const SizedBox(height: 12),
        custom,
        const SizedBox(height: 6),
        Text(
          'What-if controls change this preview. Your term end date is saved.',
          style: sans(12, p.muted, height: 1.4),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WebToneIcon(tone: insight != null ? WebTone.neutral : tone),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(sentence, style: sans(14, p.ink, height: 1.5)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        WebProjectionLegend(projection: pr),
        const SizedBox(height: 8),
        if (pr.history.length > 1)
          Text(
            webNarrow(context)
                ? 'Tap two points on the So far line to compare dates.'
                : 'Drag across the So far line to compare dates. Tap to clear.',
            style: sans(12, p.muted, height: 1.4),
          ),
        const SizedBox(height: 8),
        SizedBox(
          height: 260,
          child: WebProjectionChart(projection: pr),
        ),
      ],
    );
  }
}

// ── Timetable check ─────────────────────────────────────────────────────────

/// Every line here is the weekly timetable repeated out to the term end, so
/// a wrong timetable means wrong numbers. Says so up front, with a way to fix
/// it, and names anything else the lines leave out.
class _TimetableCheck extends StatelessWidget {
  final WebReport report;
  final Projection projection;
  const _TimetableCheck({required this.report, required this.projection});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final pr = projection;
    final bold = const TextStyle(fontWeight: FontWeight.w600);
    final notes = <String>[
      if (pr.pending > 0)
        '${pr.pending} lecture${pr.pending == 1 ? ' is' : 's are'} still '
            'not updated on the portal and not counted. Mark '
            '${pr.pending == 1 ? 'it' : 'them'} in the Calendar for a truer '
            'picture.',
      if (pr.simulatedAhead > 0)
        '${pr.simulatedAhead} simulated lecture'
            '${pr.simulatedAhead == 1 ? ' keeps its' : 's keep their'} '
            'marked outcome in every line.',
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 16, 14),
      decoration: BoxDecoration(
        color: p.warnSoft,
        border: Border(left: BorderSide(color: p.warn, width: 3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WebToneIcon(tone: WebTone.warn),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: 'Check your timetable first. ', style: bold),
                      TextSpan(
                        text: report.hasCustomTimetable
                            ? 'These lines repeat the timetable you edited every '
                                  'week until term ends. '
                            : 'These lines repeat the timetable worked out from '
                                  'your report every week until term ends. If a '
                                  'lecture is missing, extra or at the wrong '
                                  'time, every number below will be off. ',
                      ),
                      const TextSpan(
                        text:
                            'Holidays and one-off changes aren\'t known, so '
                            'leave yourself some margin.',
                      ),
                    ],
                  ),
                  style: sans(13.5, p.ink, height: 1.5),
                ),
                for (final n in notes) ...[
                  const SizedBox(height: 6),
                  Text(n, style: sans(13, p.muted, height: 1.45)),
                ],
                const SizedBox(height: 8),
                WebLink(
                  label: report.hasCustomTimetable
                      ? 'Review timetable'
                      : 'Review and correct timetable',
                  size: 13.5,
                  onTap: () => context.go('/web/timetable'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Controls ────────────────────────────────────────────────────────────────

class _Labeled extends StatelessWidget {
  final String label;
  final Widget child;
  const _Labeled({required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(label, style: sans(13, p.muted)),
        child,
      ],
    );
  }
}

class _Dropdown extends StatelessWidget {
  final int value;
  final Map<int, String> items;
  final ValueChanged<int> onChanged;
  const _Dropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 10, right: 4),
      decoration: BoxDecoration(
        color: p.raised,
        border: Border.all(color: p.rule),
        borderRadius: BorderRadius.circular(6),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          isDense: true,
          focusColor: Colors.transparent,
          dropdownColor: p.raised,
          borderRadius: BorderRadius.circular(6),
          icon: Icon(Icons.expand_more, size: 18, color: p.muted),
          style: sans(13, p.ink),
          items: [
            for (final e in items.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}

class _OutlineButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const _OutlineButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Material(
      color: p.raised,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.rule),
        borderRadius: BorderRadius.circular(6),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          height: 32,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: sans(13, p.ink, tabular: true)),
                const SizedBox(width: 8),
                Icon(icon, size: 14, color: p.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _TextAction({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Text(
          label,
          style: sans(12.5, p.muted, decoration: TextDecoration.underline),
        ),
      ),
    );
  }
}

class _Segmented extends StatelessWidget {
  final List<String> options;
  final int selected;
  final ValueChanged<int> onSelect;
  const _Segmented({
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.sunken,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, o) in options.indexed)
            Semantics(
              button: true,
              selected: i == selected,
              child: Material(
                color: i == selected ? p.raised : Colors.transparent,
                shape: const StadiumBorder(),
                child: InkWell(
                  onTap: () => onSelect(i),
                  customBorder: const StadiumBorder(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    child: Text(
                      o,
                      style: sans(
                        13,
                        i == selected ? p.ink : p.muted,
                        weight: i == selected
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Semantics(
      button: true,
      toggled: selected,
      child: Material(
        color: selected ? p.ink : p.raised,
        shape: StadiumBorder(side: BorderSide(color: selected ? p.ink : p.rule)),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text(
              label,
              style: sans(12.5, selected ? p.paper : p.ink, tabular: true),
            ),
          ),
        ),
      ),
    );
  }
}

/// A filled circle with a tick or exclamation, coloured by [tone].
class WebToneIcon extends StatelessWidget {
  final WebTone tone;
  const WebToneIcon({super.key, required this.tone});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final (color, glyph) = switch (tone) {
      WebTone.good => (p.good, Icons.check),
      WebTone.warn => (p.warn, Icons.priority_high),
      WebTone.bad => (p.bad, Icons.priority_high),
      WebTone.neutral => (p.muted, Icons.info_outline),
    };
    return Container(
      width: 20,
      height: 20,
      margin: const EdgeInsets.only(top: 1),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Icon(glyph, size: 13, color: p.paper),
    );
  }
}

class _LegendKey extends StatelessWidget {
  final Color color;
  final String label;
  final bool dashed;
  const _LegendKey({
    required this.color,
    required this.label,
    this.dashed = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: const Size(16, 8),
          painter: _KeyPainter(color: color, dashed: dashed),
        ),
        const SizedBox(width: 6),
        Text(label, style: sans(12.5, p.muted)),
      ],
    );
  }
}

class _KeyPainter extends CustomPainter {
  final Color color;
  final bool dashed;
  _KeyPainter({required this.color, required this.dashed});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    if (!dashed) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      return;
    }
    canvas.drawLine(Offset(1, y), Offset(5, y), paint);
    canvas.drawLine(Offset(10, y), Offset(14, y), paint);
  }

  @override
  bool shouldRepaint(_KeyPainter old) =>
      old.color != color || old.dashed != dashed;
}

// ── Chart ───────────────────────────────────────────────────────────────────

List<Color> _projectionColors(WebPalette p) => [p.series1, p.series2, p.series3];

class WebProjectionLegend extends StatelessWidget {
  const WebProjectionLegend({super.key, required this.projection});

  final Projection projection;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final colors = _projectionColors(p);
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        _LegendKey(color: p.ink, label: 'So far'),
        for (final (i, line) in projection.lines.indexed)
          _LegendKey(color: colors[i], label: line.label, dashed: true),
      ],
    );
  }
}

class WebProjectionChart extends StatefulWidget {
  final Projection projection;
  const WebProjectionChart({super.key, required this.projection});

  @override
  State<WebProjectionChart> createState() => _ProjectionChartState();
}

class _Geometry {
  final Rect plot;
  final DateTime start;
  final DateTime end;
  final double lo;
  final double hi;

  _Geometry(this.plot, this.start, this.end, this.lo, this.hi);

  double x(DateTime d) {
    final span = end.difference(start).inMinutes;
    if (span <= 0) return plot.left;
    return plot.left + plot.width * d.difference(start).inMinutes / span;
  }

  double y(double pct) => plot.top + plot.height * (1 - (pct - lo) / (hi - lo));
}

typedef _HistoryRange = ({int first, int last});

class _ProjectionChartState extends State<WebProjectionChart> {
  DateTime? _hover;
  DateTime? _rangeStart;
  DateTime? _rangeEnd;
  bool _draggingHistory = false;
  Timer? _dismissTimer;

  @override
  void dispose() {
    _dismissTimer?.cancel();
    super.dispose();
  }

  void _scheduleDismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted && _hover != null) {
        setState(() => _hover = null);
      }
    });
  }

  void _cancelDismiss() {
    _dismissTimer?.cancel();
  }

  void _clearHover() {
    _dismissTimer?.cancel();
    if (_hover != null) setState(() => _hover = null);
  }

  _Geometry _geometry(Size size) {
    final pr = widget.projection;
    final narrow = size.width < 560;
    final plot = Rect.fromLTRB(
      42,
      18,
      size.width - (narrow ? 8 : 132),
      size.height - 26,
    );
    // Include early days so selected endpoints always have a visible dot.
    final values = [
      for (final h in pr.history) h.pct,
      for (final l in pr.lines)
        for (final pt in l.points) pt.pct,
      pr.target,
    ];
    final minV = values.reduce(math.min);
    final lo = (((minV - 2) / 5).floor() * 5.0).clamp(0.0, 95.0);
    return _Geometry(plot, pr.history.first.day, pr.end, lo, 100);
  }

  List<DateTime> _days() {
    final pr = widget.projection;
    return [
      for (final h in pr.history) h.day,
      for (final pt in pr.lines.first.points.skip(1)) pt.day,
    ];
  }

  DateTime _nearestDay(double x, _Geometry g, Iterable<DateTime> dates) {
    var best = dates.first;
    var bestD = double.infinity;
    for (final d in dates) {
      final dx = (g.x(d) - x).abs();
      if (dx < bestD) {
        bestD = dx;
        best = d;
      }
    }
    return best;
  }

  void _updateHover(double x, _Geometry g) {
    final best = _nearestDay(x, g, _days());
    if (best != _hover) setState(() => _hover = best);
  }

  _HistoryRange? _historyRange(List<ProjPoint> history) {
    if (_rangeStart == null || _rangeEnd == null) return null;
    final a = history.indexWhere((point) => point.day == _rangeStart);
    final b = history.indexWhere((point) => point.day == _rangeEnd);
    if (a < 0 || b < 0 || a == b) return null;
    return (first: math.min(a, b), last: math.max(a, b));
  }

  void _clearRange() => setState(() {
    _rangeStart = null;
    _rangeEnd = null;
  });

  void _tap(Offset local, _Geometry g, {required bool narrow}) {
    final history = widget.projection.history;
    final range = _historyRange(history);
    if (!narrow) {
      if (range != null) {
        _clearRange();
      } else {
        _updateHover(local.dx, g);
        _scheduleDismiss();
      }
      return;
    }

    if (!g.plot.inflate(6).contains(local)) {
      _clearRange();
      _clearHover();
      return;
    }
    if (history.length < 2 || local.dx > g.x(history.last.day) + 4) {
      _clearRange();
      _updateHover(local.dx, g);
      _scheduleDismiss();
      return;
    }

    _cancelDismiss();
    final day = _nearestDay(local.dx, g, history.map((point) => point.day));
    setState(() {
      _hover = null;
      if (day == _rangeStart || day == _rangeEnd) {
        _rangeStart = null;
        _rangeEnd = null;
      } else if (_rangeEnd == null &&
          history.any((point) => point.day == _rangeStart)) {
        _rangeEnd = day;
      } else {
        _rangeStart = day;
        _rangeEnd = null;
      }
    });
  }

  void _startDrag(Offset local, _Geometry g) {
    _cancelDismiss();
    final history = widget.projection.history;
    final lastX = g.x(history.last.day);
    _draggingHistory =
        history.length > 1 &&
        g.plot.inflate(6).contains(local) &&
        local.dx <= lastX + 2;
    if (!_draggingHistory) {
      if (_rangeStart != null) _clearRange();
      _updateHover(local.dx, g);
      return;
    }
    final start = _nearestDay(local.dx, g, history.map((point) => point.day));
    setState(() {
      _hover = null;
      _rangeStart = start;
      _rangeEnd = start;
    });
  }

  void _updateDrag(double x, _Geometry g) {
    if (!_draggingHistory) {
      _updateHover(x, g);
      return;
    }
    final end = _nearestDay(
      x,
      g,
      widget.projection.history.map((point) => point.day),
    );
    if (end != _rangeEnd) setState(() => _rangeEnd = end);
  }

  void _endDrag() {
    if (!_draggingHistory) {
      _scheduleDismiss();
    } else if (_rangeStart == _rangeEnd) {
      _clearRange();
    }
    _draggingHistory = false;
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final pr = widget.projection;
    final colors = _projectionColors(p);
    final narrow = webNarrow(context);
    return LayoutBuilder(
      builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        final g = _geometry(size);
        final range = _historyRange(pr.history);
        final anchor = range == null ? _rangeStart : null;
        final hover = range == null ? _hover : null;
        Positioned? tip;
        if (range != null) {
          final first = pr.history[range.first];
          final last = pr.history[range.last];
          tip = Positioned.fill(
            child: CustomSingleChildLayout(
              delegate: _HistoryRangeTipLayout(
                plot: g.plot,
                first: Offset(g.x(first.day), g.y(first.pct)),
                last: Offset(g.x(last.day), g.y(last.pct)),
              ),
              child: IgnorePointer(
                ignoring: narrow,
                child: GestureDetector(
                  onTap: _clearRange,
                  child: _HistoryRangeTip(first: first, last: last),
                ),
              ),
            ),
          );
        } else if (hover != null) {
          final rows = <(Color, String, double)>[];
          for (final h in pr.history) {
            if (h.day == hover) rows.add((p.ink, 'So far', h.pct));
          }
          if (hover.isAfter(pr.from)) {
            for (final (i, l) in pr.lines.indexed) {
              for (final pt in l.points) {
                if (pt.day == hover) rows.add((colors[i], l.short, pt.pct));
              }
            }
          }
          final w = math.min(size.width, 176.0);
          tip = Positioned(
            // Right of the crosshair, flipping left before it covers the end labels.
            left:
                (g.x(hover) + 12 + w <= g.plot.right
                        ? g.x(hover) + 12
                        : g.x(hover) - 12 - w)
                    .clamp(0.0, size.width - w),
            top: g.plot.top,
            width: w,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _clearHover,
              child: GlassTooltipSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      DateFormat('EEE d MMM').format(hover) +
                          (hover.isAfter(pr.from) ? ' · projected' : ''),
                      style: sans(11.5, p.muted),
                    ),
                    const SizedBox(height: 4),
                    for (final (color, label, v) in rows)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          children: [
                            Container(width: 8, height: 2, color: color),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(label, style: sans(12, p.muted)),
                            ),
                            Text(
                              '${v.toStringAsFixed(1)}%',
                              style: sans(
                                12.5,
                                p.ink,
                                weight: FontWeight.w600,
                                tabular: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }
        return MouseRegion(
          onHover: narrow
              ? null
              : (e) {
                  if (_draggingHistory || range != null) return;
                  _cancelDismiss();
                  _updateHover(e.localPosition.dx, g);
                },
          onExit: (_) => _clearHover(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: (d) => _tap(d.localPosition, g, narrow: narrow),
            onHorizontalDragStart: (d) => _startDrag(d.localPosition, g),
            onHorizontalDragUpdate: (d) => _updateDrag(d.localPosition.dx, g),
            onHorizontalDragEnd: (_) => _endDrag(),
            onHorizontalDragCancel: _endDrag,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _ProjectionPainter(
                      projection: pr,
                      geometry: g,
                      colors: colors,
                      palette: p,
                      hover: hover,
                      anchor: anchor,
                      range: range,
                      endLabels: size.width >= 560,
                    ),
                  ),
                ),
                Positioned.fill(child: GlassTooltipLayer(tip: tip)),
              ],
            ),
          ),
        );
      },
    );
  }
}

Color _rangeColor(WebPalette p, double change) {
  if (change.abs() < 1e-9) return p.muted;
  return change > 0 ? p.good : p.bad;
}

class _HistoryRangeTipLayout extends SingleChildLayoutDelegate {
  const _HistoryRangeTipLayout({
    required this.plot,
    required this.first,
    required this.last,
  });

  final Rect plot;
  final Offset first;
  final Offset last;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.min(constraints.maxWidth, 176.0));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const gap = 10.0;
    final maxX = math.max(0.0, size.width - childSize.width);
    final maxY = math.max(plot.top, plot.bottom - childSize.height);
    final center = ((first.dx + last.dx - childSize.width) / 2).clamp(
      0.0,
      maxX,
    );
    final after = last.dx + gap;
    final before = first.dx - gap - childSize.width;
    final xs = [
      if (after <= maxX) after,
      if (before >= 0) before,
      center,
      0.0,
      maxX,
    ];
    final ys = [
      plot.top,
      maxY,
      for (final point in [first, last]) ...[
        (point.dy - gap - childSize.height).clamp(plot.top, maxY),
        (point.dy + gap).clamp(plot.top, maxY),
      ],
    ];
    for (final x in xs) {
      for (final y in ys) {
        final rect = (Offset(x, y) & childSize).inflate(8);
        if (!rect.contains(first) && !rect.contains(last)) return Offset(x, y);
      }
    }
    return Offset(center, plot.top);
  }

  @override
  bool shouldRelayout(_HistoryRangeTipLayout oldDelegate) =>
      oldDelegate.plot != plot ||
      oldDelegate.first != first ||
      oldDelegate.last != last;
}

class _HistoryRangeTip extends StatelessWidget {
  const _HistoryRangeTip({required this.first, required this.last});

  final ProjPoint first;
  final ProjPoint last;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final change = last.pct - first.pct;
    final magnitude = change.abs();
    final amount = magnitude < 1e-9
        ? 'No change'
        : '${change > 0 ? '+' : '−'}${magnitude < .01 ? '<0.01' : NumberFormat('0.##').format(magnitude)}%';
    final date = DateFormat(
      first.day.year == last.day.year ? 'd MMM' : 'd MMM yyyy',
    );
    return GlassTooltipSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            amount,
            style: sans(15, _rangeColor(p, change), weight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '${date.format(first.day)} – ${date.format(last.day)}',
            style: sans(11.5, p.muted),
          ),
          Text(
            '${formatPercent(first.pct)} → ${formatPercent(last.pct)}',
            style: sans(12, p.ink, tabular: true),
          ),
        ],
      ),
    );
  }
}

class _ProjectionPainter extends CustomPainter {
  final Projection projection;
  final _Geometry geometry;
  final List<Color> colors;
  final WebPalette palette;
  final DateTime? hover;
  final DateTime? anchor;
  final _HistoryRange? range;
  final bool endLabels;

  _ProjectionPainter({
    required this.projection,
    required this.geometry,
    required this.colors,
    required this.palette,
    required this.hover,
    required this.anchor,
    required this.range,
    required this.endLabels,
  });

  TextPainter _tp(String s, Color c, {FontWeight w = FontWeight.w400}) =>
      TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontSize: 11,
            color: c,
            fontWeight: w,
            fontFamily: kSans,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();

  void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), paint);
      }
    }
  }

  Path _path(List<ProjPoint> pts) {
    final g = geometry;
    final path = Path()..moveTo(g.x(pts.first.day), g.y(pts.first.pct));
    for (final pt in pts.skip(1)) {
      path.lineTo(g.x(pt.day), g.y(pt.pct));
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final g = geometry;
    final p = palette;
    final pr = projection;
    final plot = g.plot;

    // The future, behind everything.
    final fx = g.x(pr.from);
    canvas.drawRect(
      Rect.fromLTRB(fx, plot.top, plot.right, plot.bottom),
      Paint()..color = p.sunken.withValues(alpha: 0.6),
    );

    final rulePaint = Paint()
      ..color = p.rule
      ..strokeWidth = 1;
    final step = g.hi - g.lo > 30 ? 10.0 : 5.0;
    canvas.drawLine(plot.bottomLeft, plot.bottomRight, rulePaint);
    for (var v = (g.lo / step).ceil() * step; v <= g.hi + 0.01; v += step) {
      canvas.drawLine(
        Offset(plot.left, g.y(v)),
        Offset(plot.right, g.y(v)),
        rulePaint,
      );
      final tp = _tp('${v.toStringAsFixed(0)}%', p.faint);
      tp.paint(
        canvas,
        Offset(plot.left - 10 - tp.width, g.y(v) - tp.height / 2),
      );
    }

    // Month starts along the bottom, then the term end at the far right.
    final endTp = _tp(DateFormat('d MMM').format(pr.end), p.muted);
    endTp.paint(canvas, Offset(plot.right - endTp.width, plot.bottom + 9));
    var m = DateTime(g.start.year, g.start.month + 1);
    var lastRight = -double.infinity;
    while (m.isBefore(pr.end)) {
      final tp = _tp(DateFormat('MMM').format(m), p.faint);
      final left = g.x(m) - tp.width / 2;
      if (left > lastRight + 12 &&
          left + tp.width < plot.right - endTp.width - 12) {
        tp.paint(canvas, Offset(left, plot.bottom + 9));
        lastRight = left + tp.width;
      }
      m = DateTime(m.year, m.month + 1);
    }

    // Target: dashed vermilion, as on the rest of the dashboard.
    if (pr.target >= g.lo && pr.target <= g.hi) {
      final ty = g.y(pr.target);
      _dashed(
        canvas,
        Path()
          ..moveTo(plot.left, ty)
          ..lineTo(plot.right, ty),
        Paint()
          ..color = p.bad
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      final tp = _tp(
        'target ${formatPercent(pr.target)}',
        p.bad,
        w: FontWeight.w600,
      );
      final box = Rect.fromLTWH(
        plot.left + 6,
        ty + 3,
        tp.width + 8,
        tp.height + 2,
      );
      canvas.drawRect(box, Paint()..color = p.paper);
      tp.paint(canvas, Offset(box.left + 4, box.top + 1));
    }

    // Where the records stop.
    canvas.drawLine(
      Offset(fx, plot.top - 8),
      Offset(fx, plot.bottom),
      Paint()
        ..color = p.ruleStrong
        ..strokeWidth = 1,
    );
    _tp('Last record', p.muted).paint(canvas, Offset(fx + 6, plot.top - 14));

    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(plot.left, plot.top - 2, size.width, plot.bottom),
    );
    final selected = range;
    List<ProjPoint>? interval;
    Color? intervalColor;
    if (selected != null) {
      interval = pr.history.sublist(selected.first, selected.last + 1);
      final left = g.x(interval.first.day);
      final right = g.x(interval.last.day);
      final color = _rangeColor(p, interval.last.pct - interval.first.pct);
      intervalColor = color;
      canvas.drawPath(
        _path(interval)
          ..lineTo(right, plot.bottom)
          ..lineTo(left, plot.bottom)
          ..close(),
        Paint()
          ..shader =
              LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  color.withValues(alpha: 0.32),
                  color.withValues(alpha: 0.03),
                ],
              ).createShader(
                Rect.fromLTRB(
                  left,
                  math.min(
                    plot.bottom - 1,
                    interval.map((pt) => g.y(pt.pct)).reduce(math.min),
                  ),
                  right,
                  plot.bottom,
                ),
              ),
      );
    }
    canvas.drawPath(
      _path(pr.history),
      Paint()
        ..color = p.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.75
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    for (final (i, l) in pr.lines.indexed) {
      if (l.points.length < 2) continue;
      _dashed(
        canvas,
        _path(l.points),
        Paint()
          ..color = colors[i]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
    }
    if (interval != null && intervalColor != null) {
      final guide = Paint()..color = intervalColor.withValues(alpha: .33);
      for (final point in [interval.first, interval.last]) {
        final x = g.x(point.day);
        canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), guide);
      }
      canvas.drawPath(
        _path(interval),
        Paint()
          ..color = intervalColor
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 2.5,
      );
    }
    canvas.restore();

    void dot(Offset o, Color c) {
      canvas.drawCircle(o, 6, Paint()..color = p.raised);
      canvas.drawCircle(o, 4, Paint()..color = c);
    }

    dot(Offset(fx, g.y(pr.pct)), p.ink);
    if (interval != null && intervalColor != null) {
      for (final point in [interval.first, interval.last]) {
        dot(Offset(g.x(point.day), g.y(point.pct)), intervalColor);
      }
    } else if (anchor != null) {
      for (final point in pr.history) {
        if (point.day != anchor) continue;
        final x = g.x(point.day);
        canvas.drawLine(
          Offset(x, plot.top),
          Offset(x, plot.bottom),
          Paint()..color = p.accent.withValues(alpha: 0.35),
        );
        dot(Offset(x, g.y(point.pct)), p.accent);
        break;
      }
    }

    // End labels; when they crowd, push apart and draw a short leader.
    if (endLabels && pr.left > 0) {
      final ends = [
        for (final (i, l) in pr.lines.indexed)
          (i: i, line: l, y0: g.y(l.finalPct)),
      ]..sort((a, b) => a.y0.compareTo(b.y0));
      final ys = <double>[];
      for (final e in ends) {
        ys.add(ys.isEmpty ? e.y0 : math.max(e.y0, ys.last + 16));
      }
      final ex = g.x(pr.end);
      for (final (k, e) in ends.indexed) {
        dot(Offset(ex, e.y0), colors[e.i]);
        if ((ys[k] - e.y0).abs() > 2) {
          canvas.drawLine(
            Offset(ex + 6, e.y0),
            Offset(ex + 12, ys[k]),
            Paint()
              ..color = p.ruleStrong
              ..strokeWidth = 1,
          );
        }
        final v = _tp(
          '${e.line.finalPct.toStringAsFixed(1)}%',
          p.ink,
          w: FontWeight.w600,
        );
        final name = _tp(e.line.short, p.muted);
        v.paint(canvas, Offset(ex + 14, ys[k] - v.height / 2));
        name.paint(
          canvas,
          Offset(ex + 14 + v.width + 5, ys[k] - name.height / 2),
        );
      }
    }

    final h = hover;
    if (h != null) {
      canvas.drawLine(
        Offset(g.x(h), plot.top),
        Offset(g.x(h), plot.bottom),
        Paint()
          ..color = p.faint
          ..strokeWidth = 1,
      );
      for (final pt in pr.history) {
        if (pt.day == h) dot(Offset(g.x(h), g.y(pt.pct)), p.ink);
      }
      if (h.isAfter(pr.from)) {
        for (final (i, l) in pr.lines.indexed) {
          for (final pt in l.points) {
            if (pt.day == h) dot(Offset(g.x(h), g.y(pt.pct)), colors[i]);
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ProjectionPainter old) =>
      old.projection != projection ||
      old.hover != hover ||
      old.anchor != anchor ||
      old.range != range ||
      old.palette.dark != palette.dark ||
      old.geometry.plot != geometry.plot ||
      old.endLabels != endLabels;
}
