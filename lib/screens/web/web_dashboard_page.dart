import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/subject.dart';
import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import '../../utils/calculation_utils.dart';
import 'web_app_shell.dart';
import 'web_ui.dart';

/// Overview of the saved report: the headline answer, this week's skip plan,
/// every subject as a ledger, and the semester trend.
class WebDashboardPage extends StatelessWidget {
  const WebDashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: WebReportStore.instance,
      builder: (context, _) {
        final r = WebReportStore.instance.report;
        if (r == null) return const SizedBox.shrink();
        return _DashboardBody(report: r);
      },
    );
  }
}

class _DashboardBody extends StatelessWidget {
  final WebReport report;
  const _DashboardBody({required this.report});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final p = WebPalette.of(context);
    final stats = r.stats;
    final target = r.effectiveOverallTarget;

    var attended = 0, total = 0;
    for (final s in stats.values) {
      attended += s['attended'] ?? 0;
      total += s['total'] ?? 0;
    }
    final overall = percentOf(attended, total);
    final overallTone = toneFor(overall, target, hasData: total > 0);

    WebTone subjectTone(Subject s) {
      if (r.isJunior) return overallTone;
      final st = stats[s.id] ?? const {'attended': 0, 'total': 0};
      return toneFor(
        percentOf(st['attended']!, st['total']!),
        s.requiredPercent,
        hasData: st['total']! > 0,
      );
    }

    final onTrack = r.subjects
        .where((s) => subjectTone(s) == WebTone.good)
        .length;

    WeekSkipPlan? week;
    if (r.hasDailyRecords) {
      try {
        week = computeWeekSkipPlan(
          subjectStats: stats,
          subjectRequired: {
            for (final s in r.subjects) s.id!: s.requiredPercent,
          },
          subjectHistory: r.history,
          overallRequired: target,
          today: DateTime.now(),
          isJunior: r.isJunior,
        );
      } catch (_) {
        week = null;
      }
    }

    // Section rhythm: generous on wide screens, tight on a phone where every
    // empty line pushes the next answer below the fold.
    final narrow = AppBreakpoints.isWebMobile(context);
    final sectionGap = SizedBox(height: narrow ? 36 : 64);

    return WebPageScaffold(
      children: [
        if (r.simulatedCount > 0) ...[
          _SimulationBanner(count: r.simulatedCount),
          const SizedBox(height: 28),
        ],
        _Headline(
          report: r,
          percent: overall,
          target: target,
          tone: overallTone,
          attended: attended,
          total: total,
        ),
        SizedBox(height: narrow ? 24 : 40),
        _Figures(
          attended: attended,
          total: total,
          onTrack: onTrack,
          subjects: r.subjects.length,
        ),
        sectionGap,
        if (r.hasDailyRecords) ...[
          _WeekSection(plan: week, report: r),
          sectionGap,
        ],
        _SubjectLedger(report: r, stats: stats, toneOf: subjectTone),
        sectionGap,
        if (r.hasDailyRecords)
          WebSection(
            title: 'Running attendance',
            note: 'Your overall percentage at the end of each day in the report.',
            child: _TrendChartBox(report: r, target: target),
          )
        else
          WebSection(
            title: 'Day-by-day detail',
            child: Text(
              'This report was summarised by AI, so it only has totals. The week '
              'planner, trend and calendar need an SVKM / Mithibai SAP report '
              'with lecture-by-lecture rows.',
              style: sans(14, p.muted, height: 1.55),
            ),
          ),
        SizedBox(height: narrow ? 28 : 48),
        Text(
          'Worked out from your uploaded report. Always check against official '
          'college records.',
          style: sans(12.5, p.faint),
        ),
      ],
    );
  }
}

// ── Simulation banner ───────────────────────────────────────────────────────

/// Says plainly that the numbers below include lectures the user marked
/// ahead in the calendar, with a one-tap way back to the real report.
class _SimulationBanner extends StatelessWidget {
  final int count;
  const _SimulationBanner({required this.count});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: p.warnSoft,
        border: Border(left: BorderSide(color: p.warn, width: 3)),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'Simulation on. ',
                  style: sans(14, p.ink, weight: FontWeight.w600),
                ),
                TextSpan(
                  text:
                      '$count lecture${count == 1 ? '' : 's'} you marked ahead '
                      'in the calendar ${count == 1 ? 'is' : 'are'} counted in '
                      'every number below.',
                ),
              ],
            ),
            style: sans(14, p.ink, height: 1.5),
          ),
          WebButton.secondary(
            label: 'Clear simulation',
            compact: true,
            onPressed: () async {
              await WebReportStore.instance.clearSimulation();
              if (context.mounted) {
                showWebToast(context, 'Back to the real report.');
              }
            },
          ),
        ],
      ),
    );
  }
}

