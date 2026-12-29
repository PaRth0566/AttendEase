import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../services/web_report_store.dart';
import '../../utils/attendance_absence.dart';
import '../../widgets/attendance_absence_controls.dart';
import '../../widgets/day_picker.dart';
import 'web_projection.dart' show pickWebForecastTermEnd;
import 'web_ui.dart';

typedef AttendanceImpact = ({
  String label,
  int attended,
  int total,
  double target,
});

typedef DayPlan = ({
  AttendanceImpact overall,
  List<AttendanceImpact> subjects,
  List<WebLecture> slots,
  int missed,
});

/// Start from recorded attendance and simulations before the planned date.
DayPlan evaluateDayPlan(
  WebReport report,
  DateTime day,
  Set<String> missedKeys,
) {
  final date = DateUtils.dateOnly(day);
  final slots = report.canSimulate(date)
      ? report.expectedOn(date)
      : <WebLecture>[];
  final counts = <int, ({int attended, int total})>{};

  void count(WebLecture lecture, bool present) {
    final previous = counts[lecture.subjectId] ?? (attended: 0, total: 0);
    counts[lecture.subjectId] = (
      attended: previous.attended + (present ? 1 : 0),
      total: previous.total + 1,
    );
  }

  for (final lecture in report.lectures) {
    if (lecture.simulated && !(lecture.day?.isBefore(date) ?? false)) continue;
    if (lecture.status == 'P' || lecture.status == 'A') {
      count(lecture, lecture.status == 'P');
    }
  }

  var missed = 0;
  for (final slot in slots) {
    final skip = missedKeys.contains(slot.key);
    if (skip) missed++;
    count(slot, !skip);
  }

  final scheduled = slots.map((slot) => slot.subjectId).toSet();
  final subjects = <AttendanceImpact>[];
  if (!report.isJunior) {
    for (final subject in report.subjects) {
      final stat = counts[subject.id];
      if (stat == null) continue;
      final impacted = (
        label: subject.name,
        attended: stat.attended,
        total: stat.total,
        target: subject.requiredPercent,
      );
      if (scheduled.contains(subject.id) || _belowTarget(impacted)) {
        subjects.add(impacted);
      }
    }
    subjects.sort(
      (a, b) => _distanceFromTarget(a).compareTo(_distanceFromTarget(b)),
    );
  }

  return (
    overall: (
      label: 'Overall',
      attended: counts.values.fold(0, (sum, c) => sum + c.attended),
      total: counts.values.fold(0, (sum, c) => sum + c.total),
      target: report.effectiveOverallTarget,
    ),
    subjects: subjects,
    slots: slots,
    missed: missed,
  );
}

double _distanceFromTarget(AttendanceImpact impact) =>
    percentOf(impact.attended, impact.total) - impact.target;

bool _belowTarget(AttendanceImpact impact) =>
    impact.total > 0 && _distanceFromTarget(impact) < -1e-9;

bool _atLimit(AttendanceImpact impact) =>
    impact.total > 0 &&
    impact.target > 0 &&
    marginLectures(impact.attended, impact.total, impact.target) == 0;

class WebDayPlanner extends StatefulWidget {
  final WebReport report;

  const WebDayPlanner({super.key, required this.report});

  @override
  State<WebDayPlanner> createState() => _WebDayPlannerState();
}

class _WebDayPlannerState extends State<WebDayPlanner> {
  DateTime? _selected;
  Set<String>? _missed;
  bool _saving = false;
  ForecastAbsenceMode? _mode;
  final _absencePlans = <ForecastAbsenceMode, AbsencePlan?>{};

