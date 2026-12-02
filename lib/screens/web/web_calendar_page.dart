import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import 'web_app_shell.dart';
import 'web_ui.dart';

/// Every lecture in the report, as a month grid or as a register (subjects ×
/// days), with a day panel for review and local corrections.
class WebCalendarPage extends StatelessWidget {
  const WebCalendarPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: WebReportStore.instance,
      builder: (context, _) {
        final r = WebReportStore.instance.report;
        if (r == null) return const SizedBox.shrink();
        if (!r.hasDailyRecords) {
          return const WebPageScaffold(
            children: [
              WebEmptyState(
                title: 'No daily records in this report',
                message:
                    'This report was summarised by AI and only has totals. Add '
                    'an SVKM / Mithibai SAP report to see every lecture here.',
              ),
            ],
          );
        }
        return _CalendarBody(key: ValueKey(r.uploadedAt), report: r);
      },
    );
  }
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

String _key(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

enum _View { month, register }

class _CalendarBody extends StatefulWidget {
  final WebReport report;
  const _CalendarBody({super.key, required this.report});

  @override
  State<_CalendarBody> createState() => _CalendarBodyState();
}

class _CalendarBodyState extends State<_CalendarBody> {
  late DateTime _month; // first of the visible month
  late DateTime _selected;
  late DateTime _firstMonth;
  late DateTime _lastMonth;
  _View _view = _View.month;

  @override
  void initState() {
    super.initState();
    final days =
        widget.report.lectures
            .where((l) => !l.simulated)
            .map((l) => l.day)
            .whereType<DateTime>()
            .toList()
          ..sort();
    final today = _dateOnly(DateTime.now());
    final first = days.isEmpty ? today : days.first;
    final last = days.isEmpty ? today : days.last;
    _firstMonth = DateTime(first.year, first.month);
    final end = today.isAfter(last) ? today : last;
    // Two months of headroom to plan ("simulate") lectures ahead.
    _lastMonth = DateTime(end.year, end.month + 2);
    // Open on the most recent lecture: that is the day most worth checking.
    _selected = last;
    _month = DateTime(last.year, last.month);
  }

  Map<String, List<WebLecture>> get _byDay {
    final out = <String, List<WebLecture>>{};
    for (final l in widget.report.lectures) {
      (out[l.baseDate] ??= []).add(l);
    }
    for (final list in out.values) {
      list.sort((a, b) => a.minuteOfDay.compareTo(b.minuteOfDay));
    }
    return out;
  }

  void _shiftMonth(int delta) {
    final next = DateTime(_month.year, _month.month + delta);
    if (next.isBefore(_firstMonth) || next.isAfter(_lastMonth)) return;
    final lastDay = DateTime(next.year, next.month + 1, 0).day;
    setState(() {
      _month = next;
      _selected = DateTime(
        next.year,
        next.month,
        _selected.day.clamp(1, lastDay),
      );
    });
  }

  void _select(DateTime d) {
    setState(() {
      _selected = _dateOnly(d);
      if (d.month != _month.month || d.year != _month.year) {
        _month = DateTime(d.year, d.month);
      }
    });
    // On a phone the day panel would sit a full grid's height below the tap;
    // bring the day up in a sheet instead.
    if (AppBreakpoints.isWebMobile(context)) _openDaySheet(_dateOnly(d));
  }

  void _openDaySheet(DateTime day) {
    showWebSheet<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        // Rebuilds as lectures are marked, so the sheet stays live.
        listenable: WebReportStore.instance,
        builder: (ctx, _) {
          final r = WebReportStore.instance.report;
          if (r == null) return const SizedBox.shrink();
          final key = _key(day);
          final lectures = r.lectures.where((l) => l.baseDate == key).toList()
            ..sort((a, b) => a.minuteOfDay.compareTo(b.minuteOfDay));
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            child: _DayPanel(
              day: day,
              lectures: lectures,
              report: r,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final byDay = _byDay;
    final wide = AppBreakpoints.isWebDesktop(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final canPrev = _month.isAfter(_firstMonth);
    final canNext = _month.isBefore(_lastMonth);

    final monthNavigation = Row(
      mainAxisSize: narrow ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Flexible(
          fit: narrow ? FlexFit.tight : FlexFit.loose,
          child: Text(
            DateFormat('MMMM yyyy').format(_month),
            style: display(
              narrow ? 22 : 27,
              p.ink,
              weight: FontWeight.w700,
              spacing: -.6,
              height: 1.2,
            ),
          ),
        ),
        const SizedBox(width: 10),
        _Arrow(
          icon: Icons.chevron_left_rounded,
          tooltip: 'Previous month',
          onTap: canPrev ? () => _shiftMonth(-1) : null,
        ),
        const SizedBox(width: 6),
        _Arrow(
          icon: Icons.chevron_right_rounded,
          tooltip: 'Next month',
          onTap: canNext ? () => _shiftMonth(1) : null,
        ),
      ],
    );

    final viewControls = Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: narrow ? WrapAlignment.spaceBetween : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: p.sunken,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ViewTab(
                  label: 'Month',
                  selected: _view == _View.month,
                  onTap: () => setState(() => _view = _View.month),
                ),
                _ViewTab(
                  label: 'Register',
                  selected: _view == _View.register,
                  onTap: () => setState(() => _view = _View.register),
                ),
              ],
            ),
          ),
        ),
        WebButton.secondary(
          label: 'Today',
          compact: true,
          onPressed: () => _select(DateTime.now()),
        ),
      ],
    );

    final toolbar = narrow
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              monthNavigation,
              const SizedBox(height: 12),
              viewControls,
            ],
          )
        : Wrap(
            spacing: 16,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [monthNavigation, viewControls],
          );

    final main = _view == _View.month
        ? _MonthGrid(
            month: _month,
            selected: _selected,
            byDay: byDay,
            onSelect: _select,
          )
        : _Register(
            month: _month,
            selected: _selected,
            byDay: byDay,
            report: widget.report,
            onSelect: _select,
          );

    final panel = _DayPanel(
      day: _selected,
      lectures: byDay[_key(_selected)] ?? const [],
      report: widget.report,
    );

    final calendar = WebPanel(
      padding: EdgeInsets.all(narrow ? 12 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          toolbar,
          const SizedBox(height: 18),
          main,
          if (narrow) ...[
            const SizedBox(height: 12),
            Text('Tap a day to view its lectures.', style: sans(13, p.muted)),
          ],
          const SizedBox(height: 18),
          _MonthTotals(month: _month, byDay: byDay),
        ],
      ),
    );

    return WebPageScaffold(
      maxWidth: 1240,
      children: [
        const WebScreenHeading(
          title: 'Calendar',
          description:
              'Review your attendance by date or simulate a future day.',
        ),
        SizedBox(height: narrow ? 18 : 26),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 8, child: calendar),
              const SizedBox(width: 20),
              Expanded(flex: 4, child: WebPanel(child: panel)),
            ],
          )
        else ...[
          calendar,
          if (!narrow) ...[const SizedBox(height: 18), WebPanel(child: panel)],
        ],
      ],
    );
  }
}