// ── Headline ────────────────────────────────────────────────────────────────

class _Headline extends StatelessWidget {
  final WebReport report;
  final double percent;
  final double target;
  final WebTone tone;
  final int attended;
  final int total;

  const _Headline({
    required this.report,
    required this.percent,
    required this.target,
    required this.tone,
    required this.attended,
    required this.total,
  });

  String _sentence() {
    if (total == 0) return 'No lectures recorded yet.';
    final m = marginLectures(attended, total, target);
    final t = target.toStringAsFixed(0);
    if (m == null) return 'A 100% target can\'t be recovered after an absence.';
    if (m > 0) return 'You can miss $m more lecture${m == 1 ? '' : 's'}.';
    if (m == 0) return 'Exactly on the line. Don\'t miss the next one.';
    return 'Attend the next ${-m} lecture${m == -1 ? '' : 's'} to get back to $t%.';
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = report;
    final narrow = AppBreakpoints.isWebMobile(context);
    final meta = [
      if (r.startDate.isNotEmpty && r.endDate.isNotEmpty)
        '${formatReportDate(r.startDate)} – ${formatReportDate(r.endDate)}',
      if (r.program.isNotEmpty) titleCase(r.program),
      if (r.semester.isNotEmpty) 'Semester ${r.semester}',
    ].join('  ·  ');

    final verdict = switch (tone) {
      WebTone.good => 'On track',
      WebTone.warn => 'Close to the line',
      WebTone.bad => 'Below target',
      WebTone.neutral => 'No data yet',
    };

    final number = Text(
      total == 0 ? '—' : '${percent.toStringAsFixed(1)}%',
      style: display(
        narrow ? 56 : 76,
        p.ink,
        weight: FontWeight.w700,
        height: 1.0,
      ),
    );
    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _sentence(),
          style: display(
            narrow ? 20 : 24,
            p.ink,
            weight: FontWeight.w500,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            WebTag(label: verdict, tone: tone),
            Text(
              r.isJunior
                  ? 'Junior college requires 75% overall'
                  : 'Overall target ${formatPercent(target)}',
              style: sans(13, p.muted),
            ),
          ],
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (meta.isNotEmpty) Text(meta, style: sans(13, p.muted, height: 1.5)),
        SizedBox(height: narrow ? 18 : 24),
        if (narrow) ...[
          number,
          const SizedBox(height: 14),
          side,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              number,
              const SizedBox(width: 36),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: side,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _Figures extends StatelessWidget {
  final int attended;
  final int total;
  final int onTrack;
  final int subjects;

  const _Figures({
    required this.attended,
    required this.total,
    required this.onTrack,
    required this.subjects,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final items = [
      ('$attended', 'lectures attended'),
      ('${total - attended}', 'missed'),
      ('$total', 'held in total'),
      ('$onTrack of $subjects', 'subjects on track'),
    ];
    Widget cell((String, String) f) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            f.$1,
            style: display(narrow ? 28 : 34, p.ink, weight: FontWeight.w700, height: 1.1),
          ),
          const SizedBox(height: 6),
          Text(f.$2, style: sans(13, p.muted)),
        ],
      ),
    );

    final rows = narrow
        ? [
            [items[0], items[1]],
            [items[2], items[3]],
          ]
        : [items];
    return Column(
      children: [
        const Hairline(strong: true),
        for (final (ri, row) in rows.indexed) ...[
          if (ri > 0) const Hairline(),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < row.length; i++) ...[
                  if (i > 0) ...[
                    const Hairline(vertical: true),
                    SizedBox(width: narrow ? 16 : 24),
                  ],
                  Expanded(child: cell(row[i])),
                ],
              ],
            ),
          ),
        ],
        const Hairline(),
      ],
    );
  }
}

// ── This week ───────────────────────────────────────────────────────────────

