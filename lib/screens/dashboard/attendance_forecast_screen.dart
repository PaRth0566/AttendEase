import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../services/app_refresh_bus.dart';
import '../../services/attendance_forecast_service.dart';
import '../../theme/app_dimens.dart';
import '../../theme/attendance_chart_palette.dart';
import '../../utils/attendance_projection.dart';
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

class _AttendanceForecastScreenState extends State<AttendanceForecastScreen> {
  final _service = const AttendanceForecastService();
  final _days = <int>{};
  Set<int>? _times;
  AttendanceForecast? _forecast;
  int? _subjectId;
  int? _missCount;
  bool _countMode = false;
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
    super.dispose();
  }

  void _refresh() => unawaited(_load());

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final forecast = await _service.load();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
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
    try {
      if (await operation) {
        await _load();
        return;
      }
    } catch (error) {
      debugPrint('Attendance forecast save error: $error');
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not save the forecast setting.')),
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
      helpText: 'Last day of term',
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

  @override
  Widget build(BuildContext context) {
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
    Projection? buildProjection(Set<int> times) => Projection.build(
      report: forecast,
      end: end,
      target: target,
      subjectId: _subjectId,
      custom: CustomScenario(
        countMode: _countMode,
        skipWeekdays: _days,
        skipMinutes: times,
        missCount: _missCount,
      ),
    );
    var projection = buildProjection(_times ?? const {});
    final firstSlot = projection?.slots.keys.firstOrNull;
    final times = _times ?? {?firstSlot};
    if (_times == null && firstSlot != null && !_countMode) {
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
        scopePicker,
        _ForecastCard(
          children: [
            _ScenarioResult(
              color: attendanceHistoryColor(theme.brightness),
              label: 'So far',
              percent: result.pct,
            ),
            for (final (index, line) in result.lines.indexed)
              _ScenarioResult(
                color: scenarioColors[index],
                label: line.label,
                percent: line.finalPct,
                projected: true,
              ),
            const Divider(height: AppDimens.space16),
            SizedBox(
              height: 240,
              child: AttendanceLineChart(
                history: result.history,
                to: end.isBefore(result.from) ? result.from : end,
                target: target,
                projected: result.lines,
              ),
            ),
            Text(attendanceChartGestureHint, style: theme.textTheme.bodySmall),
          ],
        ),
        _ForecastCard(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              minTileHeight: AppDimens.space48,
              minVerticalPadding: 0,
              horizontalTitleGap: AppDimens.space12,
              leading: Icon(
                Icons.event_outlined,
                color: theme.colorScheme.primary,
              ),
              title: const Text('Term end'),
              subtitle: Text(
                DateFormat('d MMM yyyy').format(end) +
                    (estimated ? ' · Estimated' : ''),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!estimated)
                    IconButton(
                      tooltip: 'Use estimated date',
                      onPressed: () =>
                          _save(_service.setTermEnd(forecast.semester, null)),
                      icon: const Icon(Icons.restart_alt_rounded, size: 20),
                    ),
                  IconButton(
                    tooltip: 'Edit term end',
                    onPressed: () => _pickEnd(forecast, result),
                    icon: const Icon(Icons.edit_outlined, size: 20),
                  ),
                ],
              ),
              onTap: () => _pickEnd(forecast, result),
            ),
            const Divider(height: 1),
            Text(summary, style: theme.textTheme.bodyMedium),
            if (forecast.weeklySlots.isNotEmpty)
              Text(
                'Based on the weekly timetable in Profile.',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
        if (result.left > 0) _buildWhatIf(context, result, times),
      ],
    );
  }

  Widget _buildWhatIf(BuildContext context, Projection result, Set<int> times) {
    final theme = Theme.of(context);
    final weekdays = DateFormat('EEE');
    return _ForecastCard(
      children: [
        Text('What if I miss lectures?', style: theme.textTheme.titleMedium),
        SegmentedButton<bool>(
          expandedInsets: EdgeInsets.zero,
          showSelectedIcon: false,
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? theme.chipTheme.selectedColor
                  : theme.chipTheme.backgroundColor,
            ),
            foregroundColor: WidgetStatePropertyAll(
              theme.colorScheme.onSurface,
            ),
            side: WidgetStatePropertyAll(BorderSide(color: theme.dividerColor)),
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: AppDimens.brSm),
            ),
          ),
          segments: const [
            ButtonSegment(
              value: false,
              label: Text('Days & times', textAlign: TextAlign.center),
            ),
            ButtonSegment(
              value: true,
              label: Text('Lecture count', textAlign: TextAlign.center),
            ),
          ],
          selected: {_countMode},
          onSelectionChanged: (value) =>
              setState(() => _countMode = value.single),
        ),
        const Divider(height: AppDimens.space12),
        if (_countMode) ...[
          Text(
            'Miss ${result.missCount} of ${result.left} lectures',
            style: theme.textTheme.labelLarge,
          ),
          Slider(
            value: result.missCount.toDouble(),
            max: result.left.toDouble(),
            divisions: result.left,
            label: '${result.missCount}',
            onChanged: (value) => setState(() => _missCount = value.round()),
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
        Text('${percent.toStringAsFixed(1)}%', style: text.labelLarge),
      ],
    );
  }
}