class _Arrow extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  const _Arrow({required this.icon, required this.tooltip, this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = webNarrow(context);
    final button = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: narrow ? 40 : 34,
        height: narrow ? 40 : 34,
        decoration: BoxDecoration(
          border: Border.all(color: onTap == null ? p.rule : p.ruleStrong),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 20, color: onTap == null ? p.rule : p.ink),
      ),
    );
    return AppTooltip(glass: true, message: tooltip, child: button);
  }
}

class _ViewTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _ViewTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? p.raised : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: sans(
              13,
              selected ? p.accent : p.muted,
              weight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Month grid ──────────────────────────────────────────────────────────────

class _MonthGrid extends StatelessWidget {
  final DateTime month;
  final DateTime selected;
  final Map<String, List<WebLecture>> byDay;
  final ValueChanged<DateTime> onSelect;

  const _MonthGrid({
    required this.month,
    required this.selected,
    required this.byDay,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final first = DateTime(month.year, month.month);
    // Use calendar dates rather than 24-hour increments across clock changes.
    final firstCellDay = 2 - first.weekday;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final weeks = ((first.weekday - 1 + daysInMonth) / 7).ceil();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final d in const [
              'MON',
              'TUE',
              'WED',
              'THU',
              'FRI',
              'SAT',
              'SUN',
            ])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 8),
                  child: Text(
                    narrow ? d.substring(0, 1) : d,
                    style: caps(p.faint),
                  ),
                ),
              ),
          ],
        ),
        Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: p.ruleStrong),
              left: BorderSide(color: p.rule),
            ),
          ),
          child: Column(
            children: [
              for (var w = 0; w < weeks; w++)
                Row(
                  children: [
                    for (var c = 0; c < 7; c++)
                      Expanded(
                        child: Builder(
                          builder: (context) {
                            final d = DateTime(
                              month.year,
                              month.month,
                              firstCellDay + w * 7 + c,
                            );
                            return _Cell(
                              date: d,
                              inMonth: d.month == month.month,
                              selected: _dateOnly(d) == selected,
                              lectures: byDay[_key(d)] ?? const [],
                              onTap: () => onSelect(d),
                            );
                          },
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Cell extends StatefulWidget {
  final DateTime date;
  final bool inMonth;
  final bool selected;
  final List<WebLecture> lectures;
  final VoidCallback onTap;

  const _Cell({
    required this.date,
    required this.inMonth,
    required this.selected,
    required this.lectures,
    required this.onTap,
  });

  @override
  State<_Cell> createState() => _CellState();
}

class _CellState extends State<_Cell> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final ls = widget.lectures;
    final isToday = _dateOnly(widget.date) == _dateOnly(DateTime.now());
    final maxMarks = narrow ? 3 : 8;
    final absent = ls.where((l) => l.status == 'A').length;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: narrow ? 62 : 96,
          padding: EdgeInsets.all(narrow ? 5 : 8),
          decoration: BoxDecoration(
            color: widget.selected
                ? p.accentSoft
                : (_hover ? p.sunken : Colors.transparent),
            border: Border(
              right: BorderSide(color: p.rule),
              bottom: BorderSide(color: p.rule),
            ),
          ),
          foregroundDecoration: widget.selected
              ? BoxDecoration(border: Border.all(color: p.accent, width: 1.5))
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.only(bottom: 1),
                    decoration: isToday
                        ? BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: p.ink, width: 2),
                            ),
                          )
                        : null,
                    child: Text(
                      '${widget.date.day}',
                      style: display(
                        narrow ? 16 : 18,
                        !widget.inMonth
                            ? p.rule
                            : (ls.isEmpty ? p.faint : p.ink),
                        weight: FontWeight.w600,
                        height: 1,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (absent > 0 && !narrow)
                    Text(
                      '$absent absent',
                      style: sans(10.5, p.bad, weight: FontWeight.w600),
                    ),
                ],
              ),
              const Spacer(),
              if (ls.isNotEmpty && widget.inMonth)
                Wrap(
                  spacing: 1,
                  runSpacing: 1,
                  children: [
                    for (final l in ls.take(maxMarks))
                      WebMark(
                        status: l.status,
                        size: narrow ? 12 : 15,
                        simulated: l.simulated,
                      ),
                    if (ls.length > maxMarks)
                      Padding(
                        padding: const EdgeInsets.only(left: 2),
                        child: Text(
                          '+${ls.length - maxMarks}',
                          style: sans(10, p.muted, weight: FontWeight.w600),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Register ────────────────────────────────────────────────────────────────

/// The paper register: one row per subject, one column per lecture day.
class _Register extends StatelessWidget {
  final DateTime month;
  final DateTime selected;
  final Map<String, List<WebLecture>> byDay;
  final WebReport report;
  final ValueChanged<DateTime> onSelect;

  const _Register({
    required this.month,
    required this.selected,
    required this.byDay,
    required this.report,
    required this.onSelect,
  });

  static const _col = 30.0;
  static const _rowH = 40.0;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final nameW = narrow ? 128.0 : 200.0;

    final days =
        byDay.keys
            .map(DateTime.tryParse)
            .whereType<DateTime>()
            .where((d) => d.year == month.year && d.month == month.month)
            .toList()
          ..sort();
    if (days.isEmpty) {
      return const WebEmptyState(
        title: 'No lectures this month',
        message: 'Use the arrows to move to a month with lectures.',
      );
    }

    // Subject → day key → that day's lectures.
    final cells = <int, Map<String, List<WebLecture>>>{};
    for (final d in days) {
      final k = _key(d);
      for (final l in byDay[k]!) {
        ((cells[l.subjectId] ??= {})[k] ??= []).add(l);
      }
    }
    final subjects = report.subjects.where((s) => cells.containsKey(s.id));

    double monthPct(int id) {
      var a = 0, t = 0;
      for (final ls in cells[id]!.values) {
        for (final l in ls) {
          if (l.status == 'P') a++;
          if (l.status == 'P' || l.status == 'A') t++;
        }
      }
      return percentOf(a, t);
    }

    Widget headerCell(DateTime d) {
      final sel = d == selected;
      return GestureDetector(
        onTap: () => onSelect(d),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            width: _col,
            height: 46,
            color: sel ? p.sunken : null,
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  DateFormat('E').format(d).substring(0, 1),
                  style: caps(p.faint),
                ),
                const SizedBox(height: 2),
                Text(
                  '${d.day}',
                  style: sans(
                    12.5,
                    sel ? p.ink : p.muted,
                    weight: sel ? FontWeight.w700 : FontWeight.w500,
                    tabular: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final table = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: nameW,
              child: Text('SUBJECT', style: caps(p.faint)),
            ),
            for (final d in days) headerCell(d),
            SizedBox(
              width: 64,
              child: Text(
                'MONTH',
                textAlign: TextAlign.right,
                style: caps(p.faint),
              ),
            ),
          ],
        ),
        Container(
          height: 1,
          width: nameW + days.length * _col + 64,
          color: p.ruleStrong,
        ),
        for (final s in subjects) ...[
          SizedBox(
            height: _rowH,
            child: Row(
              children: [
                SizedBox(
                  width: nameW,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Text(
                      s.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(13.5, p.ink),
                    ),
                  ),
                ),
                for (final d in days)
                  GestureDetector(
                    onTap: () => onSelect(d),
                    child: Container(
                      width: _col,
                      height: _rowH,
                      color: d == selected ? p.sunken : null,
                      alignment: Alignment.center,
                      child: _RegisterCell(lectures: cells[s.id]![_key(d)]),
                    ),
                  ),
                SizedBox(
                  width: 64,
                  child: Text(
                    '${monthPct(s.id!).toStringAsFixed(0)}%',
                    textAlign: TextAlign.right,
                    style: sans(
                      13.5,
                      monthPct(s.id!) < s.requiredPercent ? p.bad : p.ink,
                      weight: FontWeight.w600,
                      tabular: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            height: 1,
            width: nameW + days.length * _col + 64,
            color: p.rule,
          ),
        ],
      ],
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: table,
    );
  }
}

class _RegisterCell extends StatelessWidget {
  final List<WebLecture>? lectures;
  const _RegisterCell({this.lectures});

  @override
  Widget build(BuildContext context) {
    final ls = lectures;
    if (ls == null || ls.isEmpty) return const SizedBox.shrink();
    if (ls.length == 1) {
      return WebMark(
        status: ls.first.status,
        size: 20,
        simulated: ls.first.simulated,
      );
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final l in ls.take(2))
          WebMark(status: l.status, size: 15, simulated: l.simulated),
      ],
    );
  }
}

// ── Totals ──────────────────────────────────────────────────────────────────

class _MonthTotals extends StatelessWidget {
  final DateTime month;
  final Map<String, List<WebLecture>> byDay;
  const _MonthTotals({required this.month, required this.byDay});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final counts = {'P': 0, 'A': 0, 'NU': 0, 'NC': 0};
    byDay.forEach((k, ls) {
      final d = DateTime.tryParse(k);
      if (d == null || d.month != month.month || d.year != month.year) return;
      for (final l in ls) {
        counts[l.status] = (counts[l.status] ?? 0) + 1;
      }
    });
    final held = counts['P']! + counts['A']!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Hairline(),
        const SizedBox(height: 14),
        Wrap(
          spacing: 26,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final s in const ['P', 'A', 'NU', 'NC'])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WebMark(status: s, size: 18),
                  const SizedBox(width: 6),
                  Text('${statusWord(s)} ', style: sans(13, p.muted)),
                  Text(
                    '${counts[s]}',
                    style: sans(
                      13,
                      p.ink,
                      weight: FontWeight.w600,
                      tabular: true,
                    ),
                  ),
                ],
              ),
            if (held > 0)
              Text(
                '${DateFormat('MMMM').format(month)}: '
                '${percentOf(counts['P']!, held).toStringAsFixed(1)}%',
                style: sans(13, p.ink, weight: FontWeight.w600),
              ),
          ],
        ),
      ],
    );
  }
}