class _WeekSection extends StatelessWidget {
  final WeekSkipPlan? plan;
  final WebReport report;
  const _WeekSection({required this.plan, required this.report});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final plan = this.plan;
    if (plan == null) {
      return WebSection(
        title: 'This week',
        child: Text(
          'The planner needs a few weeks of lectures to learn your timetable.',
          style: sans(14, p.muted),
        ),
      );
    }
    final n = plan.skippableDays.length;
    return WebSection(
      title: plan.isNextWeek ? 'Next week' : 'This week',
      note: n == 0
          ? 'No day is safe to take off entirely without dropping below a target.'
          : '$n day${n == 1 ? '' : 's'} you could take off entirely and stay on target'
                '${n > 1 ? ', even all of them together' : ''}.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: BoxDecoration(
              border: Border.symmetric(horizontal: BorderSide(color: p.rule)),
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < plan.days.length; i++) ...[
                    if (i > 0) const Hairline(vertical: true),
                    Expanded(child: _Day(day: plan.days[i], report: report)),
                  ],
                ],
              ),
            ),
          ),
          if (plan.days.any((d) => d.dependsOnFuture)) ...[
            const SizedBox(height: 10),
            Text(
              'Later days assume you also take the earlier safe days off.',
              style: sans(12.5, p.faint),
            ),
          ],
        ],
      ),
    );
  }
}

class _Day extends StatelessWidget {
  final WeekSkipDay day;
  final WebReport report;
  const _Day({required this.day, required this.report});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final now = DateTime.now();
    final isToday =
        day.date.year == now.year &&
        day.date.month == now.month &&
        day.date.day == now.day;
    final past = day.verdict == SkipVerdict.past;

    final (String word, String short, Color color, String tip) =
        switch (day.verdict) {
          SkipVerdict.skippable => (
            'Safe to skip',
            'Skip',
            p.good,
            'Missing all ${day.lectureCount} lecture${day.lectureCount == 1 ? '' : 's'} keeps every target',
          ),
          SkipVerdict.unsafe => (
            'Attend',
            'Attend',
            p.bad,
            day.blockingSubjectId == null
                ? 'Skipping would drop your overall below target'
                : 'Skipping would drop ${report.subjectName(day.blockingSubjectId!)} below target',
          ),
          SkipVerdict.noClasses => ('No classes', '—', p.faint, 'No classes'),
          SkipVerdict.settled => (
            'All marked',
            'Done',
            p.muted,
            'Every lecture today is already marked',
          ),
          SkipVerdict.past => ('—', '—', p.faint, 'Already happened'),
        };

