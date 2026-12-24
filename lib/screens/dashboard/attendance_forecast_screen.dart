import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../models/subject.dart';
import '../../services/app_refresh_bus.dart';
import '../../services/attendance_forecast_service.dart';
import '../../services/haptics.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_motion.dart';
import '../../theme/attendance_chart_palette.dart';
import '../../theme/container_transform.dart';
import '../../utils/attendance_absence.dart';
import '../../utils/attendance_projection.dart';
import '../../utils/forecast_plan.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/attendance_absence_controls.dart';
import '../../widgets/attendance_line_chart.dart';
import '../../widgets/callout_box.dart';
import '../../widgets/glass_app_bar.dart';
import '../../widgets/timetable_questions.dart';
import '../../theme/glass_surface.dart';

const attendanceForecastLabel = 'Attendance Forecast';

String _percent(double value) => '${NumberFormat('0.#').format(value)}%';
String _lectures(int count) => '$count ${count == 1 ? 'lecture' : 'lectures'}';

/// Answers, in the order a student asks: how many lectures can I miss, can I
/// take this time off, which subjects are tight, and how does the term look.
///
/// Opens from the dashboard's overall attendance card and from Profile.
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
  final _heroKey = GlobalKey();
  final _days = <int>{};
  final _times = <int>{};
  AttendanceForecast? _forecast;
  int? _subjectId;
  int? _missCount;
  ForecastAbsenceMode _mode = ForecastAbsenceMode.specific;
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
        if (_forecast?.semester != forecast.semester) {
          _absencePlans.clear();
          _days.clear();
          _times.clear();
          _missCount = null;
        }
        _forecast = forecast;
        _loadFailed = false;
        if (!forecast.subjects.any((s) => s.id == _subjectId)) {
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
      helpText: 'Last day of classes',
    );
    if (!mounted || picked == null) return;
    await _save(_service.setTermEnd(forecast.semester, picked));
  }

  void _setPlan(AbsencePlan? plan) {
    setState(() => _absencePlans[_mode] = plan);
    _revealScenario();
  }

  /// Shows [id] in the card at the top, and takes the student there.
  void _openSubject(int id) {
    Haptics.tap();
    setState(() => _subjectId = id);
    final hero = _heroKey.currentContext;
    if (hero == null) return;
    unawaited(
      GlassTopBar.reveal(
        hero,
        top: GlassTopBar.inset(context) + 8,
        duration: AppMotion.duration(context, AppMotion.emphasized),
      ),
    );
  }

  Future<void> _chooseTimes(Map<int, String> slots) async {
    final selected = await showAppModalSheet<Set<int>>(
      context: context,
      selfSizing: true,
      builder: (context) => _SkipTimesSheet(
        slots: slots,
        selected: _times.where(slots.containsKey).toSet(),
      ),
    );
    if (!mounted || selected == null) return;
    setState(
      () => _times
        ..clear()
        ..addAll(selected),
    );
    _revealScenario();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        backgroundColor: Colors.transparent,
        flexibleSpace: const GlassTopBar(),
        leading: BackButton(onPressed: () => context.pop()),
        title: const Text(attendanceForecastLabel),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: RefreshIndicator(
          edgeOffset: GlassTopBar.inset(context),
          onRefresh: _load,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              GlassTopBar.inset(context) + 8,
              16,
              24 + MediaQuery.viewPaddingOf(context).bottom,
            ),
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

    final estimated = forecast.termEndDay == null;
    final now = DateTime.now();
    final end =
        forecast.termEndDay ??
        (forecast.lastRecordedDay ?? now).add(
          const Duration(days: kTermEstimateWeeks * 7),
        );
    final overall = Projection.build(
      report: forecast,
      end: end,
      target: forecast.overallTarget,
    );
    if (overall == null) {
      return _EmptyForecast(
        icon: Icons.insights_rounded,
        title: 'No attendance yet',
        message: 'Import a report and your forecast will appear here.',
        action: 'Import a report',
        onPressed: () => context.push('/app/profile/refresh-pdf'),
      );
    }
    if (forecast.weeklySlots.isEmpty) {
      return _EmptyForecast(
        icon: Icons.calendar_view_week_rounded,
        title: 'Add your weekly timetable',
        message:
            'The forecast counts the lectures you have left. Pick your '
            'lectures for each day to see it.',
        action: 'Add timetable',
        onPressed: () => context.push('/app/profile/timetable'),
      );
    }

    final firstAbsence = firstPlannableAbsence(
      forecast.lastRecordedDay ?? now,
      now,
    );
    final plan = _mode.usesDates
        ? _absencePlans[_mode]?.within(firstAbsence, end)
        : null;
    final miss = (_missCount ?? 0).clamp(0, overall.left);
    final scenario = CustomScenario(
      countMode: _mode == ForecastAbsenceMode.count,
      absence: _mode.usesDates ? plan ?? AbsencePlan.specific(const []) : null,
      skipWeekdays: _days,
      skipMinutes: _times,
      missCount: miss,
    );
    final hasPlan = switch (_mode) {
      ForecastAbsenceMode.recurring => _days.isNotEmpty || _times.isNotEmpty,
      ForecastAbsenceMode.count => miss > 0,
      _ => plan != null,
    };
    final summary = plan == null
        ? null
        : AbsenceImpactSummary.build(
            report: forecast,
            end: end,
            plan: plan,
            overallTarget: forecast.overallTarget,
            subjects: forecast.subjects,
            overallOnlyTarget: forecast.isJunior,
          );
    final outcome = !hasPlan
        ? null
        : summary != null
        ? PlanOutcome.fromDates(summary)
        : PlanOutcome.fromScenario(
            report: forecast,
            end: end,
            target: forecast.overallTarget,
            subjects: forecast.isJunior ? const [] : forecast.subjects,
            scenario: scenario,
          );
    final subject = forecast.subjects
        .where((subject) => subject.id == _subjectId)
        .firstOrNull;
    final budgets = forecast.isJunior || overall.left == 0
        ? const <SubjectBudget>[]
        : SubjectBudget.build(
            report: forecast,
            subjects: forecast.subjects,
            end: end,
          );

    final page = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.space16,
      children: [
        if (forecast.stillLearning)
          CalloutBox(
            kind: CalloutKind.info,
            icon: Icons.school_outlined,
            title: 'Still learning your timetable',
            message:
                'It\'s early in the semester, so these numbers will shift as '
                'lectures settle. Check your timetable to make them more '
                'accurate now.',
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/app/profile/timetable'),
          ),
        _HeroCard(
          key: _heroKey,
          subjects: forecast.subjects,
          subject: subject,
          onSubject: (id) => setState(() => _subjectId = id),
          projection: Projection.build(
            report: forecast,
            end: end,
            subjectId: _subjectId,
            target: subject == null
                ? forecast.overallTarget
                : forecast.isJunior
                ? null
                : subject.requiredPercent,
            custom: scenario,
          ),
          hasPlan: hasPlan,
          reveal: _lineReveal,
          tightSubjects: [
            for (final budget in budgets)
              if (budget.maxMiss <= 0) budget,
          ],
          estimated: estimated,
          end: end,
          schoolDays: {
            for (final lecture in forecast.expectedBetween(overall.from, end))
              lecture.date.split('_').first,
          }.length,
          onPickEnd: () => _pickEnd(forecast, overall),
          onResetEnd: () => _save(_service.setTermEnd(forecast.semester, null)),
        ),
        if (overall.left > 0) ...[
          _buildPlanner(
            context,
            forecast,
            overall,
            plan,
            firstAbsence,
            end,
            miss,
          ),
          // The verdict sits right under the choices that produced it.
          _PlanResult(outcome: outcome, summary: summary),
        ],
        if (budgets.isNotEmpty)
          _SubjectBudgets(budgets: budgets, onOpen: _openSubject),
        ContainerTransformAnchor(
          child: TextButton.icon(
            onPressed: () => context.push('/app/profile/timetable'),
            icon: const Icon(Icons.edit_calendar_outlined, size: 18),
            label: const Text('Numbers look off? Check your timetable'),
          ),
        ),
      ],
    );
    return Column(
      children: [
        const TimetableQuestionsCard(
          padding: EdgeInsets.only(bottom: AppDimens.space16),
        ),
        page,
      ],
    );
  }

  Widget _buildPlanner(
    BuildContext context,
    AttendanceForecast forecast,
    Projection overall,
    AbsencePlan? plan,
    DateTime first,
    DateTime end,
    int miss,
  ) {
    final theme = Theme.of(context);
    final canPickDates = !end.isBefore(first);
    final hint = theme.textTheme.bodySmall;
    final controls = switch (_mode) {
      _ when _mode.usesDates && !canPickDates => <Widget>[
        Text(
          'There are no classes left to plan before your term ends.',
          style: hint,
        ),
      ],
      ForecastAbsenceMode.specific => _dayChoices(
        context,
        forecast,
        plan,
        first,
        end,
      ),
      ForecastAbsenceMode.range => <Widget>[
        AttendanceAbsencePicker(
          rangeMode: true,
          first: first,
          end: end,
          plan: plan,
          onChanged: _setPlan,
        ),
      ],
      ForecastAbsenceMode.recurring => _weeklyChoices(context, overall),
      ForecastAbsenceMode.count => <Widget>[
        Row(
          children: [
            Expanded(
              child: Text(
                'Miss $miss of ${overall.left} lectures',
                style: theme.textTheme.titleSmall,
              ),
            ),
            IconButton.outlined(
              tooltip: 'Miss one fewer',
              onPressed: miss == 0
                  ? null
                  : () => setState(() => _missCount = miss - 1),
              icon: const Icon(Icons.remove_rounded),
            ),
            const SizedBox(width: AppDimens.space8),
            IconButton.outlined(
              tooltip: 'Miss one more',
              onPressed: miss == overall.left
                  ? null
                  : () => setState(() => _missCount = miss + 1),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        Slider(
          value: miss.toDouble(),
          max: overall.left.toDouble(),
          divisions: overall.left,
          label: '$miss',
          inactiveColor: theme.colorScheme.onSurface.withValues(alpha: 0.2),
          onChanged: (value) => setState(() => _missCount = value.round()),
        ),
      ],
    };

    return _PlannerCard(
      mode: _mode,
      onMode: (mode) {
        if (mode == _mode) return;
        setState(() => _mode = mode);
        _revealScenario();
      },
      children: controls,
    );
  }

  /// The next few days with classes as one-tap choices, and a calendar for
  /// anything further away.
  List<Widget> _dayChoices(
    BuildContext context,
    AttendanceForecast forecast,
    AbsencePlan? plan,
    DateTime first,
    DateTime end,
  ) {
    final picked = plan?.dates ?? const <DateTime>{};
    final days = <DateTime>{...picked};
    var upcoming = 0;
    for (
      var day = first;
      upcoming < 5 && !day.isAfter(end);
      day = DateTime(day.year, day.month, day.day + 1)
    ) {
      if (forecast.weeklySlots[day.weekday]?.isEmpty ?? true) continue;
      days.add(day);
      upcoming++;
    }
    final choices = days.toList()..sort();
    final label = DateFormat('EEE d MMM');
    return [
      _ForecastChipGrid(
        minWidth: 92,
        maxColumns: 6,
        labels: {
          for (final (index, day) in choices.indexed) index: label.format(day),
        },
        selection: {
          for (final (index, day) in choices.indexed)
            if (picked.contains(day)) index,
        },
        onChanged: (index, selected) {
          Haptics.tap();
          final next = {...picked};
          selected ? next.add(choices[index]) : next.remove(choices[index]);
          _setPlan(next.isEmpty ? null : AbsencePlan.specific(next));
        },
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            padding: const EdgeInsetsDirectional.only(end: 12),
          ),
          icon: const Icon(Icons.calendar_month_outlined, size: 18),
          label: const Text('Pick from calendar'),
          onPressed: () async {
            final next = await showAppDialog<AbsencePlan>(
              context: context,
              builder: (_) => AbsenceCalendarDialog(
                first: first,
                last: end,
                rangeMode: false,
                plan: plan,
              ),
            );
            if (mounted && next != null) _setPlan(next.isEmpty ? null : next);
          },
        ),
      ),
    ];
  }

  List<Widget> _weeklyChoices(BuildContext context, Projection overall) {
    final theme = Theme.of(context);
    void toggle(Set<int> values, int value, bool selected) {
      setState(() => selected ? values.add(value) : values.remove(value));
      _revealScenario();
    }

    return [
      Text('These days', style: theme.textTheme.labelLarge),
      _ForecastChipGrid(
        minWidth: 46,
        maxColumns: 7,
        labels: {
          for (final day in overall.weekdays)
            day: DateFormat('EEE').format(DateTime(2024, 1, day)),
        },
        selection: _days,
        onChanged: (day, selected) => toggle(_days, day, selected),
      ),
      if (overall.slots.isNotEmpty) ...[
        const SizedBox(height: AppDimens.space4),
        Text('Lectures at these times', style: theme.textTheme.labelLarge),
        if (overall.slots.length > 4)
          _SkipTimesButton(
            labels: [
              for (final slot in overall.slots.entries)
                if (_times.contains(slot.key)) slot.value,
            ],
            onPressed: () => _chooseTimes(overall.slots),
          )
        else
          _ForecastChipGrid(
            minWidth: 74,
            maxColumns: 6,
            labels: overall.slots,
            selection: _times,
            onChanged: (time, selected) => toggle(_times, time, selected),
          ),
      ],
    ];
  }
}

