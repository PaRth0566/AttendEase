import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../services/web_report_store.dart';
import '../../utils/attendance_absence.dart';
import '../../utils/attendance_projection.dart';
import '../../widgets/attendance_absence_controls.dart';
import 'web_history_chart.dart';
import 'web_ui.dart';

export '../../utils/attendance_projection.dart';
export 'web_history_chart.dart' show ProjPoint;

const _weekdayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The last day of term for projections, and whether it is only an estimate.
(DateTime, bool) termEndFor(WebReport r) {
  final last = r.lastRecordedDay ?? DateTime.now();
  final saved = r.termEndDay;
  if (saved != null) return (saved, false);
  return (last.add(const Duration(days: kTermEstimateWeeks * 7)), true);
}

Future<void> pickWebForecastTermEnd(
  BuildContext context,
  WebReport report,
) async {
  final lastRecord = report.lastRecordedDay;
  if (lastRecord == null) return;
  final first = report.lectures
      .where((lecture) => !lecture.simulated)
      .map((lecture) => lecture.day)
      .whereType<DateTime>()
      .fold(lastRecord, (first, day) => day.isBefore(first) ? day : first);
  final limit = lastRecord.add(const Duration(days: 365));
  final (end, _) = termEndFor(report);
  final picked = await showDatePicker(
    context: context,
    initialDate: end.isBefore(first)
        ? first
        : end.isAfter(limit)
        ? limit
        : end,
    firstDate: first,
    lastDate: limit,
    helpText: 'Tentative last day of term',
  );
  if (picked != null && context.mounted) {
    await finishWebReportEdit(
      context,
      WebReportStore.instance.setTermEnd(picked),
    );
  }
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
  ForecastAbsenceMode _mode = ForecastAbsenceMode.recurring;
  final _absencePlans = <ForecastAbsenceMode, AbsencePlan?>{};
  Set<int>? _minutes;
  bool _usingDefaultSlot = true;
  final Set<int> _days = {};
  int? _miss;
  (WebReport, double?, DateTime, DateTime)? _projectionInputs;
  Projection? _projection;

  void _updateProjection(VoidCallback update) => setState(() {
    update();
    _projectionInputs = null;
  });

  @override
  void didUpdateWidget(WebProjection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.report.uploadedAt != oldWidget.report.uploadedAt) {
      _absencePlans.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = widget.report;
    final subjects = r.subjects.where((s) => s.id != null).toList();
    if (_subject != null && !subjects.any((s) => s.id == _subject)) {
      _subject = null;
    }
    final subject = _subject == null
        ? null
        : subjects.firstWhere((s) => s.id == _subject);
    final target = subject == null
        ? widget.overallTarget
        : r.isJunior
        ? null
        : subject.requiredPercent;
    final scopePicker = _Labeled(
      label: 'Show',
      child: _Dropdown(
        value: _subject ?? -1,
        items: {-1: 'Overall', for (final s in subjects) s.id!: s.name},
        onChanged: (v) => _updateProjection(() {
          _subject = v == -1 ? null : v;
          _miss = null;
        }),
      ),
    );

    // The term end: saved, or a plain estimate until the user sets one.
    final (end, estimated) = termEndFor(r);
    final now = DateTime.now();
    final firstAbsence = firstPlannableAbsence(r.lastRecordedDay ?? now, now);
    final plan = _mode.usesDates && !estimated
        ? _absencePlans[_mode]?.within(firstAbsence, end)
        : null;

    Projection? buildProjection() => Projection.build(
      report: r,
      target: target,
      end: end,
      subjectId: _subject,
      custom: CustomScenario(
        countMode: _mode == ForecastAbsenceMode.count,
        absence: _mode.usesDates
            ? plan ?? AbsencePlan.specific(const [])
            : null,
        skipMinutes: _minutes ?? const {},
        skipWeekdays: _days,
        missCount: _miss,
      ),
    );
    final inputs = (r, target, end, firstAbsence);
    if (_projectionInputs != inputs) {
      var next = buildProjection();
      final firstSlot = next?.slots.keys.firstOrNull;
      // Follow the earliest slot until the user picks their own times.
      if (next != null &&
          _usingDefaultSlot &&
          firstSlot != _minutes?.firstOrNull) {
        _minutes = {?firstSlot};
        next = buildProjection();
      }
      _projection = next;
      _projectionInputs = inputs;
    }
    final proj = _projection;
    if (proj == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (subjects.isNotEmpty) ...[scopePicker, const SizedBox(height: 16)],
          Text(
            subject == null
                ? 'The projection appears once the report has recorded attendance.'
                : 'There is no recorded attendance for ${subject.name} yet.',
            style: sans(14, p.muted),
          ),
        ],
      );
    }
    final pr = proj;

    final narrow = webNarrow(context);
    final toolbar = Wrap(
      spacing: 20,
      runSpacing: narrow ? 14 : 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (subjects.isNotEmpty) scopePicker,
        _Labeled(
          label: 'What if I miss lectures?',
          child: _Segmented(
            options: const [
              'Skip slots or days',
              'Miss a number',
              'Specific dates',
              'Date range',
            ],
            selected: _mode.index,
            onSelect: (i) =>
                _updateProjection(() => _mode = ForecastAbsenceMode.values[i]),
          ),
        ),
      ],
    );

    final Widget custom;
    if (_mode.usesDates) {
      custom = AttendanceAbsencePicker(
        rangeMode: _mode == ForecastAbsenceMode.range,
        first: firstAbsence,
        end: r.termEndDay,
        plan: plan,
        onChanged: (next) =>
            _updateProjection(() => _absencePlans[_mode] = next),
      );
    } else if (_mode == ForecastAbsenceMode.count) {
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
                      : (v) => _updateProjection(() => _miss = v.round()),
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
                    style: sans(
                      13,
                      p.ink,
                      weight: FontWeight.w600,
                      tabular: true,
                    ),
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
      final timeBands = <String, List<MapEntry<int, String>>>{};
      for (final slot in pr.slots.entries) {
        final band = switch (slot.key) {
          < 600 => 'Before 10 AM',
          < 720 => '10 AM to noon',
          < 1020 => 'Afternoon',
          _ => 'Evening',
        };
        timeBands.putIfAbsent(band, () => []).add(slot);
      }
      final groups = narrow && pr.slots.length > 6 && timeBands.length > 1
          ? timeBands
          : {'': pr.slots.entries.toList()};
      custom = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pr.slots.isNotEmpty) ...[
            Text(
              'Skip times',
              style: sans(13, p.muted, weight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            for (final group in groups.entries) ...[
              if (group.key.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4),
                  child: Text(group.key, style: sans(12, p.muted)),
                ),
              WebControlGrid(
                minItemWidth: 82,
                maxColumns: 9,
                children: [
                  for (final e in group.value)
                    WebChoiceChip(
                      label: e.value,
                      selected: _minutes!.contains(e.key),
                      onSelected: (selected) => _updateProjection(() {
                        _usingDefaultSlot = false;
                        if (selected) {
                          _minutes!.add(e.key);
                        } else {
                          _minutes!.remove(e.key);
                        }
                      }),
                    ),
                ],
              ),
            ],
          ],
          if (pr.weekdays.isNotEmpty) ...[
            if (pr.slots.isNotEmpty) const SizedBox(height: 12),
            Text(
              'Skip days',
              style: sans(13, p.muted, weight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            WebControlGrid(
              minItemWidth: 44,
              children: [
                for (final w in pr.weekdays)
                  WebChoiceChip(
                    label: _weekdayShort[w - 1],
                    selected: _days.contains(w),
                    onSelected: (selected) => _updateProjection(() {
                      if (selected) {
                        _days.add(w);
                      } else {
                        _days.remove(w);
                      }
                    }),
                  ),
              ],
            ),
          ],
        ],
      );
    }

    final who = subject == null ? '' : '${subject.name} ';
    final weeks = math.max(1, end.difference(pr.from).inDays / 7);
    final maxMiss = pr.maxMiss;
    final tone = target == null || maxMiss == null
        ? WebTone.neutral
        : maxMiss < 0
        ? WebTone.bad
        : (pr.pct >= target - 1e-9 ? WebTone.good : WebTone.warn);
    final insight = pr.left == 0
        ? 'No lectures are expected before ${DateFormat('d MMM').format(end)}. '
              'Pick a later end date.'
        : null;
    final sentence = insight != null
        ? TextSpan(text: insight)
        : target == null || maxMiss == null
        ? TextSpan(
            text:
                '${pr.left} ${who}lectures left to plan. The '
                '${formatPercent(widget.overallTarget)} Junior College target '
                'applies to overall attendance.',
          )
        : maxMiss >= 0
        ? TextSpan(
            children: [
              const TextSpan(text: 'You can miss up to '),
              TextSpan(
                text: '$maxMiss of the ${pr.left}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              TextSpan(
                text:
                    ' ${who}lectures left before '
                    '${DateFormat('d MMM').format(end)}, about '
                    '${(maxMiss / weeks).toStringAsFixed(1)} a week, and '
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
        ForecastTermEndNotice(
          confirmedEnd: r.termEndDay,
          estimatedEnd: estimated ? end : null,
          onPick: () => pickWebForecastTermEnd(context, r),
          onReset: estimated
              ? null
              : () => finishWebReportEdit(
                  context,
                  WebReportStore.instance.setTermEnd(null),
                ),
        ),
        const SizedBox(height: 12),
        _TimetableCheck(report: r, projection: pr),
        const SizedBox(height: 18),
        toolbar,
        const SizedBox(height: 16),
        custom,
        const SizedBox(height: 10),
        Text(
          'What-if controls change this preview. Your term end date is saved.',
          style: sans(12, p.muted, height: 1.4),
        ),
        const SizedBox(height: 16),
        if (!_mode.usesDates || insight != null)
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
            narrow
                ? 'Hold two fingers on So far to compare dates. Tap the chart to clear.'
                : 'Drag across So far to compare dates. Click to clear.',
            style: sans(12, p.muted, height: 1.4),
          ),
        const SizedBox(height: 8),
        SizedBox(height: 260, child: WebProjectionChart(projection: pr)),
        if (plan != null) ...[
          const SizedBox(height: 16),
          WebPanel(
            padding: EdgeInsets.all(narrow ? 14 : 18),
            child: AttendanceAbsenceSummary(
              summary: AbsenceImpactSummary.build(
                report: r,
                end: end,
                plan: plan,
                overallTarget: widget.overallTarget,
                subjects: subjects,
                overallOnlyTarget: r.isJunior,
              ),
            ),
          ),
        ],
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
  const _TimetableCheck({
    required this.report,
    required this.projection,
  });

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
    final caption = Text(label, style: sans(13, p.muted));
    if (webNarrow(context)) {
      return SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [caption, const SizedBox(height: 6), child],
        ),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [caption, child],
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
      constraints: const BoxConstraints(minHeight: 36, maxWidth: 260),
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
          isExpanded: true,
          focusColor: Colors.transparent,
          dropdownColor: p.raised,
          borderRadius: BorderRadius.circular(6),
          icon: Icon(Icons.expand_more, size: 18, color: p.muted),
          style: sans(13, p.ink),
          items: [
            for (final e in items.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(
                  e.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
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

  /// The width of every option side by side on one line. Labels are measured
  /// in the selected weight, so choosing another one never changes the layout.
  double _rowWidth(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(
      sans(13, Colors.black, weight: FontWeight.w600),
    );
    final labels = options.fold(0.0, (width, label) {
      return width +
          TextPainter.computeWidth(
            text: TextSpan(text: label, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          ).ceilToDouble();
    });
    // Each option's side padding, the gaps between them, and the outer padding.
    return labels + options.length * 24 + (options.length - 1) * 2 + 6;
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < _rowWidth(context);
        final segments = [
          for (final (i, label) in options.indexed)
            Semantics(
              button: true,
              selected: i == selected,
              child: Material(
                color: i == selected ? p.raised : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onSelect(i),
                  child: Container(
                    constraints: BoxConstraints(minHeight: compact ? 44 : 36),
                    alignment: Alignment.center,
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 3 : 12,
                      vertical: 5,
                    ),
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: sans(
                        compact ? 12 : 13,
                        i == selected ? p.ink : p.muted,
                        weight: i == selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ];
        final row = Row(
          mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 2,
          children: compact
              ? [for (final segment in segments) Expanded(child: segment)]
              : segments,
        );
        return DecoratedBox(
          decoration: BoxDecoration(
            color: p.sunken,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: IntrinsicHeight(child: row),
          ),
        );
      },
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
        Flexible(child: Text(label, style: sans(12.5, p.muted))),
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

class WebProjectionChart extends StatelessWidget {
  final Projection projection;
  const WebProjectionChart({super.key, required this.projection});

  AttendanceChartGeometry _geometry(Size size) {
    final pr = projection;
    final narrow = size.width < 560;
    final plot = Rect.fromLTRB(
      42,
      18,
      size.width - (narrow ? 8 : 132),
      size.height - 26,
    );
    final values = [
      for (final h in pr.history) h.pct,
      for (final l in pr.lines)
        for (final pt in l.points) pt.pct,
      ?pr.target,
    ];
    final minV = values.reduce(math.min);
    final lo = (((minV - 2) / 5).floor() * 5.0).clamp(0.0, 95.0);
    final chartEnd = pr.end.isBefore(pr.from) ? pr.from : pr.end;
    return AttendanceChartGeometry(plot, pr.history.first.day, chartEnd, lo, 100);
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final pr = projection;
    final colors = _projectionColors(p);
    return LayoutBuilder(
      builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        final g = _geometry(size);
        return WebHistoryChart(
          history: pr.history,
          geometry: g,
          projectedDays: pr.lines.first.points
              .skip(1)
              .map((point) => point.day),
          chart: (hover, range) => _ProjectionPainter(
            projection: pr,
            geometry: g,
            colors: colors,
            palette: p,
            hover: hover,
            range: range,
            endLabels: size.width >= 560,
          ),
          hoverTip: (hover, dismiss) {
            final rows = <(Color, String, double)>[
              for (final h in pr.history)
                if (h.day == hover) (p.ink, 'So far', h.pct),
              if (hover.isAfter(pr.from))
                for (final (i, line) in pr.lines.indexed)
                  for (final pt in line.points)
                    if (pt.day == hover) (colors[i], line.short, pt.pct),
            ];
            final w = math.min(size.width, 176.0);
            return Positioned(
              left:
                  (g.x(hover) + 12 + w <= g.plot.right
                          ? g.x(hover) + 12
                          : g.x(hover) - 12 - w)
                      .clamp(0.0, size.width - w),
              top: g.plot.top,
              width: w,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: dismiss,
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
          },
        );
      },
    );
  }
}

class _ProjectionPainter extends CustomPainter {
  final Projection projection;
  final AttendanceChartGeometry geometry;
  final List<Color> colors;
  final WebPalette palette;
  final DateTime? hover;
  final HistoryRange? range;
  final bool endLabels;

  _ProjectionPainter({
    required this.projection,
    required this.geometry,
    required this.colors,
    required this.palette,
    required this.hover,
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
    final target = pr.target;
    if (target != null && target >= g.lo && target <= g.hi) {
      final ty = g.y(target);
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
        'target ${formatPercent(target)}',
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
    final lastRecord = _tp('Last record', p.muted);
    lastRecord.paint(
      canvas,
      Offset(math.min(fx + 6, plot.right - lastRecord.width), plot.top - 14),
    );

    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(plot.left, plot.top - 2, size.width, plot.bottom),
    );
    final highlight = HistoryRangeHighlight(
      history: pr.history,
      range: range,
      geometry: g,
      palette: p,
    );
    highlight.paintFill(canvas);
    canvas.drawPath(
      g.line(pr.history),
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
        g.line(l.points),
        Paint()
          ..color = colors[i]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
    }
    highlight.paintStroke(canvas);
    canvas.restore();

    void dot(Offset o, Color c) {
      canvas.drawCircle(o, 6, Paint()..color = p.raised);
      canvas.drawCircle(o, 4, Paint()..color = c);
    }

    dot(Offset(fx, g.y(pr.pct)), p.ink);
    highlight.paintMarkers(canvas);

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
      old.range != range ||
      old.palette != palette ||
      old.geometry.plot != geometry.plot ||
      old.endLabels != endLabels;
}
