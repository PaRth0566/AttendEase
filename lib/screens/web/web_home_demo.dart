import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/subject.dart';
import '../../services/web_report_store.dart';
import 'web_day_planner.dart';
import 'web_insights.dart';
import 'web_lecture_budget.dart';
import 'web_projection.dart';
import 'web_ui.dart';

final _first = DateTime(2026, 2, 2);
final _monday = DateTime(2026, 3, 9);
final _end = DateTime(2026, 3, 27);
final _date = DateFormat('yyyy-MM-dd');
const _names = ['Computer Networks', 'Data Structures', 'Mathematics'];
const _slots = {
  DateTime.monday: [1, 2, 3],
  DateTime.tuesday: [1, 3],
  DateTime.wednesday: [2],
  DateTime.thursday: [1, 2, 3],
  DateTime.friday: [1, 3],
};

String _time(int subject) => '${8 + subject}:00 AM';

bool _sampleAbsent(int week, int weekday, int id) => switch (id) {
  1 =>
    weekday ==
        [
          DateTime.friday,
          DateTime.monday,
          DateTime.thursday,
          DateTime.tuesday,
          DateTime.friday,
        ][week],
  2 => weekday == DateTime.wednesday && (week == 1 || week == 3),
  _ =>
    (weekday == DateTime.monday && week == 1) ||
        (weekday == DateTime.friday && week == 4),
};

final _sampleReport = WebReport(
  studentName: '',
  program: '',
  semester: '',
  academicYear: '',
  collegeType: 'degree',
  startDate: _date.format(_first),
  endDate: '2026-03-06',
  fileName: 'Sample report.pdf',
  uploadedAt: _monday,
  source: 'local',
  overallTarget: 75,
  subjects: [
    for (final (i, subject) in _names.indexed)
      Subject(id: i + 1, name: subject, requiredPercent: 75, semester: 1),
  ],
  lectures: [
    for (var week = 0; week < 5; week++)
      for (final entry in _slots.entries)
        for (final id in entry.value)
          WebLecture(
            date: _date.format(
              DateTime(
                _first.year,
                _first.month,
                _first.day + week * 7 + entry.key - 1,
              ),
            ),
            time: _time(id),
            subjectId: id,
            status: _sampleAbsent(week, entry.key, id) ? 'A' : 'P',
          ),
  ],
  fixedStats: const {},
  customTimetable: {
    for (final day in _slots.entries)
      day.key: [for (final id in day.value) TimetableSlot(id, _time(id))],
  },
  termEnd: _date.format(_end),
);

class WebSamplePlanner extends StatefulWidget {
  const WebSamplePlanner({super.key});

  @override
  State<WebSamplePlanner> createState() => _WebSamplePlannerState();
}

class _WebSamplePlannerState extends State<WebSamplePlanner> {
  final _slots = _sampleReport.expectedOn(_monday);
  late final _missed = {_slots.first.key};

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final plan = evaluateDayPlan(_sampleReport, _monday, _missed);
    final result = plan.overall;
    final overall = percentOf(result.attended, result.total);
    final atRisk = plan.subjects
        .where((s) => percentOf(s.attended, s.total) < s.target)
        .firstOrNull;

    return WebPanel(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Interactive sample · Monday',
            style: sans(12, p.accent, weight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Text(
            'Plan a day off',
            style: display(25, p.ink, weight: FontWeight.w700, spacing: -0.7),
          ),
          const SizedBox(height: 6),
          Text(
            'Toggle the classes you’d miss to see what changes.',
            style: sans(13, p.muted, height: 1.45),
          ),
          const SizedBox(height: 14),
          for (final slot in _slots) ...[
            const Hairline(),
            _SampleLecture(
              subject: _sampleReport.subjectName(slot.subjectId),
              time: shortTime(slot.time),
              missed: _missed.contains(slot.key),
              onToggle: () => setState(() {
                if (!_missed.remove(slot.key)) _missed.add(slot.key);
              }),
            ),
          ],
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              color: p.sunken,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Projected overall',
                    style: sans(12, p.muted, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        formatPercent(overall),
                        style: display(
                          34,
                          p.ink,
                          spacing: -1.3,
                          weight: FontWeight.w700,
                        ),
                      ),
                      WebTag(
                        label: overall >= result.target
                            ? 'Overall on target'
                            : 'Below overall target',
                        tone: toneFor(overall, result.target),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  WebMeter(value: overall / 100, color: p.accent, target: .75),
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      atRisk == null
                          ? 'All three subjects meet their 75% target.'
                          : '${atRisk.label} falls to ${formatPercent(percentOf(atRisk.attended, atRisk.total))} with a 75% target.',
                      style: sans(
                        12.5,
                        atRisk == null ? p.good : p.bad,
                        height: 1.4,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SampleLecture extends StatelessWidget {
  const _SampleLecture({
    required this.subject,
    required this.time,
    required this.missed,
    required this.onToggle,
  });

  final String subject;
  final String time;
  final bool missed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Semantics(
      label: 'Miss $subject at $time',
      checked: missed,
      onTap: onToggle,
      child: ExcludeSemantics(
        child: Ink(
          color: missed ? p.accentSoft : null,
          child: InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
              child: Row(
                children: [
                  Icon(
                    missed
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 20,
                    color: missed ? p.accent : p.muted,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      subject,
                      style: sans(
                        13,
                        p.ink,
                        weight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(time, style: sans(11, p.muted, tabular: true)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WebHomeInsights extends StatelessWidget {
  const WebHomeInsights({super.key});

  static final _projection = Projection.build(
    report: _sampleReport,
    target: _sampleReport.effectiveOverallTarget,
    end: _end,
    custom: const CustomScenario(countMode: true, missCount: 8),
  )!;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = webNarrow(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Hairline(),
        SizedBox(height: narrow ? 26 : 38),
        Semantics(
          header: true,
          child: Text(
            'After you upload a report',
            style: display(
              narrow ? 27 : 34,
              p.ink,
              spacing: -.9,
              height: 1.15,
              weight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Your dashboard uses your SAP report to build these insights. '
          'The examples below use sample data.',
          style: sans(14, p.muted, height: 1.5),
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, bounds) {
            final forecast = _InsightPreview(
              title: 'Where you’ll finish',
              description: narrow
                  ? 'Compare term-end scenarios or tap two points on So far to see what changed between dates.'
                  : 'Compare term-end scenarios or drag across So far to see what changed between dates.',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  WebProjectionLegend(projection: _projection),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 206,
                    child: WebProjectionChart(projection: _projection),
                  ),
                ],
              ),
            );
            final grid = _InsightPreview(
              title: 'Attendance grid',
              description:
                  'See which days you attended. Tap a square for the lecture count.',
              child: WebTermHeatmap(report: _sampleReport, compact: true),
            );
            if (bounds.maxWidth < 760) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [forecast, const SizedBox(height: 14), grid],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: forecast),
                const SizedBox(width: 18),
                Expanded(child: grid),
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        WebLectureBudget(report: _sampleReport),
      ],
    );
  }
}

class _InsightPreview extends StatelessWidget {
  const _InsightPreview({
    required this.title,
    required this.description,
    required this.child,
  });

  final String title;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return WebPanel(
      padding: EdgeInsets.all(webNarrow(context) ? 15 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: display(20, p.ink, weight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(description, style: sans(13, p.muted, height: 1.45)),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}