class _EmptyForecast extends StatelessWidget {
  const _EmptyForecast({
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String message;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
      child: Column(
        spacing: AppDimens.space12,
        children: [
          Icon(icon, size: 40, color: theme.colorScheme.primary),
          Text(title, style: theme.textTheme.titleLarge),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          ContainerTransformAnchor(
            child: FilledButton(onPressed: onPressed, child: Text(action)),
          ),
        ],
      ),
    );
  }
}

/// The answer and the graph behind it, for the whole term or one subject.
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    super.key,
    required this.subjects,
    required this.subject,
    required this.onSubject,
    required this.projection,
    required this.hasPlan,
    required this.reveal,
    required this.tightSubjects,
    required this.estimated,
    required this.end,
    required this.schoolDays,
    required this.onPickEnd,
    required this.onResetEnd,
  });

  final List<Subject> subjects;

  /// Null for all subjects together.
  final Subject? subject;
  final ValueChanged<int?> onSubject;

  /// Null when [subject] has no attendance yet.
  final Projection? projection;
  final bool hasPlan;
  final Animation<double> reveal;
  final List<SubjectBudget> tightSubjects;
  final bool estimated;
  final DateTime end;
  final int schoolDays;
  final VoidCallback onPickEnd;
  final VoidCallback onResetEnd;

  ({String headline, String detail, Color tone}) _answer(
    BuildContext context,
    Projection result,
  ) {
    final colors = context.appColors;
    final left = result.left;
    final target = result.target;
    final where = subject == null ? '' : ' in ${subject!.name}';
    if (target == null) {
      return (
        headline: left == 0 ? 'No lectures left' : '${_lectures(left)} left',
        detail: 'Junior College only checks your overall attendance.',
        tone: Theme.of(context).colorScheme.onSurface,
      );
    }
    final goal = _percent(target);
    final room = math.min(result.maxMiss!, left);
    if (left == 0) {
      final met = result.pct >= target - 1e-9;
      return (
        headline: 'No lectures left',
        detail:
            'You finish at ${_percent(result.pct)}$where. Your target is $goal.',
        tone: met ? colors.onSuccessContainer : colors.onDangerContainer,
      );
    }
    if (room < 0) {
      return (
        headline: '$goal is out of reach',
        detail:
            'Attending every one of the ${_lectures(left)} left$where gets you '
            'to ${_percent(result.lines.first.finalPct)}.',
        tone: colors.onDangerContainer,
      );
    }
    if (room == 0) {
      return (
        headline: 'You can\'t miss any more',
        detail:
            'Attend all ${_lectures(left)} left$where to finish at $goal or '
            'above.',
        tone: colors.onDangerContainer,
      );
    }
    // Lectures are abstract; whole days are what people plan in.
    final days = subject != null || schoolDays == 0
        ? 0
        : (room / (left / schoolDays)).floor();
    final about = days == 0
        ? ''
        : ' That\'s about ${days == 1 ? '1 full day' : '$days full days'} off.';
    return (
      headline: 'You can miss ${_lectures(room)}',
      detail:
          'Out of $left left$where, and still finish at $goal or above.$about',
      tone: colors.onSuccessContainer,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = projection;
    final colors = attendanceSeriesColors(theme.brightness);
    final answer = result == null ? null : _answer(context, result);
    final date = DateFormat('d MMM yyyy').format(end);

    return _ForecastCard(
      spacing: AppDimens.space12,
      children: [
        DropdownButtonHideUnderline(
          child: DropdownButton<int>(
            value: subject?.id ?? -1,
            isDense: true,
            isExpanded: true,
            borderRadius: AppDimens.brMd,
            dropdownColor: theme.cardColor,
            icon: const Icon(Icons.expand_more_rounded),
            style: theme.textTheme.titleSmall,
            items: [
              const DropdownMenuItem(value: -1, child: Text('All subjects')),
              for (final subject in subjects)
                DropdownMenuItem(
                  value: subject.id,
                  child: Text(subject.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => onSubject(value == -1 ? null : value),
          ),
        ),
        if (result == null || answer == null)
          Text(
            'No attendance recorded for ${subject!.name} yet.',
            style: theme.textTheme.bodyMedium,
          )
        else ...[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppDimens.space6,
            children: [
              Text(
                answer.headline,
                style: theme.textTheme.displaySmall?.copyWith(
                  color: answer.tone,
                  height: 1.15,
                ),
              ),
              Text(
                answer.detail,
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
              ),
            ],
          ),
          if (subject == null &&
              (result.maxMiss ?? 0) > 0 &&
              tightSubjects.isNotEmpty)
            _Remark(
              text: tightSubjects.length == 1
                  ? 'Don\'t miss ${tightSubjects.single.name}. It has no room '
                        'left.'
                  : '${tightSubjects.length} subjects have no room left. '
                        'They\'re listed below.',
            ),
          _Legend(
            entries: [
              (
                color: attendanceHistoryColor(theme.brightness),
                label: 'So far',
                percent: result.pct,
                dashed: false,
              ),
              if (result.left > 0)
                for (final (index, label) in const [
                  'Attend all',
                  'Recent pace',
                  'Your plan',
                ].indexed)
                  (
                    color: colors[index],
                    label: label,
                    percent: index < 2 || hasPlan
                        ? result.lines[index].finalPct
                        : null,
                    dashed: true,
                  ),
            ],
          ),
          SizedBox(
            height: 260,
            child: AttendanceLineChart(
              history: result.history,
              to: end.isBefore(result.from) ? result.from : end,
              target: result.target,
              projected: result.lines.take(hasPlan ? 3 : 2).toList(),
              scenarioReveal: reveal,
            ),
          ),
          Text(attendanceChartGestureHint, style: theme.textTheme.bodySmall),
        ],
        const Divider(height: 1),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppDimens.space2,
                children: [
                  Text(
                    estimated ? 'When does your term end?' : 'Term ends $date',
                    style: theme.textTheme.titleSmall,
                  ),
                  if (estimated)
                    Text(
                      'We\'re guessing $date. Set the real date for exact '
                      'numbers.',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppDimens.space8),
            if (!estimated)
              IconButton(
                tooltip: 'Use an estimated date',
                onPressed: onResetEnd,
                icon: const Icon(Icons.restart_alt_rounded, size: 20),
              ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: theme.textTheme.labelLarge,
              ),
              onPressed: onPickEnd,
              child: Text(estimated ? 'Set date' : 'Change'),
            ),
          ],
        ),
      ],
    );
  }
}