  @override
  void didUpdateWidget(WebDayPlanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.report.uploadedAt != oldWidget.report.uploadedAt) {
      _selected = null;
      _missed = null;
      _absencePlans.clear();
    }
  }

  void _select(DateTime date) => setState(() {
    _selected = date;
    _missed = null;
  });

  Future<void> _save(Future<bool> operation) async {
    setState(() => _saving = true);
    final saved = await operation;
    if (!mounted) return;
    setState(() => _saving = false);
    showWebToast(
      context,
      saved
          ? 'Plan saved to Calendar.'
          : 'Could not save this plan in the browser.',
    );
  }

  Future<void> _pick(DateTime first, DateTime last, DateTime current) async {
    final date = await pickDay(
      context: context,
      initialDate: current,
      firstDate: first,
      lastDate: last,
    );
    if (mounted && date != null) _select(date);
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final p = WebPalette.of(context);
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final recorded = report.lastRecordedDay;
    final afterReport = recorded == null
        ? tomorrow
        : DateTime(recorded.year, recorded.month, recorded.day + 1);
    final first = afterReport.isAfter(tomorrow) ? afterReport : tomorrow;
    final last =
        report.termEndDay ?? DateTime(first.year, first.month, first.day + 41);

    if (last.isBefore(first)) {
      return WebSection(
        title: 'Plan a day off',
        note: 'Your term end is before the next date available to plan.',
        child: ForecastTermEndNotice(
          confirmedEnd: report.termEndDay,
          onPick: () => pickWebForecastTermEnd(context, report),
        ),
      );
    }

    final recentEnd = DateTime(first.year, first.month, first.day + 13);
    final days = report
        .expectedBetween(
          DateTime(first.year, first.month, first.day - 1),
          recentEnd.isBefore(last) ? recentEnd : last,
        )
        .map((slot) => slot.day!)
        .toSet()
        .take(4)
        .toList();
    final current = _selected;
    final date =
        current != null && !current.isBefore(first) && !current.isAfter(last)
        ? current
        : days.firstOrNull ?? first;
    final dateKey = DateFormat('yyyy-MM-dd').format(date);
    final missed =
        (date == current ? _missed : null) ??
        {
          for (final lecture in report.lectures)
            if (lecture.simulated &&
                lecture.status == 'A' &&
                lecture.baseDate == dateKey)
              lecture.key,
        };
    final plan = evaluateDayPlan(report, date, missed);
    final narrow = webNarrow(context);

    return WebSection(
      title: 'Plan a day off',
      note: 'Plan individual lectures or full days away.',
      child: WebPanel(
        padding: EdgeInsets.all(narrow ? 15 : 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, bounds) {
                // Balance all three labels across two lines together on phones.
                final compact =
                    bounds.maxWidth <
                    3 * MediaQuery.textScalerOf(context).scale(112) + 16;
                return GlassFlow(
                  child: WebControlGrid(
                    minItemWidth: 108,
                    singleRow: true,
                    children: [
                      for (final (mode, label) in const [
                        (null, 'One day'),
                        (ForecastAbsenceMode.specific, 'Specific dates'),
                        (ForecastAbsenceMode.range, 'Date range'),
                      ])
                        WebChoiceChip(
                          label: compact
                              ? label.replaceFirst(' ', '\n')
                              : label,
                          selected: _mode == mode,
                          compactLabel: compact,
                          onSelected: (_) => setState(() => _mode = mode),
                        ),
                    ],
                  ),
                );
              },
            ),
            SizedBox(height: _mode == null ? 8 : 16),
            GlassReveal(
              id: _mode,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_mode != null)
                    _buildAbsencePlan(context, report, first)
                  else ...[
                    GlassFlow(
                      child: WebControlGrid(
                        minItemWidth: 108,
                        maxColumns: 5,
                        children: [
                          for (final day in days)
                            WebChoiceChip(
                              label: DateFormat('EEE d MMM').format(day),
                              selected: day == date,
                              onSelected: (_) {
                                if (date != day) _select(day);
                              },
                            ),
                          OutlinedButton(
                            onPressed: () => _pick(first, last, date),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: p.accent,
                              backgroundColor: p.glass,
                              side: BorderSide(color: p.ruleStrong),
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              minimumSize: const Size(0, 46),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.standard,
                              textStyle: sans(
                                13,
                                p.accent,
                                weight: FontWeight.w600,
                              ),
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              spacing: 5,
                              children: [
                                Icon(Icons.calendar_month_outlined, size: 15),
                                Flexible(
                                  child: Text(
                                    'Pick a date',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      DateFormat('EEEE, d MMMM').format(date),
                      style: sans(14, p.muted, weight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    if (plan.slots.isEmpty) ...[
                      Text(
                        'No lectures are scheduled for this day.',
                        style: sans(14, p.ink),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: WebLink(
                          label: 'Review timetable',
                          onTap: () => context.go('/web/timetable'),
                        ),
                      ),
                    ] else ...[
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final controls = Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final slot in plan.slots)
                                CheckboxListTile(
                                  dense: true,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  contentPadding: EdgeInsets.zero,
                                  activeColor: p.accent,
                                  checkColor: p.onAccent,
                                  value: missed.contains(slot.key),
                                  title: Text.rich(
                                    TextSpan(
                                      text: report.subjectName(slot.subjectId),
                                      children: [
                                        if (slot.time.isNotEmpty)
                                          TextSpan(
                                            text: '\n${shortTime(slot.time)}',
                                            style: sans(12, p.muted),
                                          ),
                                      ],
                                    ),
                                    style: sans(
                                      14,
                                      p.ink,
                                      weight: FontWeight.w500,
                                    ),
                                  ),
                                  onChanged: (skip) => setState(() {
                                    final next = {...missed};
                                    if (skip == true) {
                                      next.add(slot.key);
                                    } else {
                                      next.remove(slot.key);
                                    }
                                    _selected = date;
                                    _missed = next;
                                  }),
                                ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Flexible(
                                    flex: 5,
                                    fit: narrow ? FlexFit.tight : FlexFit.loose,
                                    child: WebButton.secondary(
                                      compact: true,
                                      label: plan.missed == plan.slots.length
                                          ? 'Attend all'
                                          : 'Miss all',
                                      onPressed: () => setState(() {
                                        _selected = date;
                                        _missed =
                                            plan.missed == plan.slots.length
                                            ? <String>{}
                                            : {
                                                for (final slot in plan.slots)
                                                  slot.key,
                                              };
                                      }),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    flex: 7,
                                    fit: narrow ? FlexFit.tight : FlexFit.loose,
                                    child: WebButton(
                                      compact: true,
                                      label: _saving
                                          ? 'Saving…'
                                          : 'Save to Calendar',
                                      onPressed: _saving
                                          ? null
                                          : () => _save(
                                              WebReportStore.instance
                                                  .saveDayPlan(date, missed),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          );
                          final results = _PlanResults(plan: plan);
                          if (constraints.maxWidth < 610) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                controls,
                                const SizedBox(height: 18),
                                results,
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: controls),
                              const SizedBox(width: 24),
                              Expanded(child: results),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Unchecked lectures count as attended. Save to Calendar to keep '
                        'this simulation and replace any saved marks for this date.',
                        style: sans(12, p.muted, height: 1.5),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAbsencePlan(
    BuildContext context,
    WebReport report,
    DateTime first,
  ) {
    final mode = _mode!;
    final end = report.termEndDay;
    final plan = end == null ? null : _absencePlans[mode]?.within(first, end);
    final summary = end == null || plan == null
        ? null
        : AbsenceImpactSummary.build(
            report: report,
            end: end,
            plan: plan,
            overallTarget: report.effectiveOverallTarget,
            subjects: report.subjects,
            overallOnlyTarget: report.isJunior,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        if (end == null)
          ForecastTermEndNotice(
            confirmedEnd: null,
            onPick: () => pickWebForecastTermEnd(context, report),
          ),
        AttendanceAbsencePicker(
          rangeMode: mode == ForecastAbsenceMode.range,
          first: first,
          end: end,
          plan: plan,
          onChanged: (next) => setState(() => _absencePlans[mode] = next),
        ),
        if (summary != null && plan != null) ...[
          AttendanceAbsenceSummary(summary: summary),
          if (summary.overall.missed > 0) ...[
            WebButton(
              compact: true,
              label: _saving ? 'Saving…' : 'Save to Calendar',
              onPressed: _saving
                  ? null
                  : () => _save(
                      WebReportStore.instance.saveAbsencePlan(
                        plan,
                        uploadedAt: report.uploadedAt,
                      ),
                    ),
            ),
            Text(
              'Saving replaces any simulated marks on the selected class dates.',
              style: sans(12, WebPalette.of(context).muted),
            ),
          ],
        ],
      ],
    );
  }
}

class _PlanResults extends StatelessWidget {
  final DayPlan plan;

  const _PlanResults({required this.plan});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final impacts = [plan.overall, ...plan.subjects];
    final below = impacts.any(_belowTarget);
    final atLimit = impacts.any(_atLimit);
    final tone = below ? WebTone.bad : (atLimit ? WebTone.warn : WebTone.good);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.sunken,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.rule),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                below
                    ? 'Below a target'
                    : (atLimit ? 'No room for another absence' : 'Targets met'),
                style: display(18, p.tone(tone), weight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              '${plan.missed} of ${plan.slots.length} lectures missed',
              style: sans(13, p.muted),
            ),
            const SizedBox(height: 10),
            for (final impact in impacts) ...[
              const Hairline(),
              _ImpactLine(impact: impact),
            ],
          ],
        ),
      ),
    );
  }
}

class _ImpactLine extends StatelessWidget {
  final AttendanceImpact impact;
  const _ImpactLine({required this.impact});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final percent = percentOf(impact.attended, impact.total);
    final margin = marginLectures(impact.attended, impact.total, impact.target);
    final tone = toneFor(percent, impact.target, hasData: impact.total > 0);
    final note = impact.target <= 0
        ? 'No minimum attendance set'
        : switch (margin) {
            null => 'A 100% target can no longer be reached.',
            < 0 =>
              'Attend ${-margin} more to reach ${formatPercent(impact.target)}',
            0 => 'No more absences at ${formatPercent(impact.target)}',
            _ => 'Can miss $margin more at ${formatPercent(impact.target)}',
          };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  impact.label,
                  style: sans(13, p.ink, weight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(note, style: sans(12, p.muted, height: 1.35)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            formatPercent(percent),
            style: sans(
              14,
              p.tone(tone),
              weight: FontWeight.w700,
              tabular: true,
            ),
          ),
        ],
      ),
    );
  }
}