// ── Day panel ───────────────────────────────────────────────────────────────

class _DayPanel extends StatelessWidget {
  final DateTime day;
  final List<WebLecture> lectures;
  final WebReport report;

  const _DayPanel({
    required this.day,
    required this.lectures,
    required this.report,
  });

  Future<void> _markAll(BuildContext context, String status) async {
    final word = status == 'P' ? 'present' : 'absent';
    final targets = lectures
        .where(
          (l) =>
              (l.status == 'P' || l.status == 'A' || l.status == 'NU') &&
              l.status != status,
        )
        .toList();
    if (targets.isEmpty) return;
    final ok = await confirmWeb(
      context,
      title: 'Mark the whole day $word?',
      message:
          '${targets.length} lecture${targets.length == 1 ? '' : 's'} on '
          '${DateFormat('EEEE d MMMM').format(day)} will be marked $word.',
      confirmLabel: 'Mark $word',
    );
    if (!ok || !context.mounted) return;
    await finishWebReportEdit(
      context,
      WebReportStore.instance.setLecturesStatus(targets, status),
      success: 'Marked $word.',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (report.canSimulate(day)) {
      return _SimulationPanel(day: day, report: report);
    }
    final p = WebPalette.of(context);
    final present = lectures.where((l) => l.status == 'P').length;
    final editable = lectures.any(
      (l) => l.status == 'P' || l.status == 'A' || l.status == 'NU',
    );
    final isFuture = _dateOnly(day).isAfter(_dateOnly(DateTime.now()));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          DateFormat('EEEE').format(day).toUpperCase(),
          style: caps(p.muted),
        ),
        const SizedBox(height: 6),
        Text(
          DateFormat('d MMMM').format(day),
          style: display(26, p.ink, weight: FontWeight.w600, height: 1.1),
        ),
        const SizedBox(height: 8),
        Text(
          lectures.isEmpty
              ? (isFuture ? 'Hasn\'t happened yet.' : 'No lectures recorded.')
              : '${lectures.length} lecture${lectures.length == 1 ? '' : 's'}, $present present',
          style: sans(13.5, p.muted),
        ),
        const SizedBox(height: 18),
        if (lectures.isNotEmpty) ...[
          const Hairline(),
          for (final l in lectures) ...[
            _LectureRow(lecture: l, report: report),
            const Hairline(),
          ],
          if (editable) ...[
            SizedBox(height: webNarrow(context) ? 20 : 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                WebButton.secondary(
                  label: 'Mark all present',
                  compact: true,
                  onPressed: () => _markAll(context, 'P'),
                ),
                WebButton.secondary(
                  label: 'Mark all absent',
                  compact: true,
                  onPressed: () => _markAll(context, 'A'),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

class _LectureRow extends StatelessWidget {
  final WebLecture lecture;
  final WebReport report;
  const _LectureRow({required this.lecture, required this.report});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final l = lecture;
    final cancelled = l.status == 'NC';
    final narrow = webNarrow(context);
    final time = Text(
      l.time.isEmpty ? '—' : shortTime(l.time),
      style: sans(12.5, p.muted, tabular: true),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!narrow)
            SizedBox(
              width: 74,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: time,
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (narrow) ...[time, const SizedBox(height: 3)],
                Text(
                  report.subjectName(l.subjectId),
                  style: sans(
                    14,
                    cancelled ? p.faint : p.ink,
                    weight: FontWeight.w500,
                    height: 1.35,
                    decoration: cancelled ? TextDecoration.lineThrough : null,
                  ),
                ),
                if (l.status == 'NU' || cancelled || l.isEdited) ...[
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    children: [
                      if (l.status == 'NU')
                        Text(
                          'Not updated on the portal',
                          style: sans(12, p.warn, weight: FontWeight.w600),
                        ),
                      if (cancelled)
                        Text('Not conducted', style: sans(12, p.faint)),
                      if (l.isEdited) ...[
                        Text(
                          'Edited (was ${statusWord(l.originalStatus!).toLowerCase()})',
                          style: sans(12, p.muted),
                        ),
                        WebLink(
                          label: 'Undo',
                          size: 12,
                          onTap: () => finishWebReportEdit(
                            context,
                            WebReportStore.instance.setLectureStatus(
                              l,
                              l.originalStatus!,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (!cancelled) _Toggle(lecture: l),
        ],
      ),
    );
  }
}

/// P / A switch. Neither is lit while a lecture is "not updated".
class _Toggle extends StatelessWidget {
  final WebLecture lecture;
  const _Toggle({required this.lecture});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = webNarrow(context);
    Widget btn(String status) {
      final active = lecture.status == status;
      final c = p.statusColor(status);
      final button = InkWell(
        onTap: active
            ? null
            : () => finishWebReportEdit(
                context,
                WebReportStore.instance.setLectureStatus(lecture, status),
              ),
        borderRadius: BorderRadius.circular(4),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: narrow ? 42 : 30,
          height: narrow ? 40 : 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? c.withValues(alpha: 0.12) : Colors.transparent,
            border: Border.all(color: active ? c : p.rule),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            status,
            style: sans(13, active ? c : p.faint, weight: FontWeight.w700),
          ),
        ),
      );
      return AppTooltip(
        glass: true,
        message: status == 'P' ? 'Mark present' : 'Mark absent',
        child: button,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        btn('P'),
        SizedBox(width: narrow ? 6 : 4),
        btn('A'),
      ],
    );
  }
}

// ── Simulation ──────────────────────────────────────────────────────────────

/// A day after the report ends: lists the lectures this weekday normally
/// holds and lets the user mark how they expect it to go. Marked lectures are
/// saved as simulated and feed every number until cleared.
class _SimulationPanel extends StatelessWidget {
  final DateTime day;
  final WebReport report;

  const _SimulationPanel({
    required this.day,
    required this.report,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final store = WebReportStore.instance;
    final marked = {
      for (final l in report.lectures)
        if (l.simulated && l.baseDate == _key(day)) l.key: l,
    };
    final slots = report.expectedOn(day);
    final present = marked.values.where((l) => l.status == 'P').length;
    final weekday = DateFormat('EEEE').format(day);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(weekday.toUpperCase(), style: caps(p.muted)),
            const SizedBox(width: 10),
            Text('SIMULATION', style: caps(p.warn)),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          DateFormat('d MMMM').format(day),
          style: display(26, p.ink, weight: FontWeight.w600, height: 1.1),
        ),
        const SizedBox(height: 8),
        Text(
          slots.isEmpty
              ? 'No lectures are usually held on ${weekday}s.'
              : 'What if? Mark how you expect this day to go. Marked lectures '
                    'count toward every number until you clear them.',
          style: sans(13.5, p.muted, height: 1.5),
        ),
        if (slots.isNotEmpty) ...[
          const SizedBox(height: 18),
          const Hairline(),
          for (final slot in slots) ...[
            _SimRow(slot: slot, marked: marked[slot.key], report: report),
            const Hairline(),
          ],
          SizedBox(height: webNarrow(context) ? 20 : 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              WebButton.secondary(
                label: 'Mark all present',
                compact: true,
                onPressed: () =>
                    finishWebReportEdit(context, store.simulateAll(slots, 'P')),
              ),
              WebButton.secondary(
                label: 'Mark all absent',
                compact: true,
                onPressed: () =>
                    finishWebReportEdit(context, store.simulateAll(slots, 'A')),
              ),
              if (marked.isNotEmpty)
                WebButton.secondary(
                  label: 'Clear day',
                  compact: true,
                  onPressed: () => finishWebReportEdit(
                    context,
                    store.simulateAll(slots, null),
                  ),
                ),
            ],
          ),
          if (marked.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              '${marked.length} simulated, $present present.',
              style: sans(12.5, p.faint),
            ),
          ],
        ],
      ],
    );
  }
}

class _SimRow extends StatelessWidget {
  final WebLecture slot;
  final WebLecture? marked;
  final WebReport report;

  const _SimRow({
    required this.slot,
    required this.marked,
    required this.report,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = webNarrow(context);
    Widget btn(String status) {
      final active = marked?.status == status;
      final c = p.statusColor(status);
      final button = InkWell(
        // Tapping the lit button again takes the lecture back out of the
        // simulation.
        onTap: () => finishWebReportEdit(
          context,
          WebReportStore.instance.simulate(slot, active ? null : status),
        ),
        borderRadius: BorderRadius.circular(4),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: narrow ? 42 : 30,
          height: narrow ? 40 : 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? c.withValues(alpha: 0.10) : Colors.transparent,
            border: Border.all(color: active ? c : p.rule),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            status,
            style: sans(13, active ? c : p.faint, weight: FontWeight.w700),
          ),
        ),
      );
      if (narrow) return button;
      return AppTooltip(
        glass: true,
        message: active
            ? 'Unmark'
            : (status == 'P' ? 'Simulate present' : 'Simulate absent'),
        child: button,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 74,
            child: Text(
              slot.time.isEmpty ? '-' : shortTime(slot.time),
              style: sans(12.5, p.muted, tabular: true),
            ),
          ),
          Expanded(
            child: Text(
              report.subjectName(slot.subjectId),
              style: sans(
                14,
                marked == null ? p.muted : p.ink,
                weight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(width: 10),
          btn('P'),
          SizedBox(width: narrow ? 6 : 4),
          btn('A'),
        ],
      ),
    );
  }
}