    return Tooltip(
      message: tip,
      child: Container(
        color: isToday ? p.sunken : null,
        padding: EdgeInsets.symmetric(
          vertical: 16,
          horizontal: narrow ? 4 : 14,
        ),
        child: Column(
          crossAxisAlignment: narrow
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Text(
              // A phone column is too narrow for "TODAY"; the shaded cell and
              // ink weekday already mark it there.
              isToday && !narrow
                  ? 'TODAY'
                  : DateFormat('EEE').format(day.date).toUpperCase(),
              style: caps(isToday ? p.ink : p.faint),
            ),
            const SizedBox(height: 6),
            Text(
              '${day.date.day}',
              style: display(
                narrow ? 22 : 28,
                past ? p.faint : p.ink,
                weight: FontWeight.w600,
                height: 1,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              narrow ? short : word,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(narrow ? 11.5 : 13, color, weight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Subjects ledger ─────────────────────────────────────────────────────────

enum _Sort { lowest, name }

class _SubjectLedger extends StatefulWidget {
  final WebReport report;
  final Map<int, Map<String, int>> stats;
  final WebTone Function(Subject) toneOf;

  const _SubjectLedger({
    required this.report,
    required this.stats,
    required this.toneOf,
  });

  @override
  State<_SubjectLedger> createState() => _SubjectLedgerState();
}

class _SubjectLedgerState extends State<_SubjectLedger> {
  _Sort _sort = _Sort.lowest;
  int? _open;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = widget.report;
    final narrow = AppBreakpoints.isWebMobile(context);

    double pct(Subject s) {
      final st = widget.stats[s.id] ?? const {'attended': 0, 'total': 0};
      return percentOf(st['attended']!, st['total']!);
    }

    final list = [...r.subjects]
      ..sort(
        (a, b) => _sort == _Sort.lowest
            ? pct(a).compareTo(pct(b))
            : a.name.compareTo(b.name),
      );

    Widget sortLink(_Sort s, String label) => WebLink(
      label: label,
      size: 13,
      color: _sort == s ? p.ink : p.faint,
      underline: false,
      onTap: () => setState(() => _sort = s),
    );

    return WebSection(
      title: 'Subjects',
      note: '${r.subjects.length} in this report. Open a row to see its lectures.',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Sort', style: sans(13, p.faint)),
          const SizedBox(width: 12),
          sortLink(_Sort.lowest, 'Lowest first'),
          const SizedBox(width: 14),
          sortLink(_Sort.name, 'A–Z'),
        ],
      ),
      gap: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!narrow) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: _LedgerRowLayout(
                subject: Padding(
                  padding: const EdgeInsets.only(left: 24),
                  child: Text('SUBJECT', style: caps(p.faint)),
                ),
                attended: Text(
                  'ATTENDED',
                  textAlign: TextAlign.right,
                  style: caps(p.faint),
                ),
                held: Text(
                  'HELD',
                  textAlign: TextAlign.right,
                  style: caps(p.faint),
                ),
                meter: Text('ATTENDANCE', style: caps(p.faint)),
                standing: Text(
                  'STANDING',
                  textAlign: TextAlign.right,
                  style: caps(p.faint),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          const Hairline(strong: true),
          for (final s in list) ...[
            _LedgerRow(
              report: r,
              subject: s,
              stat: widget.stats[s.id] ?? const {'attended': 0, 'total': 0},
              tone: widget.toneOf(s),
              open: _open == s.id,
              onTap: () => setState(() => _open = _open == s.id ? null : s.id),
            ),
            const Hairline(),
          ],
        ],
      ),
    );
  }
}

class _LedgerRowLayout extends StatelessWidget {
  final Widget subject;
  final Widget attended;
  final Widget held;
  final Widget meter;
  final Widget standing;

  const _LedgerRowLayout({
    required this.subject,
    required this.attended,
    required this.held,
    required this.meter,
    required this.standing,
  });

  @override
  Widget build(BuildContext context) {
    final compact = !AppBreakpoints.isWebDesktop(context);
    return Row(
      children: [
        Expanded(child: subject),
        const SizedBox(width: 16),
        SizedBox(width: 80, child: attended),
        SizedBox(width: 60, child: held),
        SizedBox(width: compact ? 24 : 36),
        SizedBox(width: compact ? 160 : 220, child: meter),
        SizedBox(width: compact ? 16 : 24),
        SizedBox(width: compact ? 96 : 120, child: standing),
      ],
    );
  }
}

class _LedgerRow extends StatefulWidget {
  final WebReport report;
  final Subject subject;
  final Map<String, int> stat;
  final WebTone tone;
  final bool open;
  final VoidCallback onTap;

  const _LedgerRow({
    required this.report,
    required this.subject,
    required this.stat,
    required this.tone,
    required this.open,
    required this.onTap,
  });

  @override
  State<_LedgerRow> createState() => _LedgerRowState();
}

class _LedgerRowState extends State<_LedgerRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final r = widget.report;
    final s = widget.subject;
    final a = widget.stat['attended']!, t = widget.stat['total']!;
    final pct = percentOf(a, t);
    final target = r.isJunior ? r.effectiveOverallTarget : s.requiredPercent;
    final toneColor = widget.tone == WebTone.good ? p.ink : p.tone(widget.tone);
    final standingColor = p.tone(widget.tone);
    final standing = r.isJunior ? '—' : standingFor(a, t, s.requiredPercent);
    final pctText = t == 0 ? '—' : '${pct.toStringAsFixed(1)}%';

    final meter = WebMeter(
      value: pct / 100,
      color: toneColor,
      target: r.isJunior ? null : s.requiredPercent / 100,
    );

    final Widget row;
    if (narrow) {
      row = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  s.name,
                  style: sans(15, p.ink, weight: FontWeight.w500, height: 1.35),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                pctText,
                style: display(20, toneColor, weight: FontWeight.w700, height: 1.1),
              ),
            ],
          ),
          const SizedBox(height: 8),
          meter,
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '$a of $t attended',
                style: sans(12.5, p.muted, tabular: true),
              ),
              const Spacer(),
              Text(
                standing,
                style: sans(12.5, standingColor, weight: FontWeight.w600),
              ),
            ],
          ),
        ],
      );
    } else {
      row = _LedgerRowLayout(
        subject: Row(
          children: [
            AnimatedRotation(
              turns: widget.open ? 0.25 : 0,
              duration: const Duration(milliseconds: 160),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: p.faint,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                s.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: sans(15, p.ink, weight: FontWeight.w500, height: 1.35),
              ),
            ),
          ],
        ),
        attended: Text(
          '$a',
          textAlign: TextAlign.right,
          style: sans(15, p.ink, tabular: true),
        ),
        held: Text(
          '$t',
          textAlign: TextAlign.right,
          style: sans(15, p.muted, tabular: true),
        ),
        meter: Row(
          children: [
            Expanded(child: meter),
            const SizedBox(width: 14),
            SizedBox(
              width: 58,
              child: Text(
                pctText,
                textAlign: TextAlign.right,
                style: sans(
                  15,
                  toneColor,
                  weight: FontWeight.w600,
                  tabular: true,
                ),
              ),
            ),
          ],
        ),
        standing: Text(
          standing,
          textAlign: TextAlign.right,
          style: sans(14, standingColor, weight: FontWeight.w600),
        ),
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          color: _hover || widget.open ? p.sunken : Colors.transparent,
          padding: EdgeInsets.symmetric(vertical: 16, horizontal: narrow ? 4 : 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row,
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: widget.open
                    ? _SubjectDetail(
                        report: r,
                        subject: s,
                        a: a,
                        t: t,
                        target: target,
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What opens under a ledger row: the advice in full, the next days the
/// subject could be skipped, and its register marks.
class _SubjectDetail extends StatelessWidget {
  final WebReport report;
  final Subject subject;
  final int a;
  final int t;
  final double target;

  const _SubjectDetail({
    required this.report,
    required this.subject,
    required this.a,
    required this.t,
    required this.target,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final lectures =
        report.lectures.where((l) => l.subjectId == subject.id).toList()
          ..sort((x, y) {
            final c = x.baseDate.compareTo(y.baseDate);
            return c != 0 ? c : x.minuteOfDay.compareTo(y.minuteOfDay);
          });
    final recent = lectures.length > 40
        ? lectures.sublist(lectures.length - 40)
        : lectures;
    final skip = report.hasDailyRecords && !report.isJunior
        ? computeSkipPlan(
            history: report.history[subject.id] ?? const [],
            attended: a,
            total: t,
            requiredPercent: subject.requiredPercent,
            today: DateTime.now(),
          )
        : SkipPlan.empty;

    final marks = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          recent.length == lectures.length
              ? 'ALL ${lectures.length} LECTURES'
              : 'LAST ${recent.length} OF ${lectures.length} LECTURES',
          style: caps(p.faint),
        ),
        const SizedBox(height: 10),
        if (recent.isEmpty)
          Text(
            report.hasDailyRecords
                ? 'No lecture rows for this subject.'
                : 'This report only has totals.',
            style: sans(13, p.muted),
          )
        else
          Wrap(
            spacing: 2,
            runSpacing: 4,
            children: [
              for (final l in recent)
                Tooltip(
                  message:
                      '${l.day == null ? l.date : DateFormat('EEE d MMM').format(l.day!)}'
                      '  ${shortTime(l.time)}  ·  ${statusWord(l.status)}'
                      '${l.simulated ? ' (simulated)' : ''}',
                  child: WebMark(
                    status: l.status,
                    size: 20,
                    simulated: l.simulated,
                  ),
                ),
            ],
          ),
      ],
    );

    final advice = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          report.isJunior
              ? 'Junior college subjects count toward the 75% overall; there '
                    'is no per-subject minimum.'
              : insightFor(a, t, subject.requiredPercent),
          style: display(18, p.ink, weight: FontWeight.w500, height: 1.35),
        ),
        if (!report.isJunior) ...[
          const SizedBox(height: 6),
          Text(
            'Target ${formatPercent(target)}. Change it in Profile.',
            style: sans(13, p.muted),
          ),
        ],
        if (skip.dates.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('NEXT DAYS YOU COULD SKIP', style: caps(p.faint)),
          const SizedBox(height: 6),
          Text(
            skip.dates
                .take(6)
                .map(
                  (d) =>
                      '${DateFormat('EEE d MMM').format(d)}'
                      '${(skip.countPerDate[d] ?? 1) > 1 ? ' (×${skip.countPerDate[d]})' : ''}',
                )
                .join('  ·  '),
            style: sans(13.5, p.good, weight: FontWeight.w600, height: 1.6),
          ),
        ],
      ],
    );

    return Padding(
      padding: EdgeInsets.only(top: 18, left: narrow ? 0 : 24, bottom: 4),
      child: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [advice, const SizedBox(height: 18), marks],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: advice),
                const SizedBox(width: 40),
                Expanded(flex: 6, child: marks),
              ],
            ),
    );
  }
}

