import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/subject.dart';
import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import '../../utils/calculation_utils.dart';
import 'web_app_shell.dart';
import 'web_day_planner.dart';
import 'web_insights.dart';
import 'web_lecture_budget.dart';
import 'web_projection.dart';
import 'web_rendering.dart';
import 'web_share.dart';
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

class _DashboardBody extends StatefulWidget {
  final WebReport report;
  const _DashboardBody({required this.report});

  @override
  State<_DashboardBody> createState() => _DashboardBodyState();
}

class _DashboardBodyState extends State<_DashboardBody> {
  (WebReport, double, DateTime)? _cacheKey;
  late int _attended;
  late int _total;
  late double _overall;
  late WebTone _overallTone;
  late int _onTrack;
  WeekSkipPlan? _week;
  List<Standout> _standouts = const [];

  WebTone _subjectTone(WebReport r, WebTone overallTone, Subject s) {
    if (r.isJunior) return overallTone;
    final st = r.stats[s.id] ?? const {'attended': 0, 'total': 0};
    return toneFor(
      percentOf(st['attended']!, st['total']!),
      s.requiredPercent,
      hasData: st['total']! > 0,
    );
  }

  void _ensureComputed(WebReport r, double target) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final key = (r, target, today);
    if (_cacheKey == key) return;
    _cacheKey = key;

