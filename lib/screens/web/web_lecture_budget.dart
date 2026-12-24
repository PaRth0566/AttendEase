import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../services/web_report_store.dart';
import 'web_rendering.dart';
import 'web_ui.dart';

typedef SubjectBudget = ({
  String name,
  int needed,
  int open,
  double target,
  double bestPercent,
});

class LectureBudget {
  final DateTime first;
  final DateTime last;
  final int scheduled;
  final int open;
  final int overallNeeded;
  final double bestOverallPercent;
  final List<SubjectBudget> subjects;

  const LectureBudget._({
    required this.first,
    required this.last,
    required this.scheduled,
    required this.open,
    required this.overallNeeded,
    required this.bestOverallPercent,
    required this.subjects,
  });

  int get subjectMinimum => subjects.fold(0, (sum, item) => sum + item.needed);
  int get minimum => math.max(overallNeeded, subjectMinimum);
  bool get reachable =>
      overallNeeded <= open && subjects.every((s) => s.needed <= s.open);

  static LectureBudget? fromReport(WebReport report, int horizon) {
    final from = report.lastRecordedDay;
    if (from == null) return null;
    final slots = report.nextScheduled(from, horizon);
    if (slots.isEmpty) return null;

    final simulated = <String, String>{};
    final present = <int, int>{};
    final held = <int, int>{};
    final undecided = <int, int>{};

    void increment(Map<int, int> counts, int id) {
      counts[id] = (counts[id] ?? 0) + 1;
    }

    for (final lecture in report.lectures) {
      if (lecture.status != 'P' && lecture.status != 'A') continue;
      if (lecture.simulated) {
        simulated[lecture.key] = lecture.status;
      } else {
        increment(held, lecture.subjectId);
        if (lecture.status == 'P') increment(present, lecture.subjectId);
      }
    }
    for (final slot in slots) {
      final id = slot.subjectId;
      increment(held, id);
      final status = simulated[slot.key];
      if (status == null) increment(undecided, id);
      if (status == 'P') increment(present, id);
    }

    // The denominator at the checkpoint is fixed. Each subject's minimum
    // contributes to the overall minimum, since one lecture counts for both.
    int needed(int attended, int total, double target) =>
        math.max(0, (total * target / 100 - 1e-9).ceil() - attended);
    final subjects = <SubjectBudget>[];
    if (!report.isJunior) {
      for (final s in report.subjects) {
        final total = held[s.id] ?? 0;
        final attended = present[s.id] ?? 0;
        final open = undecided[s.id] ?? 0;
        final minimum = needed(attended, total, s.requiredPercent);
        if (minimum > 0) {
          subjects.add((
            name: s.name,
            needed: minimum,
            open: open,
            target: s.requiredPercent,
            bestPercent: percentOf(attended + open, total),
          ));
        }
      }
      subjects.sort((a, b) {
        final aBlocked = a.needed > a.open, bBlocked = b.needed > b.open;
        if (aBlocked != bBlocked) return aBlocked ? -1 : 1;
        final order = b.needed.compareTo(a.needed);
        return order == 0 ? a.name.compareTo(b.name) : order;
      });
    }
    int sum(Map<int, int> counts) => counts.values.fold(0, (a, b) => a + b);
    final attended = sum(present), total = sum(held), open = sum(undecided);
    return LectureBudget._(
      first: slots.first.day!,
      last: slots.last.day!,
      scheduled: slots.length,
      open: open,
      overallNeeded: needed(attended, total, report.effectiveOverallTarget),
      bestOverallPercent: percentOf(attended + open, total),
      subjects: subjects,
    );
  }
}

class WebLectureBudget extends StatefulWidget {
  final WebReport report;
  const WebLectureBudget({super.key, required this.report});

  @override
  State<WebLectureBudget> createState() => _WebLectureBudgetState();
}

class _WebLectureBudgetState extends State<WebLectureBudget> {
  // Reports without a term end can generate an open-ended weekly schedule.
  static const _maxCustomHorizon = 10000;
  int _horizon = 10;
  int? _customHorizon;
  bool _usingCustom = false;
  bool _expanded = false;
  late LectureBudget? _budget = LectureBudget.fromReport(
    widget.report,
    _horizon,
  );

