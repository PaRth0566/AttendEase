import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import '../../widgets/app_time_picker.dart';
import 'web_app_shell.dart';
import 'web_ui.dart';

/// The weekly timetable the report implies: which subject sits in which slot
/// on each weekday. It is the same timetable the calendar's simulation and the
/// dashboard's projection use, so what you see here is what they assume.
class WebTimetablePage extends StatelessWidget {
  const WebTimetablePage({super.key});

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
                title: 'No timetable to show',
                message:
                    'This report was summarised by AI and only has totals. Add '
                    'an SVKM / Mithibai SAP report to see your weekly timetable.',
              ),
            ],
          );
        }
        return _TimetableBody(key: ValueKey(r.uploadedAt), report: r);
      },
    );
  }
}

/// One weekday's lectures, in time order.
class _DayColumn {
  final int weekday;
  final List<WebLecture> lectures;
  const _DayColumn(this.weekday, this.lectures);
}

class _TimetableBody extends StatefulWidget {
  final WebReport report;
  const _TimetableBody({super.key, required this.report});

  @override
  State<_TimetableBody> createState() => _TimetableBodyState();
}

class _TimetableBodyState extends State<_TimetableBody> {
  bool _editing = false;

  /// The week being edited. Lives here, not in the editor, so the pinned
  /// action bar can save it.
  Map<int, List<TimetableSlot>> _draft = {};

  static const _barHeight = 72.0;

  void _startEditing() {
    _draft = {
      for (var wd = DateTime.monday; wd <= DateTime.sunday; wd++)
        wd: List.of(report.weeklySlots[wd] ?? const <TimetableSlot>[]),
    };
    setState(() => _editing = true);
  }

  WebReport get report => widget.report;

  List<_DayColumn> _columns() {
    final out = <_DayColumn>[];
    for (var wd = DateTime.monday; wd <= DateTime.sunday; wd++) {
      final ls = report.expectedOn(_timetableDay(wd));
      if (ls.isNotEmpty) out.add(_DayColumn(wd, ls));
    }
    return out;
  }

  Future<void> _save() async {
    final saved = await finishWebReportEdit(
      context,
      WebReportStore.instance.setTimetable({
        for (final e in _draft.entries)
          e.key: [...e.value]
            ..sort((a, b) => a.minuteOfDay.compareTo(b.minuteOfDay)),
      }),
      success: 'Timetable saved.',
    );
    if (!mounted || !saved) return;
    setState(() => _editing = false);
  }