    final stats = r.stats;
    var attended = 0, total = 0;
    for (final s in stats.values) {
      attended += s['attended'] ?? 0;
      total += s['total'] ?? 0;
    }
    final overall = percentOf(attended, total);
    final overallTone = toneFor(overall, target, hasData: total > 0);
    _attended = attended;
    _total = total;
    _overall = overall;
    _overallTone = overallTone;
    _onTrack = r.subjects
        .where((s) => _subjectTone(r, overallTone, s) == WebTone.good)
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
          today: now,
          isJunior: r.isJunior,
          weeklySchedule: {
            for (final entry in r.weeklySlots.entries)
              entry.key: entry.value.map((slot) => slot.subjectId).toList(),
          },
          lastDay: r.termEndDay,
          includeFutureMarks: true,
        );
      } catch (_) {
        week = null;
      }
    }
    _week = week;
    _standouts = r.hasDailyRecords
        ? standoutsFor(r, target)
        : const <Standout>[];
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final stats = r.stats;
    final target = r.effectiveOverallTarget;
    _ensureComputed(r, target);
    final attended = _attended;
    final total = _total;
    final overall = _overall;
    final overallTone = _overallTone;
    final onTrack = _onTrack;
    final week = _week;
    final standouts = _standouts;
    WebTone subjectTone(Subject s) => _subjectTone(r, overallTone, s);

    // Section rhythm: generous on wide screens, tight on a phone where every
    // empty line pushes the next answer below the fold.
    final narrow = AppBreakpoints.isWebMobile(context);
    final stackOverview = narrow ||
        AppBreakpoints.widthOf(context) <
            600 + MediaQuery.textScalerOf(context).scale(160);
    final sectionGap = SizedBox(height: narrow ? 28 : 44);

    final overview = _Headline(
      report: r,
      percent: overall,
      target: target,
      tone: overallTone,
      attended: attended,
      total: total,
      onTrack: onTrack,
    );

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
        if (!r.hasDailyRecords) overview
        else if (stackOverview) ...[
          overview,
          const SizedBox(height: 20),
          WebLectureBudget(report: r),
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: overview),
              const SizedBox(width: 36),
              Expanded(child: WebLectureBudget(report: r)),
            ],
          ),
        if (r.hasDailyRecords) ...[
          sectionGap,
          WebDayPlanner(report: r),
        ],
        if (standouts.isNotEmpty) ...[
          SizedBox(height: narrow ? 20 : 28),
          WebStandouts(items: standouts),
          SizedBox(height: narrow ? 28 : 40),
        ] else
          sectionGap,
        if (r.hasDailyRecords) ...[
          _WeekSection(plan: week, report: r),
          sectionGap,
        ],
        // Subjects before the graphs: "which one is tight?" comes first.
        _SubjectLedger(report: r, stats: stats, toneOf: subjectTone),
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
          WebSection(
            title: 'Term at a glance',
            note: 'Share of each day’s lectures you attended.',
            child: WebTermHeatmap(report: r),
          ),
        ] else
          WebSection(
            title: 'Day-by-day detail',
            child: Builder(
              builder: (context) => Text(
                'This report was summarised by AI, so it only has totals. The week '
                'planner, trend and calendar need an SVKM / Mithibai SAP report '
                'with lecture-by-lecture rows.',
                style: sans(14, WebPalette.of(context).muted, height: 1.55),
              ),
            ),
          ),
        SizedBox(height: narrow ? 28 : 48),
        Builder(
          builder: (context) => Text(
            'Worked out from your uploaded report. Always check against official '
            'college records.',
            style: sans(12.5, WebPalette.of(context).faint),
          ),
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
                      'in the calendar ${count == 1 ? 'is' : 'are'} included in '
                      'your overview. Each plan uses the marks in its date range.',
                ),
              ],
            ),
            style: sans(14, p.ink, height: 1.5),
          ),
          WebButton.secondary(
            label: 'Clear simulation',
            compact: true,
            onPressed: () => finishWebReportEdit(
              context,
              WebReportStore.instance.clearSimulation(),
              success: 'Back to the real report.',
            ),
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

  final int onTrack;

  const _Headline({
    required this.report,
    required this.percent,
    required this.target,
    required this.tone,
    required this.attended,
    required this.total,
    required this.onTrack,
  });

  String _sentence() {
    if (total == 0) return 'No lectures recorded yet.';
    if (target <= 0) return 'No minimum overall attendance set.';
    final m = marginLectures(attended, total, target);
    final t = formatPercent(target);
    if (m == null) return 'A 100% target can\'t be recovered after an absence.';
    if (m > 0) {
      return 'You can miss the next ${m == 1 ? 'lecture' : '$m lectures'}';
    }
    if (m == 0) return 'Don\'t miss the next lecture';
    return 'Attend the next ${m == -1 ? 'lecture' : '${-m} lectures'} to reach $t';
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = report;
    final narrow = AppBreakpoints.isWebMobile(context);
    final desktop = AppBreakpoints.isWebDesktop(context);
    final meta = [
      if (r.startDate.isNotEmpty && r.endDate.isNotEmpty)
        '${formatReportDate(r.startDate)} – ${formatReportDate(r.endDate)}',
      if (r.program.isNotEmpty) titleCase(r.program),
      if (r.periodLabel.isNotEmpty) r.periodLabel,
    ].join('  ·  ');

    final verdict = switch (tone) {
      WebTone.good => 'On track',
      WebTone.warn => 'Just below target',
      WebTone.bad => 'Below target',
      WebTone.neutral => 'No data yet',
    };
    final title = Text(
      'Attendance overview',
      style: display(narrow ? 18 : 21, p.ink, weight: FontWeight.w700),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: title),
            const SizedBox(width: 12),
            WebWhatsAppShareButton(compact: !desktop),
          ],
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(meta, style: sans(12.5, p.muted, height: 1.5)),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                total == 0 ? '—' : '${percent.toStringAsFixed(1)}%',
                style: display(
                  narrow ? 52 : 64,
                  p.ink,
                  weight: FontWeight.w700,
                  height: 1.1,
                  spacing: -2,
                ),
              ),
            ),
            WebTag(label: verdict, tone: tone),
          ],
        ),
        const SizedBox(height: 8),
        // The answer people came for, so it reads before the small print.
        Text(
          _sentence(),
          style: display(
            narrow ? 22 : 26,
            tone == WebTone.neutral ? p.ink : p.tone(tone),
            weight: FontWeight.w700,
            height: 1.25,
            spacing: -.5,
          ),
        ),
        const SizedBox(height: 12),
        if (total > 0) ...[
          WebMeter(value: percent / 100, color: p.accent, target: target / 100),
          const SizedBox(height: 6),
        ],
        Text('$attended of $total lectures attended · ${formatPercent(target)} overall target',
          style: sans(13, p.muted, height: 1.5)),
        if (!r.isJunior && r.subjects.isNotEmpty)
          Text('$onTrack of ${r.subjects.length} subjects on target', style: sans(13, p.muted, height: 1.5)),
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
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 540;
                return Table(
                  key: const ValueKey('web-week-strip'),
                  defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
                  border: TableBorder(verticalInside: BorderSide(color: p.rule)),
                  children: [
                    TableRow(children: [
                      for (final day in plan.days)
                        _Day(day: day, report: report, compact: compact),
                    ]),
                  ],
                );
              },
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
  final bool compact;
  const _Day({required this.day, required this.report, required this.compact});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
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
        vertical: compact ? 10 : 16,
        horizontal: compact ? 2 : 14,
      ),
      child: Column(
        crossAxisAlignment: compact
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              isToday && !compact
                  ? 'TODAY'
                  : DateFormat('EEE').format(day.date).toUpperCase(),
              style: caps(isToday ? p.ink : p.faint),
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${day.date.day}',
              style: display(
                compact ? 20 : 28,
                past ? p.faint : p.ink,
                weight: FontWeight.w600,
                height: 1,
              ),
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              compact ? short : word,
              style: sans(compact ? 10.5 : 13, color, weight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );

    return AppTooltip(
      glass: true,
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
      key: const ValueKey('web_subject_ledger'),
      title: 'Subjects',
      note:
          '${r.subjects.length} in this report. Open a subject to see its lectures.',
      trailing: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 6,
        children: [
          Text('Sort', style: sans(13, p.faint)),
          sortLink(_Sort.lowest, 'Lowest first'),
          sortLink(_Sort.name, 'A–Z'),
        ],
      ),
      gap: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!narrow) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 17),
              child: _LedgerRowLayout(
                subject: Padding(
                  padding: const EdgeInsets.only(left: 26),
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
          for (final s in list)
            Padding(
              key: ValueKey(s.id),
              padding: const EdgeInsets.only(bottom: 8),
              child: _LedgerRow(
                report: r,
                subject: s,
                stat: widget.stats[s.id] ?? const {'attended': 0, 'total': 0},
                tone: widget.toneOf(s),
                open: _open == s.id,
                onTap: () =>
                    setState(() => _open = _open == s.id ? null : s.id),
              ),
            ),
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

class _LedgerRow extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final r = report;
    final s = subject;
    final a = stat['attended']!, t = stat['total']!;
    final pct = percentOf(a, t);
    final target = r.isJunior ? r.effectiveOverallTarget : s.requiredPercent;
    final toneColor = tone == WebTone.good ? p.ink : p.tone(tone);
    final standingColor = p.tone(tone);
    final standing = r.isJunior ? '—' : standingFor(a, t, s.requiredPercent);
    final pctText = t == 0 ? '—' : '${pct.toStringAsFixed(1)}%';

    final meter = WebMeter(
      value: pct / 100,
      color: toneColor,
      target: r.isJunior ? null : s.requiredPercent / 100,
    );
    final animationDuration = WebRendering.duration(
      context,
      const Duration(milliseconds: 180),
    );
    final chevron = AnimatedRotation(
      turns: open ? 0.25 : 0,
      duration: animationDuration,
      child: Icon(
        Icons.chevron_right_rounded,
        size: 20,
        color: open ? p.accent : p.faint,
      ),
    );
    final subjectName = Text(
      s.name,
      style: sans(15, p.ink, weight: FontWeight.w600, height: 1.35),
    );

    final Widget row;
    if (narrow) {
      row = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: subjectName),
              const SizedBox(width: 12),
              Text(
                pctText,
                style: display(
                  20,
                  toneColor,
                  weight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
              const SizedBox(width: 6),
              chevron,
            ],
          ),
          const SizedBox(height: 8),
          meter,
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  '$a of $t attended',
                  style: sans(12.5, p.muted, tabular: true),
                ),
              ),
              if (!r.isJunior) ...[
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: Text(
                    standing,
                    textAlign: TextAlign.right,
                    style: sans(12.5, standingColor, weight: FontWeight.w600),
                  ),
                ),
              ],
            ],
          ),
        ],
      );
    } else {
      row = _LedgerRowLayout(
        subject: Row(
          children: [
            chevron,
            const SizedBox(width: 6),
            Expanded(child: subjectName),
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

    final inset = narrow ? 14.0 : 17.0;
    const radius = WebPanel.radius;
    return GlassSurface(
      radius: radius,
      accent: open ? p.accent.withValues(alpha: 0.4) : null,
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              borderRadius: open
                  ? const BorderRadius.vertical(top: Radius.circular(22))
                  : radius,
              hoverColor: p.sunken,
              onTap: onTap,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset, vertical: 14),
                child: row,
              ),
            ),
          ),
          AnimatedSize(
            duration: animationDuration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: open
                ? Padding(
                    padding: EdgeInsets.fromLTRB(inset, 0, inset, inset),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Hairline(),
                        const SizedBox(height: 14),
                        _SubjectDetail(
                          report: r,
                          subject: s,
                          a: a,
                          t: t,
                          target: target,
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// What opens under a ledger row: the advice in full, the next days the
/// subject could be skipped, and its register marks.
class _SubjectDetail extends StatefulWidget {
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
  State<_SubjectDetail> createState() => _SubjectDetailState();
}

class _SubjectDetailState extends State<_SubjectDetail> {
  (WebReport, int?, int, int, double, DateTime)? _skipKey;
  SkipPlan _skip = SkipPlan.empty;

  SkipPlan _skipFor(WebReport report, Subject subject, int a, int t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final key = (report, subject.id, a, t, subject.requiredPercent, today);
    if (_skipKey != key) {
      _skip = report.hasDailyRecords && !report.isJunior
          ? computeSkipPlan(
              history: report.history[subject.id] ?? const [],
              attended: a,
              total: t,
              requiredPercent: subject.requiredPercent,
              today: now,
            )
          : SkipPlan.empty;
      _skipKey = key;
    }
    return _skip;
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final subject = widget.subject;
    final a = widget.a;
    final t = widget.t;
    final target = widget.target;
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final lectures = report.sortedLecturesBySubject[subject.id] ?? const [];
    final recent = lectures.length > 40
        ? lectures.sublist(lectures.length - 40)
        : lectures;
    final skip = _skipFor(report, subject, a, t);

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
                    : AppTooltip(
                        glass: true,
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

    final advice = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.sunken,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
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
      ),
    );

    return narrow
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [advice, const SizedBox(height: 18), marks],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 4, child: advice),
              const SizedBox(width: 24),
              Expanded(flex: 6, child: marks),
            ],
          );
  }
}