/// The graph's key, large enough to read as the figures themselves.
class _Legend extends StatelessWidget {
  const _Legend({required this.entries});

  final List<({Color color, String label, double? percent, bool dashed})>
  entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        const gap = AppDimens.space12;
        final columns = bounds.maxWidth >= 520 ? entries.length : 2;
        final width = (bounds.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final entry in entries)
              SizedBox(
                width: width,
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: AppDimens.space6,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 3,
                            child: Row(
                              spacing: 3,
                              children: [
                                for (var i = 0; i < (entry.dashed ? 2 : 1); i++)
                                  Expanded(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: entry.color,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                      child: const SizedBox.expand(),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Text(
                              entry.label,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppDimens.space2),
                      // Holding the plan's place keeps the graph still when one
                      // is made, and says where to make it.
                      if (entry.percent case final percent?)
                        Text(
                          '${percent.toStringAsFixed(1)}%',
                          style: theme.textTheme.titleLarge,
                        )
                      else
                        Text(
                          'Choose below',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontSize: 14,
                            height: 1.55,
                            fontWeight: FontWeight.w500,
                            color: theme.textTheme.bodySmall?.color,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Remark extends StatelessWidget {
  const _Remark({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space12,
        vertical: AppDimens.space10,
      ),
      decoration: BoxDecoration(
        color: colors.warningContainer,
        borderRadius: AppDimens.brSm,
      ),
      child: Row(
        spacing: AppDimens.space8,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: colors.onWarningContainer,
          ),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colors.onWarningContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlannerCard extends StatelessWidget {
  const _PlannerCard({
    required this.mode,
    required this.onMode,
    required this.children,
  });

  final ForecastAbsenceMode mode;
  final ValueChanged<ForecastAbsenceMode> onMode;
  final List<Widget> children;

  static const _modes = [
    (ForecastAbsenceMode.specific, 'Some days', Icons.event_outlined),
    (ForecastAbsenceMode.range, 'A trip', Icons.luggage_outlined),
    (ForecastAbsenceMode.recurring, 'Every week', Icons.repeat_rounded),
    (ForecastAbsenceMode.count, 'A number', Icons.tag_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _ForecastCard(
      children: [
        Text('Can I take time off?', style: theme.textTheme.titleMedium),
        Text(
          'Choose what you want to miss and see if it\'s safe.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: AppDimens.space2),
        LayoutBuilder(
          builder: (context, bounds) {
            // Four across only where the labels fit on one line.
            final columns = bounds.maxWidth >= 460 ? 4 : 2;
            const gap = AppDimens.space8;
            final width = (bounds.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (value, label, icon) in _modes)
                  SizedBox(
                    width: width,
                    child: _ForecastModeButton(
                      label: label,
                      icon: icon,
                      selected: value == mode,
                      onPressed: () => onMode(value),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: AppDimens.space4),
        // The date-range picker explains itself.
        if (mode != ForecastAbsenceMode.range)
          Text(switch (mode) {
            ForecastAbsenceMode.recurring =>
              'Skip the same day or time every week until term ends.',
            ForecastAbsenceMode.count =>
              'Not sure when? Try a number, spread over the term.',
            _ => 'Tap the days you want off.',
          }, style: theme.textTheme.bodySmall),
        AnimatedSize(
          duration: AppMotion.duration(context, AppMotion.standard),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: Column(
            key: ValueKey(mode),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.space8,
            children: children,
          ),
        ),
      ],
    );
  }
}

/// Yes, careful or no, with the reason in one or two sentences.
class _PlanResult extends StatelessWidget {
  const _PlanResult({required this.outcome, required this.summary});

  final PlanOutcome? outcome;
  final AbsenceImpactSummary? summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final result = outcome;
    if (result == null) {
      return Text(
        'Your answer appears here once you choose.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall,
      );
    }
    final goal = _percent(result.target);
    final finish = _percent(result.finalPercent);
    final verdict = result.verdict;
    final (
      String title,
      Color ink,
      Color fill,
      IconData icon,
    ) = switch (verdict) {
      PlanVerdict.noClasses => (
        'You have no classes then',
        colors.onSuccessContainer,
        colors.successContainer,
        Icons.event_available_rounded,
      ),
      PlanVerdict.safe => (
        'Yes, you can',
        colors.onSuccessContainer,
        colors.successContainer,
        Icons.check_circle_rounded,
      ),
      PlanVerdict.subjectsShort => (
        result.subjects.length == 1
            ? 'Careful with ${result.subjects.single.name}'
            : 'Careful with ${result.subjects.length} subjects',
        colors.onWarningContainer,
        colors.warningContainer,
        Icons.warning_amber_rounded,
      ),
      PlanVerdict.overallShort => (
        'Not safe',
        colors.onDangerContainer,
        colors.dangerContainer,
        Icons.cancel_rounded,
      ),
      PlanVerdict.outOfReach => (
        '$goal is already out of reach',
        colors.onDangerContainer,
        colors.dangerContainer,
        Icons.cancel_rounded,
      ),
    };
    final message = switch (verdict) {
      PlanVerdict.noClasses =>
        'Taking this time off won\'t change your attendance.',
      PlanVerdict.safe =>
        'You\'d miss ${_lectures(result.missed)} and finish the term at '
            '$finish. Your target is $goal.',
      PlanVerdict.subjectsShort =>
        'Overall you\'d finish at $finish, which is fine. But you\'d miss the '
            'target in:',
      PlanVerdict.overallShort =>
        'You\'d miss ${_lectures(result.missed)} and finish at $finish, below '
            '$goal. Attend at least ${result.shortfall} of them to stay on '
            'target.',
      PlanVerdict.outOfReach =>
        'You\'d finish at $finish. Even attending everything wouldn\'t reach '
            '$goal this term.',
    };
    final body = theme.textTheme.bodyMedium?.copyWith(color: ink);
    final listSubjects =
        result.subjects.isNotEmpty && verdict != PlanVerdict.outOfReach;
    return Semantics(
      liveRegion: true,
      container: true,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.standard),
        padding: const EdgeInsets.all(AppDimens.space16),
        decoration: BoxDecoration(color: fill, borderRadius: AppDimens.brMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppDimens.space8,
          children: [
            Row(
              spacing: AppDimens.space8,
              children: [
                Icon(icon, color: ink, size: 24),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleLarge?.copyWith(color: ink),
                  ),
                ),
              ],
            ),
            Text(message, style: body),
            if (listSubjects) ...[
              if (verdict == PlanVerdict.overallShort)
                Text('These subjects would fall short too:', style: body),
              for (final subject in result.subjects)
                Text(
                  '${subject.name}: ${_percent(subject.percent)}, needs '
                  '${_percent(subject.target)}',
                  style: body?.copyWith(fontWeight: FontWeight.w600),
                ),
            ],
            if (result.lowest case final lowest?)
              Text(
                'You\'d dip to ${_percent(lowest)} on the way'
                '${result.recoveryDate == null ? '.' : ', and be back at $goal by ${DateFormat('d MMM').format(result.recoveryDate!)}.'}',
                style: body,
              ),
            if (verdict != PlanVerdict.noClasses)
              Text(
                'This assumes you attend everything else.',
                style: theme.textTheme.bodySmall?.copyWith(color: ink),
              ),
            if (summary case final summary? when result.missed > 0)
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: ink,
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => showAppModalSheet<void>(
                  context: context,
                  builder: (_) => Padding(
                    padding: const EdgeInsets.all(AppDimens.space16),
                    child: AttendanceAbsenceSummary(summary: summary),
                  ),
                ),
                child: const Text('See every subject'),
              ),
          ],
        ),
      ),
    );
  }
}

class _SubjectBudgets extends StatelessWidget {
  const _SubjectBudgets({required this.budgets, required this.onOpen});

  final List<SubjectBudget> budgets;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppDimens.space4,
              children: [
                Text(
                  'How many can I miss in each subject?',
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  'Tightest first. Tap one to see its graph.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          for (final (index, budget) in budgets.indexed) ...[
            if (index > 0) const Divider(height: 1, indent: 16, endIndent: 16),
            InkWell(
              onTap: () => onOpen(budget.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.space16,
                  vertical: AppDimens.space12,
                ),
                child: Row(
                  spacing: AppDimens.space12,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: AppDimens.space2,
                        children: [
                          Text(budget.name, style: theme.textTheme.titleSmall),
                          Text(
                            '${_percent(budget.percent)} now, needs '
                            '${_percent(budget.target)}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    _BudgetBadge(budget: budget, colors: colors),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: AppDimens.space4),
        ],
      ),
    );
  }
}

class _BudgetBadge extends StatelessWidget {
  const _BudgetBadge({required this.budget, required this.colors});

  final SubjectBudget budget;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final (label, ink, fill) = budget.left == 0
        ? ('None left', colors.onWarningContainer, colors.warningContainer)
        : budget.maxMiss < 0
        ? ('Out of reach', colors.onDangerContainer, colors.dangerContainer)
        : budget.maxMiss == 0
        ? ('Miss none', colors.onDangerContainer, colors.dangerContainer)
        : (
            '${budget.maxMiss} of ${budget.left}',
            colors.onSuccessContainer,
            colors.successContainer,
          );
    return Container(
      constraints: const BoxConstraints(minWidth: 72),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: fill, borderRadius: AppDimens.brSm),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(color: ink),
      ),
    );
  }
}

class _ForecastModeButton extends StatelessWidget {
  const _ForecastModeButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lightSelection = selected && theme.brightness == Brightness.light;
    final shape = GlassBorder(
      borderRadius: AppDimens.brMd,
      brightness: theme.brightness,
      tint: selected ? theme.colorScheme.primary : null,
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
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
                Flexible(
                  child: Text(
                    label,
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
              ],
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
  const _ForecastCard({
    required this.children,
    this.spacing = AppDimens.space8,
  });

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: spacing,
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
          // Chips bring their own touch margin above and below.
          runSpacing: 0,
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
                    fontWeight: selection.contains(entry.key)
                        ? FontWeight.w700
                        : null,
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