// ── Trend ───────────────────────────────────────────────────────────────────

class _TrendPoint {
  final DateTime date;
  final int attended;
  final int total;
  const _TrendPoint(this.date, this.attended, this.total);
  double get pct => percentOf(attended, total);
}

List<_TrendPoint> _cumulativeTrend(List<WebLecture> lectures) {
  final byDay = <DateTime, List<WebLecture>>{};
  for (final l in lectures) {
    if (l.status != 'P' && l.status != 'A') continue;
    final d = l.day;
    if (d == null) continue;
    (byDay[d] ??= []).add(l);
  }
  final days = byDay.keys.toList()..sort();
  var a = 0, t = 0;
  final out = <_TrendPoint>[];
  for (final d in days) {
    for (final l in byDay[d]!) {
      t++;
      if (l.status == 'P') a++;
    }
    out.add(_TrendPoint(d, a, t));
  }
  return out;
}

class _TrendChartBox extends StatelessWidget {
  final WebReport report;
  final double target;
  const _TrendChartBox({required this.report, required this.target});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final points = _cumulativeTrend(report.lectures);
    if (points.length < 2) {
      return Text(
        'The trend appears once lectures span at least two days.',
        style: sans(14, p.muted),
      );
    }
    return SizedBox(
      height: 240,
      child: _TrendChart(points: points, target: target),
    );
  }
}