  @override
  void didUpdateWidget(WebLectureBudget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.report != oldWidget.report) {
      _budget = LectureBudget.fromReport(widget.report, _horizon);
    }
  }

  void _selectHorizon(int count, {bool custom = false}) {
    if (_horizon == count && _usingCustom == custom) return;
    setState(() {
      _horizon = count;
      _usingCustom = custom;
      if (custom) _customHorizon = count;
      _budget = LectureBudget.fromReport(widget.report, count);
    });
  }

  Future<void> _pickHorizon() async {
    final form = GlobalKey<FormState>();
    var value = '${_customHorizon ?? _horizon}';
    final count = await showWebDialog<int>(
      context: context,
      maxWidth: 360,
      builder: (context) {
        final p = WebPalette.of(context);
        void apply() {
          if (form.currentState!.validate()) {
            Navigator.of(context).pop(int.parse(value));
          }
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Custom lecture budget',
                  style: display(20, p.ink, weight: FontWeight.w700),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: value,
                  decoration: const InputDecoration(
                    labelText: 'Number of lectures',
                  ),
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (text) => value = text,
                  onFieldSubmitted: (_) => apply(),
                  validator: (text) {
                    final count = int.tryParse(text ?? '');
                    if (count == null ||
                        count < 1 ||
                        count > _maxCustomHorizon) {
                      return 'Enter a number from 1 to 10,000.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    WebButton.secondary(
                      label: 'Cancel',
                      compact: true,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    WebButton(label: 'Apply', compact: true, onPressed: apply),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (mounted && count != null) _selectHorizon(count, custom: true);
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final report = widget.report;
    final budget = _budget;
    final pad = webNarrow(context) ? 18.0 : 24.0;
    final controls = GlassFlow(
      child: WebControlGrid(
        minItemWidth: 72,
        maxColumns: 3,
        children: [
          for (final n in [10, 20])
            WebChoiceChip(
              label: 'Next $n',
              selected: !_usingCustom && _horizon == n,
              onSelected: (_) => _selectHorizon(n),
            ),
          WebChoiceChip(
            label: 'Custom',
            selected: _usingCustom,
            onSelected: (_) => _pickHorizon(),
          ),
        ],
      ),
    );
    final dates = DateFormat('d MMM');
    final fullDate = DateFormat('d MMM yyyy');
    String dateRange(LectureBudget result) {
      final end = fullDate.format(result.last);
      if (result.first == result.last) return end;
      final start = (result.first.year == result.last.year ? dates : fullDate)
          .format(result.first);
      return '$start – $end';
    }

    return WebPanel(
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Lecture budget',
                style: display(21, p.ink, weight: FontWeight.w700),
              ),
              controls,
            ],
          ),
          const SizedBox(height: 12),
          AnimatedSize(
            duration: WebRendering.duration(
              context,
              const Duration(milliseconds: 240),
            ),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (budget == null)
                  Text(
                    'No timetable slots after this report. Check your timetable and term end date.',
                    style: sans(14, p.muted, height: 1.5),
                  )
                else ...[
                  Text(
                    _usingCustom
                        ? 'Next $_horizon lectures · ${dateRange(budget)}'
                        : 'From your report · ${dateRange(budget)}',
                    style: sans(12.5, p.muted, weight: FontWeight.w500),
                  ),
                  if (_usingCustom && budget.scheduled < _horizon) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Only ${budget.scheduled} scheduled before the term ends.',
                      style: sans(12.5, p.muted),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    !budget.reachable
                        ? 'More lectures needed'
                        : budget.open == 0
                        ? 'Targets met'
                        : 'Attend ${budget.minimum} of ${budget.open}',
                    style: display(
                      32,
                      budget.reachable ? p.ink : p.warn,
                      height: 1.16,
                      spacing: -1,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    !budget.reachable
                        ? 'Even full attendance leaves a target unmet by ${dates.format(budget.last)}.'
                        : budget.open == 0
                        ? 'Your calendar already covers all ${budget.scheduled} scheduled lectures.'
                        : report.isJunior
                        ? 'Minimum to finish these lectures at ${formatPercent(report.effectiveOverallTarget)} overall.'
                        : 'Minimum to finish these lectures on target overall and in each subject.',
                    style: sans(14, p.muted, height: 1.45),
                  ),
                  if (budget.reachable && budget.open > 0) ...[
                    const SizedBox(height: 14),
                    if (budget.open > 20)
                      WebMeter(
                        value: budget.minimum / budget.open,
                        color: p.accent,
                      )
                    else
                      Row(
                        children: [
                          for (var slot = 0; slot < budget.open; slot++) ...[
                            if (slot > 0) const SizedBox(width: 3),
                            Expanded(
                              child: Container(
                                height: 5,
                                decoration: BoxDecoration(
                                  color: slot < budget.minimum
                                      ? p.accent
                                      : p.ruleStrong,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    const SizedBox(height: 8),
                    Text(
                      budget.minimum == budget.open
                          ? 'No room to miss a lecture in this window.'
                          : 'Room to miss up to ${budget.open - budget.minimum}'
                                '${budget.subjects.isEmpty ? '.' : ' if the subject minimums are met.'}',
                      style: sans(13, p.muted, height: 1.45),
                    ),
                  ],
                  if (budget.scheduled != budget.open &&
                      (budget.open > 0 || !budget.reachable)) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Calendar marks already fix ${budget.scheduled - budget.open} of ${budget.scheduled} outcomes.',
                      style: sans(12.5, p.muted),
                    ),
                  ],
                  if (budget.overallNeeded > budget.open) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Best overall ${formatPercent(budget.bestOverallPercent)} · target ${formatPercent(report.effectiveOverallTarget)}',
                      style: sans(13, p.warn, weight: FontWeight.w600),
                    ),
                  ],
                  if (budget.subjects.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Hairline(),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => setState(() => _expanded = !_expanded),
                        style: TextButton.styleFrom(
                          foregroundColor: p.accent,
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                        ),
                        icon: Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 19,
                        ),
                        label: Text(
                          _expanded
                              ? 'Hide subject breakdown'
                              : 'See subject breakdown',
                          style: sans(13, p.accent, weight: FontWeight.w600),
                        ),
                      ),
                    ),
                    if (_expanded)
                      for (final s in budget.subjects)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 7),
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 2,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              Text(
                                s.name,
                                style: sans(13, p.ink, weight: FontWeight.w600),
                              ),
                              Text(
                                s.needed > s.open
                                    ? 'Best ${formatPercent(s.bestPercent)} · target ${formatPercent(s.target)}'
                                    : 'Attend ${s.needed} of ${s.open}',
                                style: sans(
                                  13,
                                  s.needed > s.open ? p.warn : p.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                    if (_expanded &&
                        budget.reachable &&
                        budget.minimum > budget.subjectMinimum)
                      Text(
                        'Plus ${budget.minimum - budget.subjectMinimum} more in any subject for your overall target.',
                        style: sans(13, p.muted, height: 1.4),
                      ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