  Future<void> _reset() async {
    final ok = await confirmWeb(
      context,
      title: 'Go back to the detected timetable?',
      message:
          'Your edits are dropped and the week is worked out from your report '
          'again. Simulated lectures that no longer fit are cleared.',
      confirmLabel: 'Reset',
    );
    if (!ok || !mounted) return;
    final saved = await finishWebReportEdit(
      context,
      WebReportStore.instance.setTimetable(null),
      success: 'Timetable reset.',
    );
    if (!mounted || !saved) return;
    setState(() => _editing = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = AppBreakpoints.widthOf(context);
    final stackActions = width < 166 + 166 * scale;
    final inlineReset = !narrow && scale <= 1.6;
    final cols = _editing ? const <_DayColumn>[] : _columns();
    final save = WebButton(label: 'Save timetable', onPressed: _save);
    final cancel = WebButton.secondary(
      label: 'Cancel',
      onPressed: () => setState(() => _editing = false),
    );

    final page = WebPageScaffold(
      maxWidth: _editing ? 760 : 1240,
      bottomExtra: _editing ? (stackActions ? 184 : _barHeight + 12) : 0,
      children: [
        WebScreenHeading(
          title: _editing ? 'Edit timetable' : 'Timetable',
          description: _editing
              ? 'Add, move or remove lectures. Your plans and forecasts use this schedule.'
              : 'Your weekly schedule for planning and attendance forecasts.',
          action: _editing
              ? null
              : WebButton.secondary(
                  label: 'Edit timetable',
                  icon: Icons.edit_outlined,
                  compact: true,
                  onPressed: _startEditing,
                ),
        ),
        SizedBox(height: narrow ? 18 : 26),
        if (_editing) ...[
          WebPanel(
            padding: EdgeInsets.all(narrow ? 14 : 20),
            child: _Editor(report: report, draft: _draft),
          ),
          if (!inlineReset && report.hasCustomTimetable) ...[
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: WebButton.secondary(
                label: 'Reset to detected timetable',
                onPressed: _reset,
              ),
            ),
          ],
        ] else if (cols.isEmpty)
          const WebEmptyState(
            title: 'No timetable yet',
            message:
                'The planner needs a few weeks of lectures to learn your timetable.',
          )
        else ...[
          _Summary(report: report, columns: cols),
          const SizedBox(height: 16),
          if (narrow || !_WeekGrid.fits(context, report, cols))
            _DayList(report: report, columns: cols)
          else
            WebPanel(
              padding: const EdgeInsets.all(16),
              child: _WeekGrid(report: report, columns: cols),
            ),
        ],
      ],
    );
    if (!_editing) return page;

    // Pinned to the bottom of the page body, above the shell's navigation dock.
    return Stack(
      children: [
        page,
        Positioned(
          left: 12,
          right: 12,
          bottom: MediaQuery.paddingOf(context).bottom + 12,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: GlassSurface(
                depth: GlassDepth.bar,
                radius: BorderRadius.circular(_barHeight / 2),
                child: Container(
                  constraints: const BoxConstraints(minHeight: _barHeight),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: stackActions
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [save, cancel],
                        )
                      : Row(
                          children: [
                            save,
                            const SizedBox(width: 12),
                            cancel,
                            const Spacer(),
                            if (inlineReset && report.hasCustomTimetable)
                              WebLink(
                                label: 'Reset to detected',
                                size: 13.5,
                                color: p.muted,
                                onTap: _reset,
                              ),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Week grid (tablet and desktop) ──────────────────────────────────────────

class _WeekGrid extends StatelessWidget {
  final WebReport report;
  final List<_DayColumn> columns;
  const _WeekGrid({required this.report, required this.columns});

  static const _timeW = 84.0;
  static const _padding = EdgeInsets.fromLTRB(10, 12, 10, 12);

  static TextStyle _subjectStyle(Color color) =>
      sans(13.5, color, weight: FontWeight.w500, height: 1.35);

  // Switch to the day list when a column would split a subject mid-word.
  static bool fits(
    BuildContext context,
    WebReport report,
    List<_DayColumn> columns,
  ) {
    final available =
        (AppBreakpoints.widthOf(context) -
                2 * AppBreakpoints.webGutter(context))
            .clamp(0.0, 1240.0);
    final cell =
        (available - 32 - _timeW) / columns.length - _padding.horizontal;
    final scaler = MediaQuery.textScalerOf(context);
    if (cell < scaler.scale(74)) return false;
    final ids = {
      for (final day in columns)
        for (final l in day.lectures) l.subjectId,
    };
    for (final id in ids) {
      final text = TextPainter(
        text: TextSpan(
          text: report.subjectName(id),
          style: _subjectStyle(WebPalette.of(context).ink),
        ),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout();
      final needed = text.minIntrinsicWidth.ceil();
      text.dispose();
      if (needed > cell) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final today = DateTime.now().weekday;

    // minuteOfDay -> display time; slots without a time sort first as "—".
    final slots = <int, String>{};
    final byTime = <(int, int), List<WebLecture>>{};
    for (final c in columns) {
      for (final l in c.lectures) {
        (byTime[(c.weekday, l.minuteOfDay)] ??= []).add(l);
        slots[l.minuteOfDay] ??= l.time.isEmpty ? '—' : shortTime(l.time);
      }
    }
    final minutes = slots.keys.toList()..sort();

    Widget head(_DayColumn c) => Expanded(
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        decoration: c.weekday == today
            ? BoxDecoration(
                border: Border(bottom: BorderSide(color: p.accent, width: 2)),
              )
            : null,
        child: Text(
          DateFormat('EEE').format(_timetableDay(c.weekday)).toUpperCase(),
          style: caps(c.weekday == today ? p.accent : p.muted),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: _timeW,
              child: Text('TIME', style: caps(p.muted)),
            ),
            for (final c in columns) head(c),
          ],
        ),
        const Hairline(strong: true),
        for (final m in minutes) ...[
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: _timeW,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      slots[m]!,
                      style: sans(12.5, p.muted, tabular: true),
                    ),
                  ),
                ),
                for (final c in columns)
                  Expanded(
                    child: Container(
                      padding: _padding,
                      color: c.weekday == today ? p.accentSoft : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final l
                              in byTime[(c.weekday, m)] ?? const <WebLecture>[])
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                report.subjectName(l.subjectId),
                                style: _subjectStyle(p.ink),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Hairline(),
        ],
      ],
    );
  }
}

// ── Day list (phone) ────────────────────────────────────────────────────────

class _DayList extends StatefulWidget {
  final WebReport report;
  final List<_DayColumn> columns;
  const _DayList({required this.report, required this.columns});

  @override
  State<_DayList> createState() => _DayListState();
}

class _DayListState extends State<_DayList> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final today = DateTime.now().weekday;
    final columns = widget.columns;
    final selected = columns.any((day) => day.weekday == _selected)
        ? _selected
        : null;
    final visibleDays = selected == null
        ? columns
        : columns.where((day) => day.weekday == selected);

    Widget filterChip(int? weekday, String label) => WebChoiceChip(
      label: label,
      selected: selected == weekday,
      onSelected: (_) => setState(() => _selected = weekday),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassFlow(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IntrinsicWidth(child: filterChip(null, 'All days')),
              ),
              const SizedBox(height: 8),
              WebControlGrid(
                minItemWidth: 44,
                children: [
                  for (final day in columns)
                    filterChip(
                      day.weekday,
                      DateFormat('EEE').format(_timetableDay(day.weekday)),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassReveal(
          id: _selected,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final c in visibleDays) ...[
                WebPanel(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            DateFormat('EEEE').format(_timetableDay(c.weekday)),
                            style: display(18, p.ink, weight: FontWeight.w700),
                          ),
                          if (c.weekday == today)
                            Text(
                              'Today',
                              style: sans(
                                12,
                                p.accent,
                                weight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (final l in c.lectures) ...[
                        const Hairline(),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width:
                                    76 *
                                    (MediaQuery.textScalerOf(
                                              context,
                                            ).scale(12.5) /
                                            12.5)
                                        .clamp(1.0, 1.6),
                                child: Text(
                                  l.time.isEmpty ? '—' : shortTime(l.time),
                                  style: sans(
                                    12.5,
                                    p.muted,
                                    tabular: true,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  widget.report.subjectName(l.subjectId),
                                  style: sans(
                                    14,
                                    p.ink,
                                    weight: FontWeight.w500,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// The sample week begins on a Monday.
DateTime _timetableDay(int weekday) => DateTime(2024, 1, weekday);

// ── Summary ─────────────────────────────────────────────────────────────────

class _Summary extends StatelessWidget {
  final WebReport report;
  final List<_DayColumn> columns;
  const _Summary({required this.report, required this.columns});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final perWeek = columns.fold<int>(0, (n, c) => n + c.lectures.length);
    return WebPanel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          Text(
            '$perWeek lecture${perWeek == 1 ? '' : 's'} across '
            '${columns.length} day${columns.length == 1 ? '' : 's'} each week',
            style: sans(13, p.ink, weight: FontWeight.w600),
          ),
          Text(
            report.hasCustomTimetable
                ? 'Custom timetable'
                : 'Detected from report',
            style: sans(13, p.muted),
          ),
        ],
      ),
    );
  }
}

// ── Editor ──────────────────────────────────────────────────────────────────

String _formatTime(TimeOfDay t) {
  final h = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m:00 ${t.period == DayPeriod.am ? 'AM' : 'PM'}';
}

TimeOfDay? _parseTime(String t) {
  final m = RegExp(
    r'(\d{1,2}):(\d{2})(?::\d{2})?\s*([AP]M)',
    caseSensitive: false,
  ).firstMatch(t);
  if (m == null) return null;
  var h = int.parse(m.group(1)!) % 12;
  if (m.group(3)!.toUpperCase() == 'PM') h += 12;
  return TimeOfDay(hour: h, minute: int.parse(m.group(2)!));
}

class _Editor extends StatefulWidget {
  final WebReport report;

  /// Mutated in place; the page's pinned bar saves it.
  final Map<int, List<TimetableSlot>> draft;

  const _Editor({required this.report, required this.draft});

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  Map<int, List<TimetableSlot>> get _draft => widget.draft;

  Future<void> _pickTime(int wd, int i) async {
    final slot = _draft[wd]![i];
    final picked = await showAppTimePicker(
      context: context,
      initialTime: _parseTime(slot.time) ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (!mounted || picked == null) return;
    setState(
      () => _draft[wd]![i] = TimetableSlot(slot.subjectId, _formatTime(picked)),
    );
  }

  void _add(int wd) {
    final subjects = widget.report.subjects;
    if (subjects.isEmpty) return;
    final list = _draft[wd]!;
    // Start one hour after the day's last lecture, or at 9:00.
    final last = list.isEmpty ? null : _parseTime(list.last.time);
    final next = last == null
        ? const TimeOfDay(hour: 9, minute: 0)
        : TimeOfDay(hour: (last.hour + 1) % 24, minute: last.minute);
    setState(
      () => list.add(TimetableSlot(subjects.first.id!, _formatTime(next))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = widget.report;

    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final stacked = AppBreakpoints.widthOf(context) < 100 + 280 * scale;
    final subjectIds = {for (final s in r.subjects) s.id};
    Widget row(int wd, int i) {
      final slot = _draft[wd]![i];
      final timeBtn = InkWell(
        onTap: () => _pickTime(wd, i),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 92 * scale.clamp(1, 2),
          constraints: const BoxConstraints(minHeight: 40),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: p.ruleStrong),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            slot.time.isEmpty ? 'Set time' : shortTime(slot.time),
            style: sans(13, slot.time.isEmpty ? p.muted : p.ink, tabular: true),
          ),
        ),
      );
      final subject = DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          isExpanded: true,
          value: subjectIds.contains(slot.subjectId) ? slot.subjectId : null,
          dropdownColor: p.raised,
          style: sans(14, p.ink, weight: FontWeight.w500),
          items: [
            for (final s in r.subjects)
              DropdownMenuItem(
                value: s.id,
                child: Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (id) {
            if (id == null) return;
            setState(() => _draft[wd]![i] = TimetableSlot(id, slot.time));
          },
        ),
      );
      final controls = Row(
        children: [
          timeBtn,
          if (stacked)
            const Spacer()
          else ...[
            const SizedBox(width: 12),
            Expanded(child: subject),
          ],
          AppTooltipIconButton(
            glass: true,
            tooltip: 'Remove lecture',
            onPressed: () => setState(() => _draft[wd]!.removeAt(i)),
            icon: Icon(Icons.close_rounded, size: 20, color: p.muted),
          ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: stacked ? Column(children: [controls, subject]) : controls,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var wd = DateTime.monday; wd <= DateTime.sunday; wd++) ...[
          Text(
            DateFormat('EEEE').format(_timetableDay(wd)).toUpperCase(),
            style: caps(p.muted),
          ),
          const SizedBox(height: 8),
          const Hairline(strong: true),
          if (_draft[wd]!.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text('No lectures.', style: sans(13.5, p.faint)),
            )
          else
            for (var i = 0; i < _draft[wd]!.length; i++) ...[
              row(wd, i),
              const Hairline(),
            ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: WebLink(
              label: 'Add lecture',
              size: 13.5,
              onTap: () => _add(wd),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ],
    );
  }
}