class _TrendChart extends StatefulWidget {
  final List<_TrendPoint> points;
  final double target;
  const _TrendChart({required this.points, required this.target});

  @override
  State<_TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<_TrendChart> {
  int? _hover;

  static const _leftPad = 42.0;
  static const _bottomPad = 26.0;
  static const _topPad = 10.0;

  (double, double) _range() {
    final minPct = widget.points.map((p) => p.pct).reduce(math.min);
    final lo = (math.min(minPct, widget.target) - 5).clamp(0.0, 100.0);
    return ((lo / 10).floor() * 10.0, 100.0);
  }

  void _updateHover(Offset local, Size size) {
    final w = size.width - _leftPad;
    if (w <= 0) return;
    final n = widget.points.length;
    final i = (((local.dx - _leftPad) / w) * (n - 1)).round().clamp(0, n - 1);
    if (i != _hover) setState(() => _hover = i);
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final (lo, hi) = _range();
    return LayoutBuilder(
      builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        final plotW = size.width - _leftPad;
        final plotH = size.height - _bottomPad - _topPad;
        final n = widget.points.length;
        Offset at(int i) => Offset(
          _leftPad + plotW * (n == 1 ? 0 : i / (n - 1)),
          _topPad + plotH * (1 - (widget.points[i].pct - lo) / (hi - lo)),
        );
        final hover = _hover;
        return MouseRegion(
          onHover: (e) => _updateHover(e.localPosition, size),
          onExit: (_) => setState(() => _hover = null),
          child: GestureDetector(
            onPanDown: (d) => _updateHover(d.localPosition, size),
            onPanUpdate: (d) => _updateHover(d.localPosition, size),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _TrendPainter(
                      points: widget.points,
                      lo: lo,
                      hi: hi,
                      target: widget.target,
                      ink: p.ink,
                      rule: p.rule,
                      label: p.faint,
                      targetColor: p.bad,
                      paper: p.paper,
                      hover: hover,
                      leftPad: _leftPad,
                      bottomPad: _bottomPad,
                      topPad: _topPad,
                    ),
                  ),
                ),
                if (hover != null)
                  Positioned(
                    left: (at(hover).dx - 75).clamp(0.0, size.width - 150),
                    top: (at(hover).dy - 66).clamp(-10.0, size.height - 56),
                    child: IgnorePointer(
                      child: Container(
                        width: 150,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: p.ink,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              DateFormat(
                                'EEE d MMM',
                              ).format(widget.points[hover].date),
                              style: sans(11.5, p.onInk.withValues(alpha: 0.7)),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${widget.points[hover].pct.toStringAsFixed(1)}%   '
                              '${widget.points[hover].attended}/${widget.points[hover].total}',
                              style: sans(
                                13,
                                p.onInk,
                                weight: FontWeight.w600,
                                tabular: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<_TrendPoint> points;
  final double lo;
  final double hi;
  final double target;
  final Color ink;
  final Color rule;
  final Color label;
  final Color targetColor;
  final Color paper;
  final int? hover;
  final double leftPad;
  final double bottomPad;
  final double topPad;

  _TrendPainter({
    required this.points,
    required this.lo,
    required this.hi,
    required this.target,
    required this.ink,
    required this.rule,
    required this.label,
    required this.targetColor,
    required this.paper,
    required this.hover,
    required this.leftPad,
    required this.bottomPad,
    required this.topPad,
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

  @override
  void paint(Canvas canvas, Size size) {
    final plotW = size.width - leftPad;
    final plotH = size.height - bottomPad - topPad;
    double y(double pct) => topPad + plotH * (1 - (pct - lo) / (hi - lo));
    double x(int i) =>
        leftPad + plotW * (points.length == 1 ? 0 : i / (points.length - 1));

    final rulePaint = Paint()
      ..color = rule
      ..strokeWidth = 1;
    for (var v = lo; v <= hi + 0.01; v += 10) {
      canvas.drawLine(
        Offset(leftPad, y(v)),
        Offset(size.width, y(v)),
        rulePaint,
      );
      final tp = _tp('${v.toStringAsFixed(0)}%', label);
      tp.paint(canvas, Offset(leftPad - 10 - tp.width, y(v) - tp.height / 2));
    }

    // Target: dashed vermilion, labelled at the right edge.
    if (target >= lo && target <= hi) {
      final ty = y(target);
      final dash = Paint()
        ..color = targetColor
        ..strokeWidth = 1.2;
      for (var dx = leftPad; dx < size.width; dx += 7) {
        canvas.drawLine(
          Offset(dx, ty),
          Offset(math.min(dx + 3.5, size.width), ty),
          dash,
        );
      }
      final tp = _tp(
        'target ${target.toStringAsFixed(0)}%',
        targetColor,
        w: FontWeight.w600,
      );
      final box = Rect.fromLTWH(
        size.width - tp.width - 8,
        ty - tp.height - 5,
        tp.width + 8,
        tp.height + 2,
      );
      canvas.drawRect(box, Paint()..color = paper);
      tp.paint(canvas, Offset(box.left + 4, box.top + 1));
    }

    final idx = {0, points.length ~/ 2, points.length - 1}.toList()..sort();
    for (final i in idx) {
      final tp = _tp(DateFormat('d MMM').format(points[i].date), label);
      final dx = i == 0
          ? x(i)
          : (i == points.length - 1 ? x(i) - tp.width : x(i) - tp.width / 2);
      tp.paint(canvas, Offset(dx, size.height - bottomPad + 9));
    }

    final path = Path()..moveTo(x(0), y(points[0].pct));
    for (var i = 1; i < points.length; i++) {
      path.lineTo(x(i), y(points[i].pct));
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.75
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    void marker(int i) {
      final o = Offset(x(i), y(points[i].pct));
      canvas.drawCircle(o, 5.5, Paint()..color = paper);
      canvas.drawCircle(o, 4, Paint()..color = ink);
    }

    if (hover != null) {
      canvas.drawLine(
        Offset(x(hover!), topPad),
        Offset(x(hover!), topPad + plotH),
        Paint()
          ..color = label
          ..strokeWidth = 1,
      );
      marker(hover!);
    } else {
      marker(points.length - 1);
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.points != points ||
      old.hover != hover ||
      old.target != target ||
      old.ink != ink ||
      old.paper != paper;
}
