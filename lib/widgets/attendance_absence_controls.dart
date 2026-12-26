import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';

import '../theme/app_colors.dart';
import '../utils/attendance_absence.dart';
import 'app_overlays.dart';
import 'app_buttons.dart';
import 'glass_group.dart';

enum ForecastAbsenceMode {
  recurring,
  count,
  specific,
  range;

  bool get usesDates => this == specific || this == range;
}

class ForecastTermEndNotice extends StatelessWidget {
  const ForecastTermEndNotice({
    super.key,
    required this.confirmedEnd,
    required this.onPick,
    this.estimatedEnd,
    this.onReset,
  });

  final DateTime? confirmedEnd;
  final VoidCallback onPick;
  final DateTime? estimatedEnd;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final end = confirmedEnd;
    final format = DateFormat('d MMM yyyy');
    final status =
        theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    if (end != null) {
      return Material(
        color: theme.cardColor,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsetsDirectional.only(start: 14, end: 6),
          leading: Icon(
            Icons.event_available_outlined,
            color: colors.onSurfaceVariant,
          ),
          title: const Text('Tentative term end'),
          subtitle: Text(format.format(end)),
          onTap: onPick,
          trailing: GlassGroup(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (onReset != null)
                  IconButton(
                    tooltip: 'Use estimated date',
                    onPressed: onReset,
                    icon: const Icon(Icons.restart_alt_rounded, size: 20),
                  ),
                IconButton(
                  tooltip: 'Edit term end',
                  onPressed: onPick,
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final tint = Color.alphaBlend(
      status.danger.withValues(
        alpha: theme.brightness == Brightness.dark ? 0.13 : 0.06,
      ),
      theme.cardColor,
    );
    return Material(
      color: tint,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: Icon(Icons.event_outlined, color: status.onDangerContainer),
        title: Text(
          'Set your tentative term end date first',
          style: theme.textTheme.titleSmall?.copyWith(
            color: status.onDangerContainer,
          ),
        ),
        subtitle: Text(
          estimatedEnd == null
              ? 'Choose the last day you expect classes. Your forecast runs through that day.'
              : '${format.format(estimatedEnd!)} · Estimated\nChoose the last day you expect classes.',
        ),
        onTap: onPick,
        trailing: Icon(
          Icons.chevron_right_rounded,
          color: status.onDangerContainer,
        ),
      ),
    );
  }
}

class AttendanceAbsencePicker extends StatelessWidget {
  const AttendanceAbsencePicker({
    super.key,
    required this.rangeMode,
    required this.first,
    required this.end,
    required this.plan,
    required this.onChanged,
  });

  final bool rangeMode;
  final DateTime first;
  final DateTime? end;
  final AbsencePlan? plan;
  final ValueChanged<AbsencePlan?> onChanged;

  Future<void> _pick(BuildContext context, DateTime last) async {
    final next = await showAppDialog<AbsencePlan>(
      context: context,
      builder: (context) => AbsenceCalendarDialog(
        first: first,
        last: last,
        rangeMode: rangeMode,
        plan: plan,
      ),
    );
    if (context.mounted && next != null) onChanged(next.isEmpty ? null : next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = end;
    final canPick = last != null && !last.isBefore(first);
    final range = plan?.range;
    final selected = plan;
    final label = rangeMode ? 'Pick a date range' : 'Pick specific dates';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(
          rangeMode
              ? 'Choose the first and last day off. Both dates are included.'
              : 'Choose each day you’ll miss. We count the classes on those days.',
          style: theme.textTheme.bodySmall,
        ),
        if (last == null)
          Text(
            'Set the tentative term end date to pick absences.',
            style: theme.textTheme.bodySmall,
          )
        else if (!canPick)
          Text(
            'There are no future dates to pick. Check your term end date.',
            style: theme.textTheme.bodySmall,
          ),
        if (selected == null)
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              icon: const Icon(Icons.calendar_month_outlined, size: 18),
              onPressed: canPick ? () => _pick(context, last) : null,
              label: Text(label),
            ),
          )
        else
          Material(
            color: Color.alphaBlend(
              theme.colorScheme.primary.withValues(alpha: 0.07),
              theme.cardColor,
            ),
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsetsDirectional.only(
                start: 12,
                end: 10,
              ),
              leading: const Icon(Icons.calendar_month_outlined, size: 20),
              title: Text(
                range != null
                    ? 'Selected range'
                    : '${selected.dates.length} ${selected.dates.length == 1 ? 'date' : 'dates'} selected',
              ),
              subtitle: Text(
                _selectionLabel(selected),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: canPick ? () => _pick(context, last) : null,
              trailing: GlassGroup(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    IconButton(
                      tooltip: range != null
                          ? 'Edit date range'
                          : 'Edit specific dates',
                      onPressed: canPick ? () => _pick(context, last) : null,
                      icon: const Icon(Icons.edit_outlined, size: 19),
                    ),
                    IconButton(
                      tooltip: 'Clear selection',
                      onPressed: () => onChanged(null),
                      icon: const Icon(Icons.close_rounded, size: 19),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

String _selectionLabel(AbsencePlan plan) {
  final month = DateFormat('MMM yyyy');
  final range = plan.range;
  if (range != null) {
    final full = DateFormat('d MMM yyyy');
    if (DateUtils.isSameDay(range.start, range.end)) {
      return full.format(range.start);
    }
    final start = DateUtils.isSameMonth(range.start, range.end)
        ? '${range.start.day}'
        : full.format(range.start);
    return '$start–${full.format(range.end)}';
  }
  final byMonth = <String, List<int>>{};
  for (final date in plan.dates.toList()..sort()) {
    byMonth.putIfAbsent(month.format(date), () => []).add(date.day);
  }
  return byMonth.entries
      .map((entry) {
        final days = entry.value;
        final runs = <String>[];
        var first = days.first;
        var last = first;
        for (final day in days.skip(1)) {
          if (day != last + 1) {
            runs.add(first == last ? '$first' : '$first–$last');
            first = day;
          }
          last = day;
        }
        runs.add(first == last ? '$first' : '$first–$last');
        return '${runs.join(', ')} ${entry.key}';
      })
      .join(' · ');
}

class AbsenceCalendarDialog extends StatefulWidget {
  const AbsenceCalendarDialog({
    super.key,
    required this.first,
    required this.last,
    required this.rangeMode,
    required this.plan,
  });

  final DateTime first;
  final DateTime last;
  final bool rangeMode;
  final AbsencePlan? plan;

  @override
  State<AbsenceCalendarDialog> createState() => _AbsenceCalendarDialogState();
}

class _AbsenceCalendarDialogState extends State<AbsenceCalendarDialog> {
  late final _selected = {...?widget.plan?.dates};
  late DateTime? _start = widget.plan?.range?.start;
  late DateTime? _end = widget.plan?.range?.end;
  late DateTime _focused =
      _start ?? (_selected.toList()..sort()).firstOrNull ?? widget.first;
  late PageController _calendarPages;

  Widget _buildMonthHeader(BuildContext context, DateTime month) {
    final labels = MaterialLocalizations.of(context);
    const duration = Duration(milliseconds: 300);
    const curve = Curves.easeOut;
    return Row(
      children: [
        IconButton(
          tooltip: labels.previousMonthTooltip,
          onPressed: DateUtils.isSameMonth(month, widget.first)
              ? null
              : () => _calendarPages.previousPage(
                  duration: duration,
                  curve: curve,
                ),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: Text(
            labels.formatMonthYear(month),
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
        ),
        IconButton(
          tooltip: labels.nextMonthTooltip,
          onPressed: DateUtils.isSameMonth(month, widget.last)
              ? null
              : () => _calendarPages.nextPage(duration: duration, curve: curve),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  void _select(DateTime day, DateTime focused) {
    setState(() {
      _focused = focused;
      final date = DateUtils.dateOnly(day);
      if (!widget.rangeMode) {
        if (!_selected.add(date)) _selected.remove(date);
      } else if (_start == null || _end != null) {
        _start = date;
        _end = null;
      } else if (date.isBefore(_start!)) {
        _end = _start;
        _start = date;
      } else {
        _end = date;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dayTextStyle = TextStyle(color: colors.onSurface);
    final selectedDayDecoration = BoxDecoration(
      color: colors.primary,
      shape: BoxShape.circle,
    );
    final selectedDayTextStyle = TextStyle(
      color: colors.primary.computeLuminance() < 0.179
          ? Colors.white
          : Colors.black,
      fontWeight: FontWeight.bold,
    );
    final rangeMode = widget.rangeMode;
    final range = _start != null && _end != null
        ? AbsencePlan.range(_start!, _end!)
        : null;
    return AlertDialog(
      title: Text(rangeMode ? 'Pick a date range' : 'Pick specific dates'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      contentPadding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            range != null
                ? _selectionLabel(range)
                : rangeMode
                ? (_start == null
                      ? 'Tap the first day off'
                      : 'Tap the last day off')
                : 'Tap each day off',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          SizedBox(
            width: 312,
            // Bound the calendar's paged layout inside AlertDialog.
            height: 290 + MediaQuery.textScalerOf(context).scale(24),
            child: TableCalendar<void>(
              firstDay: widget.first,
              lastDay: widget.last,
              focusedDay: _focused,
              rowHeight: 38,
              sixWeekMonthsEnforced: true,
              rangeSelectionMode: RangeSelectionMode.disabled,
              rangeStartDay: _start,
              rangeEndDay: _end,
              availableGestures: AvailableGestures.horizontalSwipe,
              headerStyle: const HeaderStyle(
                formatButtonVisible: false,
                leftChevronVisible: false,
                rightChevronVisible: false,
              ),
              calendarBuilders: CalendarBuilders(
                headerTitleBuilder: _buildMonthHeader,
              ),
              daysOfWeekStyle: DaysOfWeekStyle(
                weekdayStyle: dayTextStyle,
                weekendStyle: dayTextStyle,
              ),
              calendarStyle: CalendarStyle(
                outsideDaysVisible: false,
                isTodayHighlighted: false,
                cellMargin: const EdgeInsets.all(4),
                defaultTextStyle: dayTextStyle,
                weekendTextStyle: dayTextStyle,
                disabledTextStyle: TextStyle(
                  color: colors.onSurface.withValues(alpha: 0.48),
                ),
                selectedDecoration: selectedDayDecoration,
                selectedTextStyle: selectedDayTextStyle,
                rangeStartDecoration: selectedDayDecoration,
                rangeEndDecoration: selectedDayDecoration,
                rangeStartTextStyle: selectedDayTextStyle,
                rangeEndTextStyle: selectedDayTextStyle,
                rangeHighlightColor: colors.primary.withValues(alpha: 0.28),
                withinRangeTextStyle: dayTextStyle.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              selectedDayPredicate: (day) =>
                  _selected.contains(DateUtils.dateOnly(day)),
              onCalendarCreated: (controller) => _calendarPages = controller,
              onPageChanged: (focused) => _focused = focused,
              onDaySelected: _select,
            ),
          ),
        ],
      ),
      actions: dialogActions([
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: rangeMode && range == null
              ? null
              : () => Navigator.pop(
                  context,
                  range ?? AbsencePlan.specific(_selected),
                ),
          child: Text(
            rangeMode ? 'Apply range' : 'Apply (${_selected.length})',
          ),
        ),
      ]),
    );
  }
}

class AttendanceAbsenceSummary extends StatelessWidget {
  const AttendanceAbsenceSummary({super.key, required this.summary});

  final AbsenceImpactSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status =
        theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light);
    final overall = summary.overall;
    final subjects = summary.subjects.where((impact) => impact.finalTotal > 0);
    final risk = subjects
        .where((impact) => impact.shortfall > 0 || impact.dipsBelowTarget)
        .toList();
    final others = subjects
        .where((impact) => impact.shortfall == 0 && !impact.dipsBelowTarget)
        .toList();
    final belowAtEnd = [overall, ...risk].any((impact) => impact.shortfall > 0);
    final unreachable = [
      overall,
      ...risk,
    ].any((impact) => impact.shortfall > impact.missed);
    final dipsBelow =
        overall.dipsBelowTarget || risk.any((impact) => impact.dipsBelowTarget);
    final count = overall.missed;
    final days = summary.schoolDaysMissed;
    final (verdict, color, icon) = unreachable
        ? (
            'A target is already out of reach',
            status.onDangerContainer,
            Icons.warning_amber_rounded,
          )
        : belowAtEnd
        ? (
            'Shorten your time off',
            status.onDangerContainer,
            Icons.warning_amber_rounded,
          )
        : count == 0
        ? (
            'No classes on these dates',
            colors.onSurface,
            Icons.event_available_outlined,
          )
        : dipsBelow
        ? (
            'Attendance dips, then recovers',
            status.onWarningContainer,
            Icons.info_outline_rounded,
          )
        : (
            'Your plan stays on track',
            status.onSuccessContainer,
            Icons.check_circle_outline_rounded,
          );
    final current = overall.currentPct;
    final low = overall.lowestOnMissedDay;
    final target = overall.target;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text(
          'Impact of your planned absence',
          style: theme.textTheme.titleMedium,
        ),
        Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Icon(icon, size: 20, color: color),
              Expanded(
                child: Text(
                  verdict,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        Text(
          count == 0
              ? 'Your timetable shows no classes to miss on the dates you picked.'
              : 'You’d miss $count ${count == 1 ? 'class' : 'classes'} on $days school ${days == 1 ? 'day' : 'days'}. This assumes you attend every other class.',
          style: theme.textTheme.bodyMedium,
        ),
        if (unreachable)
          Text(
            'Even with full attendance from now on, at least one target is out of reach this term.',
            style: theme.textTheme.bodyMedium,
          ),
        const Divider(height: 1),
        Text('Overall attendance', style: theme.textTheme.titleSmall),
        if (current != null)
          _AttendanceValue(label: 'So far', percent: current),
        if (low != null)
          _AttendanceValue(
            label: 'Lowest on a day off',
            percent: low,
            belowTarget: overall.dipsBelowTarget,
          ),
        _AttendanceValue(
          label: 'End of term with this plan',
          percent: overall.finalPct,
          belowTarget: overall.shortfall > 0,
        ),
        if (count > 0)
          _AttendanceValue(
            label: 'End of term with no days off',
            percent: overall.attendAllPct,
          ),
        if (target != null)
          Text(
            'Overall target ${_percent(target)}',
            style: theme.textTheme.bodySmall,
          ),
        if (overall.shortfall > 0 || overall.dipsBelowTarget)
          _ImpactAdvice(impact: overall, overall: true),
        if (risk.isNotEmpty) ...[
          const Divider(height: 1),
          Text('Subjects to watch', style: theme.textTheme.titleSmall),
          for (final impact in risk)
            _SubjectImpact(impact: impact, showAdvice: true),
        ],
        if (others.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              risk.isEmpty
                  ? 'Subject breakdown (${others.length})'
                  : 'Other subjects (${others.length})',
              style: theme.textTheme.titleSmall,
            ),
            children: [
              for (final impact in others) _SubjectImpact(impact: impact),
            ],
          ),
      ],
    );
  }
}

String _percent(double value) => '${NumberFormat('0.#').format(value)}%';

class _AttendanceValue extends StatelessWidget {
  const _AttendanceValue({
    required this.label,
    required this.percent,
    this.belowTarget = false,
  });

  final String label;
  final double percent;
  final bool belowTarget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      spacing: 10,
      children: [
        Expanded(child: Text(label, style: theme.textTheme.bodySmall)),
        Text(
          _percent(percent),
          style: theme.textTheme.labelLarge?.copyWith(
            color: belowTarget ? theme.colorScheme.error : null,
          ),
        ),
      ],
    );
  }
}

class _SubjectImpact extends StatelessWidget {
  const _SubjectImpact({required this.impact, this.showAdvice = false});

  final AbsenceImpact impact;
  final bool showAdvice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Expanded(
                child: Text(impact.name, style: theme.textTheme.titleSmall),
              ),
              Text(
                '${_percent(impact.finalPct)} at term end',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: impact.shortfall > 0 ? theme.colorScheme.error : null,
                ),
              ),
            ],
          ),
          if (showAdvice) _ImpactAdvice(impact: impact),
        ],
      ),
    );
  }
}

class _ImpactAdvice extends StatelessWidget {
  const _ImpactAdvice({required this.impact, this.overall = false});

  final AbsenceImpact impact;
  final bool overall;

  @override
  Widget build(BuildContext context) {
    final target = impact.target!;
    final low = impact.lowestOnMissedDay;
    final recovery = impact.recoveryDate;
    final days = impact.recoveryDays;
    final lectures = impact.shortfall;
    final keep = impact.daysToKeep;
    final List<String> advice;
    if (lectures > 0) {
      advice = [
        'Below the ${_percent(target)} target at term end.',
        if (keep == null)
          'Even full attendance can’t bring this up to target this term.'
        else
          'Attend at least $lectures of the ${impact.missed} classes you planned to miss. You’ll need to attend at least $keep of the days you picked.',
      ];
    } else {
      advice = [
        if (!overall && low != null)
          'Lowest on a day off: ${_percent(low)} (${_percent(target)} needed).',
        if (recovery != null && days != null)
          'Back to ${_percent(target)} by ${DateFormat('d MMM').format(recovery)} if you attend the next $days ${days == 1 ? 'day' : 'days'} of ${overall ? 'classes' : 'this subject'}.',
      ];
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        for (final line in advice)
          Text(line, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
