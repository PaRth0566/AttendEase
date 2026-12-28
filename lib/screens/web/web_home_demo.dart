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
    final largeText = MediaQuery.textScalerOf(context).scale(13) > 16;
    final plan = evaluateDayPlan(_sampleReport, _monday, _missed);
    final result = plan.overall;
    final overall = percentOf(result.attended, result.total);
    final atRisk = plan.subjects
        .where((s) => percentOf(s.attended, s.total) < s.target)
        .firstOrNull;

    return WebPanel(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Sample timetable',
              style: display(20, p.ink, weight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Select the lectures you’d miss.',
            style: sans(13, p.muted, height: 1.45),
          ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.only(right: 2, bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Monday',
                    style: sans(12, p.muted, weight: FontWeight.w600),
                  ),
                ),
                Text('Miss', style: sans(12, p.muted)),
              ],
            ),
          ),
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
          const Hairline(),
          const SizedBox(height: 13),
          Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flex(
                  direction: largeText ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: largeText
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      flex: largeText ? 0 : 1,
                      fit: FlexFit.tight,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Projected attendance',
                            style: sans(13, p.ink, weight: FontWeight.w600),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${result.target.toStringAsFixed(0)}% overall target',
                            style: sans(12, p.muted),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: 10, height: largeText ? 6 : 0),
                    Text(
                      formatPercent(overall),
                      style: sans(
                        26,
                        overall < result.target ? p.bad : p.ink,
                        weight: FontWeight.w700,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  atRisk == null
                      ? 'All three subjects meet their 75% target.'
                      : '${atRisk.label} drops to ${formatPercent(percentOf(atRisk.attended, atRisk.total))}, below its 75% target.',
                  style: sans(
                    12.5,
                    atRisk == null ? p.muted : p.bad,
                    height: 1.4,
                  ),
                ),
              ],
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
    final stacked = MediaQuery.textScalerOf(context).scale(13) > 16;
    final clock = Text(time, style: sans(11.5, p.muted, tabular: true));
    final name = Text(
      subject,
      style: sans(13, p.ink, weight: FontWeight.w600, height: 1.3),
    );
    return Semantics(
      label: 'Miss $subject at $time',
      checked: missed,
      onTap: onToggle,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onToggle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  if (!stacked) SizedBox(width: 68, child: clock),
                  Expanded(
                    child: stacked
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [name, clock],
                          )
                        : name,
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(
                      missed
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded,
                      size: 18,
                      color: missed ? p.accent : p.muted,
                    ),
                  ),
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
            'Dashboard preview',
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
          'These charts use sample data.',
          style: sans(14, p.muted, height: 1.5),
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, bounds) {
            final forecast = _InsightPreview(
              key: const ValueKey('home-forecast-preview'),
              title: 'Where you’ll finish',
              description: narrow
                  ? 'Hold two fingers on So far to compare dates. Lift to dismiss.'
                  : 'Drag across So far to compare dates. Click to clear.',
              fillHeight: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  WebProjectionLegend(projection: _projection),
                  const SizedBox(height: 8),
                  Flexible(
                    child: LayoutBuilder(
                      builder: (context, constraints) => SizedBox(
                        height: constraints.hasBoundedHeight
                            ? constraints.maxHeight
                            : 206,
                        child: WebProjectionChart(projection: _projection),
                      ),
                    ),
                  ),
                ],
              ),
            );
            final grid = _InsightPreview(
              key: const ValueKey('home-attendance-grid-preview'),
              title: 'Attendance grid',
              description:
                  'See which days you attended. Tap a square for the lecture count.',
              child: WebTermHeatmap(report: _sampleReport, compact: true),
            );
            if (bounds.maxWidth <
                760 *
                    (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
                      1,
                      2,
                    )) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [forecast, const SizedBox(height: 14), grid],
              );
            }
            return Table(
              defaultVerticalAlignment:
                  TableCellVerticalAlignment.intrinsicHeight,
              columnWidths: const {1: FixedColumnWidth(18)},
              children: [
                TableRow(children: [forecast, const SizedBox.shrink(), grid]),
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
    super.key,
    required this.title,
    required this.description,
    required this.child,
    this.fillHeight = false,
  });

  final String title;
  final String description;
  final Widget child;
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return WebPanel(
      padding: EdgeInsets.all(webNarrow(context) ? 15 : 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: display(20, p.ink, weight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(description, style: sans(13, p.muted, height: 1.45)),
          const SizedBox(height: 16),
          if (fillHeight) Flexible(child: child) else child,
        ],
      ),
    );
  }
}
