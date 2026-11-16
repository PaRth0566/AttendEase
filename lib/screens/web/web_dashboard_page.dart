
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/subject.dart';
import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import '../../utils/calculation_utils.dart';
import 'web_app_shell.dart';
import 'web_insights.dart';
import 'web_projection.dart';
import 'web_ui.dart';

/// Overview of the saved report: the headline answer, this week's skip plan,
/// every subject as a ledger, and where the term is heading.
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

    final standouts = r.hasDailyRecords
        ? standoutsFor(r, target)
        : const <Standout>[];

    // Section rhythm: generous on wide screens, tight on a phone where every
    // empty line pushes the next answer below the fold.
    final narrow = AppBreakpoints.isWebMobile(context);
    final sectionGap = SizedBox(height: narrow ? 36 : 64);

    return WebPageScaffold(
      children: [
        if (r.skippedRows > 0) ...[
          _SkippedBanner(count: r.skippedRows),
          const SizedBox(height: 16),
        ],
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
        if (standouts.isNotEmpty) ...[
          SizedBox(height: narrow ? 20 : 28),
          WebStandouts(items: standouts),
          SizedBox(height: narrow ? 28 : 40),
        ] else
          sectionGap,
        if (r.hasDailyRecords) ...[
          WebSection(
            title: "Where you'll finish",
            note:
                'Your running percentage so far, and three ways the rest of '
                'term could go.',
            child: WebProjection(report: r, overallTarget: target),
          ),
          sectionGap,
          _WeekSection(plan: week, report: r),
          sectionGap,
        ],
        _SubjectLedger(report: r, stats: stats, toneOf: subjectTone),
        sectionGap,
        if (r.hasDailyRecords) ...[
          WebSection(
            title: 'Term at a glance',
            note: 'Share of each day’s lectures you attended.',
            child: WebTermHeatmap(report: r),
          ),
        ] else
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

// ── Skipped rows banner ─────────────────────────────────────────────────────

/// The parser saw lecture rows it could not read. Better to say so than to
/// show numbers that quietly disagree with the portal.
class _SkippedBanner extends StatelessWidget {
  final int count;
  const _SkippedBanner({required this.count});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: p.warnSoft,
        border: Border(left: BorderSide(color: p.warn, width: 3)),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text:
                  '$count lecture${count == 1 ? '' : 's'} could not be read. ',
              style: sans(14, p.ink, weight: FontWeight.w600),
            ),
            TextSpan(
              text:
                  '${count == 1 ? 'That row' : 'Those rows'} of your PDF '
                  '${count == 1 ? 'is' : 'are'} left out of every number '
                  'here, so check your totals against the portal before '
                  'relying on them.',
            ),
          ],
        ),
        style: sans(14, p.ink, height: 1.5),
      ),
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

    final col = Container(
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
    );

    if (narrow) return col;
    return Tooltip(
      message: tip,
      child: col,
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
              key: ValueKey(s.id),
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
    super.key,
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

class _LedgerRowState extends State<_LedgerRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hoverController;
  late final Animation<double> _hoverAnimation;

  @override
  void initState() {
    super.initState();
    _hoverController = AnimationController(
      duration: const Duration(milliseconds: 120),
      vsync: this,
    );
    _hoverAnimation = CurvedAnimation(
      parent: _hoverController,
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    _hoverController.dispose();
    super.dispose();
  }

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

    final content = Padding(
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
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {}, // Prevent taps inside detail from toggling the row
                    child: _SubjectDetail(
                      report: r,
                      subject: s,
                      a: a,
                      t: t,
                      target: target,
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => _hoverController.forward(),
        onExit: (_) => _hoverController.reverse(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedBuilder(
            animation: _hoverAnimation,
            child: RepaintBoundary(child: content),
            builder: (context, child) {
              final color = widget.open
                  ? p.sunken
                  : p.sunken.withValues(alpha: _hoverAnimation.value);
              return ColoredBox(
                color: color,
                child: child,
              );
            },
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
                narrow
                    ? WebMark(
                        status: l.status,
                        size: 20,
                        simulated: l.simulated,
                      )
                    : Tooltip(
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
        if (report.hasDailyRecords) ...[
          const SizedBox(height: 22),
          Text('OVER TIME', style: caps(p.faint)),
          const SizedBox(height: 8),
          WebSubjectTrend(
            report: report,
            subjectId: subject.id!,
            target: target,
          ),
        ],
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
