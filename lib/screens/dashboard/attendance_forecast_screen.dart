import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../services/app_refresh_bus.dart';
import '../../services/attendance_forecast_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_motion.dart';
import '../../theme/attendance_chart_palette.dart';
import '../../utils/attendance_absence.dart';
import '../../utils/attendance_projection.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/attendance_absence_controls.dart';
import '../../widgets/attendance_line_chart.dart';

const attendanceForecastLabel = 'Attendance Forecast';

/// Opens from the dashboard's overall attendance card.
class AttendanceForecastScreen extends StatefulWidget {
  const AttendanceForecastScreen({super.key});

  static const routeSegment = 'attendance-forecast';
  static const location = '/app/dashboard/$routeSegment';

  @override
  State<AttendanceForecastScreen> createState() =>
      _AttendanceForecastScreenState();
}

class _AttendanceForecastScreenState extends State<AttendanceForecastScreen>
    with SingleTickerProviderStateMixin {
  late final _lineReveal = AnimationController(
    vsync: this,
    duration: AppMotion.slow,
    value: 1,
  );
  final _service = const AttendanceForecastService();
  final _days = <int>{};
  Set<int>? _times;
  AttendanceForecast? _forecast;
  int? _subjectId;
  int? _missCount;
  ForecastAbsenceMode _mode = ForecastAbsenceMode.recurring;
  final _absencePlans = <ForecastAbsenceMode, AbsencePlan?>{};
  bool _loadFailed = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    AppRefreshBus.instance.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    AppRefreshBus.instance.removeListener(_refresh);
    _lineReveal.dispose();
    super.dispose();
  }

  void _revealScenario() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _lineReveal.value = 1;
    } else {
      _lineReveal.forward(from: 0);
    }
  }

  void _refresh() => unawaited(_load());

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final forecast = await _service.load();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        if (_forecast?.semester != forecast.semester) _absencePlans.clear();
        _forecast = forecast;
        _loadFailed = false;
        if (!forecast.subjects.any((subject) => subject.id == _subjectId)) {
          _subjectId = null;
        }
      });
    } catch (error) {
      debugPrint('Attendance forecast load error: $error');
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _loadFailed = true);
    }
  }

  Future<void> _save(Future<bool> operation) async {
    var saved = false;
    try {
      saved = await operation;
    } catch (error) {
      debugPrint('Attendance forecast save error: $error');
    }
    if (!mounted) return;
    await _load();
    if (!mounted || saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not finish saving the forecast date. Try again.'),
      ),
    );
  }

  Future<void> _pickEnd(
    AttendanceForecast forecast,
    Projection projection,
  ) async {
    final first = projection.history.first.day;
    final limit = projection.from.add(const Duration(days: 365));
    final end = projection.end;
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
    if (!mounted || picked == null) return;
    await _save(_service.setTermEnd(forecast.semester, picked));
  }

  void _toggle(Set<int> values, int value, bool selected) {
    if (selected) {
      values.add(value);
    } else {
      values.remove(value);
    }
  }

  Future<void> _chooseTimes(
    BuildContext context,
    Map<int, String> slots,
    Set<int> times,
  ) async {
    final selected = await showAppModalSheet<Set<int>>(
      context: context,
      selfSizing: true,
      builder: (context) => _SkipTimesSheet(
        slots: slots,
        selected: times.where(slots.containsKey).toSet(),
      ),
    );
    if (mounted && selected != null) setState(() => _times = selected);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.brightness == Brightness.dark) return _buildPage(context);
    final colors = context.appColors;
    final surface = theme.colorScheme.surface;
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: colors.subtleSurface,
        colorScheme: theme.colorScheme.copyWith(
          onSurfaceVariant: const Color(0xFF475569),
          outlineVariant: colors.cardBorder,
        ),
        cardColor: surface,
        cardTheme: theme.cardTheme.copyWith(
          color: surface,
          surfaceTintColor: Colors.transparent,
        ),
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          filled: true,
          fillColor: colors.subtleSurface,
        ),
        bottomSheetTheme: theme.bottomSheetTheme.copyWith(
          modalBackgroundColor: surface,
        ),
      ),
      child: Builder(builder: _buildPage),
    );
  }

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.pop()),
        title: const Text(attendanceForecastLabel),
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(AppDimens.space16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppDimens.maxContentWide,
                ),
                child: _buildContent(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final forecast = _forecast;
    if (_loadFailed) {
      return TextButton(
        onPressed: _refresh,
        child: const Text('Could not load the forecast. Try again'),
      );
    }
    if (forecast == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppDimens.space16),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final subject = forecast.subjects
        .where((subject) => subject.id == _subjectId)
        .firstOrNull;
    final target = subject == null
        ? forecast.overallTarget
        : forecast.isJunior
        ? null
        : subject.requiredPercent;
    final estimated = forecast.termEndDay == null;
    final end =
        forecast.termEndDay ??
        (forecast.lastRecordedDay ?? DateTime.now()).add(
          const Duration(days: kTermEstimateWeeks * 7),
        );
    final now = DateTime.now();
    final firstAbsence = firstPlannableAbsence(
      forecast.lastRecordedDay ?? now,
      now,
    );
    final plan = _mode.usesDates && !estimated
        ? _absencePlans[_mode]?.within(firstAbsence, end)
        : null;
    Projection? buildProjection(Set<int> times) => Projection.build(
      report: forecast,
      end: end,
      target: target,
      subjectId: _subjectId,
      custom: CustomScenario(
        countMode: _mode == ForecastAbsenceMode.count,
        absence: _mode.usesDates
            ? plan ?? AbsencePlan.specific(const [])
            : null,
        skipWeekdays: _days,
        skipMinutes: times,
        missCount: _missCount,
      ),
    );
    var projection = buildProjection(_times ?? const {});
    final firstSlot = projection?.slots.keys.firstOrNull;
    final times = _times ?? {?firstSlot};
    if (_times == null &&
        firstSlot != null &&
        _mode == ForecastAbsenceMode.recurring) {
      projection = buildProjection(times);
    }
    final scopePicker = InputDecorator(
      decoration: const InputDecoration(labelText: 'Show attendance for'),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: _subjectId ?? -1,
          isDense: true,
          isExpanded: true,
          items: [
            const DropdownMenuItem(value: -1, child: Text('Overall')),
            for (final subject in forecast.subjects)
              DropdownMenuItem(
                value: subject.id,
                child: Text(subject.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) => setState(() {
            _subjectId = value == -1 ? null : value;
            _missCount = null;
          }),
        ),
      ),
    );
    if (projection == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.space12,
        children: [
          if (forecast.subjects.isNotEmpty) scopePicker,
          Text(
            subject == null
                ? 'Record attendance to see your forecast.'
                : 'No attendance recorded for ${subject.name} yet.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      );
    }

    final result = projection;
    final scenarioColors = attendanceSeriesColors(theme.brightness);
    final maxMiss = result.maxMiss;
    final String summary;
    if (forecast.weeklySlots.isEmpty) {
      summary =
          'Add lectures in Profile → Edit Timetable to forecast the rest of term.';
    } else if (result.left == 0) {
      summary = 'No lectures scheduled before the term end.';
    } else if (maxMiss == null || target == null) {
      summary =
          '${result.left} lectures left. Junior College uses the overall '
          'attendance target.';
    } else {
      final goal = '${NumberFormat('0.##').format(target)}%';
      summary = maxMiss < 0
          ? 'Attending every remaining lecture still leaves you below $goal.'
          : 'You can miss up to ${math.min(maxMiss, result.left)} of '
                '${result.left} lectures and still meet your $goal target.';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.space16,
      children: [
        ForecastTermEndNotice(
          confirmedEnd: forecast.termEndDay,
          estimatedEnd: estimated ? end : null,
          onPick: () => _pickEnd(forecast, result),
          onReset: estimated
              ? null
              : () => _save(_service.setTermEnd(forecast.semester, null)),
        ),
        _ForecastCard(
          children: [
            Text('Attendance projection', style: theme.textTheme.titleMedium),
            scopePicker,
            _ScenarioResult(
              color: attendanceHistoryColor(theme.brightness),
              label: 'So far',
              percent: result.pct,
            ),
            for (final (index, line) in result.lines.take(2).indexed)
              _ScenarioResult(
                color: scenarioColors[index],
                label: line.label,
                percent: line.finalPct,
                projected: true,
              ),
            _ForecastTransition(
              child: result.lines.length > 2
                  ? _ScenarioResult(
                      key: ValueKey(_mode),
                      color: scenarioColors[2],
                      label: result.lines[2].label,
                      percent: result.lines[2].finalPct,
                      projected: true,
                    )
                  : const SizedBox.shrink(),
            ),
            const Divider(height: AppDimens.space16),
            SizedBox(
              height: 240,
              child: AttendanceLineChart(
                history: result.history,
                to: end.isBefore(result.from) ? result.from : end,
                target: target,
                projected: result.lines,
                scenarioReveal: _lineReveal,
              ),
            ),
            Text(attendanceChartGestureHint, style: theme.textTheme.bodySmall),
            _ForecastTransition(
              child: !_mode.usesDates || result.left == 0
                  ? Text(summary, style: theme.textTheme.bodyMedium)
                  : const SizedBox.shrink(),
            ),
            if (forecast.weeklySlots.isNotEmpty)
              Text(
                'Based on the weekly timetable in Profile.',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
        if (result.left > 0 || _mode.usesDates)
          _buildWhatIf(
            context,
            result,
            times,
            AttendanceAbsencePicker(
              rangeMode: _mode == ForecastAbsenceMode.range,
              first: firstAbsence,
              end: forecast.termEndDay,
              plan: plan,
              onChanged: (next) {
                setState(() => _absencePlans[_mode] = next);
                _revealScenario();
              },
            ),
          ),
        _ForecastTransition(
          child: plan == null
              ? const SizedBox.shrink()
              : _ForecastCard(
                  children: [
                    AttendanceAbsenceSummary(
                      summary: AbsenceImpactSummary.build(
                        report: forecast,
                        end: end,
                        plan: plan,
                        overallTarget: forecast.overallTarget,
                        subjects: forecast.subjects,
                        overallOnlyTarget: forecast.isJunior,
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildWhatIf(
    BuildContext context,
    Projection result,
    Set<int> times,
    Widget datePicker,
  ) {
    final theme = Theme.of(context);
    final weekdays = DateFormat('EEE');
    return _ForecastCard(
      children: [
        Text('What if I miss lectures?', style: theme.textTheme.titleMedium),
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
            borderRadius: AppDimens.brMd,
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 2,
                children: [
                  for (final (mode, label) in const [
                    (ForecastAbsenceMode.recurring, 'Days & times'),
                    (ForecastAbsenceMode.count, 'Lecture count'),
                    (ForecastAbsenceMode.specific, 'Specific dates'),
                    (ForecastAbsenceMode.range, 'Date range'),
                  ])
                    Expanded(
                      child: _ForecastModeButton(
                        label: label,
                        selected: mode == _mode,
                        onPressed: () {
                          if (mode == _mode) return;
                          setState(() => _mode = mode);
                          _revealScenario();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const Divider(height: AppDimens.space12),
        _ForecastTransition(
          child: Column(
            key: ValueKey(_mode),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.space8,
            children: [
              if (_mode.usesDates)
                datePicker
              else if (_mode == ForecastAbsenceMode.count) ...[
                Text(
                  'Miss ${result.missCount} of ${result.left} lectures',
                  style: theme.textTheme.labelLarge,
                ),
                Slider(
                  value: result.missCount.toDouble(),
                  max: result.left.toDouble(),
                  divisions: result.left,
                  label: '${result.missCount}',
                  onChanged: (value) =>
                      setState(() => _missCount = value.round()),
                ),
              ] else ...[
                if (result.weekdays.isNotEmpty) ...[
                  Text('Skip days', style: theme.textTheme.labelLarge),
                  _ForecastChipGrid(
                    minWidth: 46,
                    maxColumns: 7,
                    labels: {
                      for (final day in result.weekdays)
                        day: weekdays.format(DateTime(2024, 1, day)),
                    },
                    selection: _days,
                    onChanged: (day, selected) =>
                        setState(() => _toggle(_days, day, selected)),
                  ),
                ],
                if (result.slots.isNotEmpty) ...[
                  if (result.weekdays.isNotEmpty)
                    const SizedBox(height: AppDimens.space4),
                  Text('Skip times', style: theme.textTheme.labelLarge),
                  if (result.slots.length > 4)
                    _SkipTimesButton(
                      labels: [
                        for (final slot in result.slots.entries)
                          if (times.contains(slot.key)) slot.value,
                      ],
                      onPressed: () =>
                          _chooseTimes(context, result.slots, times),
                    )
                  else
                    _ForecastChipGrid(
                      minWidth: 74,
                      maxColumns: 6,
                      labels: result.slots,
                      selection: times,
                      onChanged: (time, selected) => setState(() {
                        final selection = _times ??= {...times};
                        _toggle(selection, time, selected);
                      }),
                    ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ForecastTransition extends StatelessWidget {
  const _ForecastTransition({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.duration(context, AppMotion.emphasized),
      switchInCurve: Curves.easeInOut,
      switchOutCurve: Curves.easeInOut,
      layoutBuilder: (current, previous) => AnimatedSize(
        duration: AppMotion.duration(context, AppMotion.emphasized),
        curve: Curves.easeInOut,
        alignment: Alignment.topLeft,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topLeft,
          children: [
            for (final old in previous)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: ExcludeSemantics(child: IgnorePointer(child: old)),
              ),
            if (current != null) current,
          ],
        ),
      ),
      transitionBuilder: (child, animation) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, .03),
          end: Offset.zero,
        ).animate(animation),
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: child,
    );
  }
}

class _ForecastModeButton extends StatelessWidget {
  const _ForecastModeButton({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lightSelection = selected && theme.brightness == Brightness.light;
    final shape = RoundedRectangleBorder(
      borderRadius: AppDimens.brSm,
      side: lightSelection
          ? BorderSide(color: theme.colorScheme.primary.withValues(alpha: 0.26))
          : BorderSide.none,
    );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        shape: shape,
        clipBehavior: Clip.antiAlias,
        color: selected ? theme.chipTheme.selectedColor : Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: lightSelection
                    ? theme.colorScheme.primary
                    : selected
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurfaceVariant,
                letterSpacing: 0,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SkipTimesButton extends StatelessWidget {
  const _SkipTimesButton({required this.labels, required this.onPressed});

  final List<String> labels;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = switch (labels.length) {
      0 => 'No times selected',
      1 || 2 => labels.join(' · '),
      _ => '${labels.first} · +${labels.length - 1} more',
    };
    return Material(
      borderRadius: AppDimens.brSm,
      clipBehavior: Clip.antiAlias,
      color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        dense: true,
        minTileHeight: 52,
        leading: Icon(
          Icons.schedule_outlined,
          color: theme.colorScheme.primary,
          size: 20,
        ),
        title: Text('Choose times', style: theme.textTheme.titleSmall),
        subtitle: Text(summary, style: theme.textTheme.bodySmall),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onPressed,
      ),
    );
  }
}

class _SkipTimesSheet extends StatefulWidget {
  const _SkipTimesSheet({required this.slots, required this.selected});

  final Map<int, String> slots;
  final Set<int> selected;

  @override
  State<_SkipTimesSheet> createState() => _SkipTimesSheetState();
}

class _SkipTimesSheetState extends State<_SkipTimesSheet> {
  late final _selection = {...widget.selected};
  late final _periods = _groupTimes();

  Map<String, Map<int, String>> _groupTimes() {
    final periods = <String, Map<int, String>>{};
    for (final slot in widget.slots.entries) {
      final period = switch (slot.key) {
        < 720 => 'Morning',
        < 1020 => 'Afternoon',
        _ => 'Evening',
      };
      periods.putIfAbsent(period, () => {})[slot.key] = slot.value;
    }
    return periods;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.76,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Choose times to skip', style: theme.textTheme.titleMedium),
            Text(
              'These times repeat each week.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppDimens.space8,
                  children: [
                    for (final period in _periods.entries) ...[
                      Text(period.key, style: theme.textTheme.labelLarge),
                      _ForecastChipGrid(
                        minWidth: 74,
                        maxColumns: 6,
                        labels: period.value,
                        selection: _selection,
                        onChanged: (time, selected) => setState(() {
                          if (selected) {
                            _selection.add(time);
                          } else {
                            _selection.remove(time);
                          }
                        }),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _selection.isEmpty
                      ? null
                      : () => setState(_selection.clear),
                  child: const Text('Clear'),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, _selection),
                    child: Text('Apply (${_selection.length})'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ForecastCard extends StatelessWidget {
  const _ForecastCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.space12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.space8,
          children: children,
        ),
      ),
    );
  }
}

class _ForecastChipGrid extends StatelessWidget {
  const _ForecastChipGrid({
    required this.minWidth,
    required this.maxColumns,
    required this.labels,
    required this.selection,
    required this.onChanged,
  });

  final double minWidth;
  final int maxColumns;
  final Map<int, String> labels;
  final Set<int> selection;
  final void Function(int, bool) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(13) / 13;
    const gap = AppDimens.space8;
    return LayoutBuilder(
      builder: (context, bounds) {
        final minimum = minWidth * math.max(1, textScale);
        final columns = ((bounds.maxWidth + gap) / (minimum + gap))
            .floor()
            .clamp(1, maxColumns);
        final width = (bounds.maxWidth - (columns - 1) * gap) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final entry in labels.entries)
              SizedBox(
                width: width,
                child: FilterChip(
                  label: Center(
                    heightFactor: 1,
                    child: Text(entry.value, textAlign: TextAlign.center),
                  ),
                  labelStyle: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                  labelPadding: EdgeInsets.zero,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.space4,
                  ),
                  showCheckmark: false,
                  selected: selection.contains(entry.key),
                  onSelected: (selected) => onChanged(entry.key, selected),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ScenarioResult extends StatelessWidget {
  const _ScenarioResult({
    super.key,
    required this.color,
    required this.label,
    required this.percent,
    this.projected = false,
  });

  final Color color;
  final String label;
  final double percent;
  final bool projected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    return Row(
      spacing: AppDimens.space8,
      children: [
        Icon(
          projected ? Icons.more_horiz_rounded : Icons.horizontal_rule_rounded,
          color: color,
          size: 18,
        ),
        Expanded(
          child: Text(
            label,
            style: text.bodySmall?.copyWith(color: theme.colorScheme.onSurface),
          ),
        ),
        TweenAnimationBuilder<double>(
          tween: Tween(begin: percent, end: percent),
          duration: AppMotion.duration(context, AppMotion.standard),
          curve: AppMotion.enter,
          builder: (_, value, _) =>
              Text('${value.toStringAsFixed(1)}%', style: text.labelLarge),
        ),
      ],
    );
  }
}
