import 'dart:math' as math;

import '../models/attendance_schedule.dart';
import '../models/subject.dart';
import 'attendance_absence.dart';
import 'attendance_projection.dart';

/// How much room one subject has left before the term ends.
class SubjectBudget {
  const SubjectBudget({
    required this.id,
    required this.name,
    required this.percent,
    required this.target,
    required this.left,
    required this.maxMiss,
  });

  final int id;
  final String name;
  final double percent;
  final double target;

  /// Lectures still to come.
  final int left;

  /// Lectures that can be missed. Negative when the target is out of reach.
  final int maxMiss;

  /// Every subject with a target of its own, tightest first.
  static List<SubjectBudget> build({
    required ProjectionSchedule report,
    required Iterable<Subject> subjects,
    required DateTime end,
  }) {
    final budgets = <SubjectBudget>[];
    for (final subject in subjects) {
      if (subject.requiredPercent <= 0) continue;
      final projection = Projection.build(
        report: report,
        target: subject.requiredPercent,
        end: end,
        subjectId: subject.id,
      );
      if (projection == null) continue;
      budgets.add(
        SubjectBudget(
          id: subject.id!,
          name: subject.name,
          percent: projection.pct,
          target: subject.requiredPercent,
          left: projection.left,
          maxMiss: math.min(projection.maxMiss!, projection.left),
        ),
      );
    }
    return budgets..sort((a, b) {
      final room = a.maxMiss.compareTo(b.maxMiss);
      return room != 0 ? room : a.percent.compareTo(b.percent);
    });
  }
}

/// A subject that finishes under its target if the plan goes ahead.
typedef SubjectShortfall = ({String name, double percent, double target});

enum PlanVerdict { noClasses, safe, subjectsShort, overallShort, outOfReach }

/// What a plan to miss lectures does to the term, whichever way it was made.
class PlanOutcome {
  const PlanOutcome({
    required this.missed,
    required this.finalPercent,
    required this.target,
    required this.shortfall,
    required this.subjects,
    this.lowest,
    this.recoveryDate,
  });

  final int missed;
  final double finalPercent;
  final double target;

  /// Lectures too few at the end of term to meet [target].
  final int shortfall;
  final List<SubjectShortfall> subjects;

  /// Set when attendance falls under [target] on the way but recovers.
  final double? lowest;
  final DateTime? recoveryDate;

  PlanVerdict get verdict {
    if (shortfall > missed) return PlanVerdict.outOfReach;
    if (shortfall > 0) return PlanVerdict.overallShort;
    if (subjects.isNotEmpty) return PlanVerdict.subjectsShort;
    return missed == 0 ? PlanVerdict.noClasses : PlanVerdict.safe;
  }

  factory PlanOutcome.fromDates(AbsenceImpactSummary summary) {
    final overall = summary.overall;
    final dips = overall.shortfall == 0 && overall.dipsBelowTarget;
    return PlanOutcome(
      missed: overall.missed,
      finalPercent: overall.finalPct,
      target: overall.target ?? 0,
      shortfall: overall.shortfall,
      lowest: dips ? overall.lowestOnMissedDay : null,
      recoveryDate: dips ? overall.recoveryDate : null,
      subjects: [
        for (final subject in summary.subjects)
          // Only what this plan causes. A subject it doesn't touch is short
          // with or without it.
          if (subject.shortfall > 0 && subject.missed > 0)
            (
              name: subject.name,
              percent: subject.finalPct,
              target: subject.target!,
            ),
      ],
    );
  }

  /// For plans that are a weekly habit or a plain number of lectures.
  static PlanOutcome? fromScenario({
    required ProjectionSchedule report,
    required DateTime end,
    required double target,
    required Iterable<Subject> subjects,
    required CustomScenario scenario,
  }) {
    final overall = Projection.build(
      report: report,
      target: target,
      end: end,
      custom: scenario,
    );
    if (overall == null) return null;
    int missedIn(Projection p) =>
        (p.lines.first.attended - p.lines.last.attended).round();

    final missed = missedIn(overall);
    final total = overall.total + overall.left;
    final attended = overall.attended + overall.left - missed;
    return PlanOutcome(
      missed: missed,
      finalPercent: overall.lines.last.finalPct,
      target: target,
      shortfall: math.max(
        0,
        (target / 100 * total - 1e-9).ceil() - attended,
      ),
      subjects: [
        // A plain count doesn't say which subjects are missed.
        if (!scenario.countMode)
          for (final subject in subjects)
            if (subject.requiredPercent > 0)
              if (Projection.build(
                    report: report,
                    target: subject.requiredPercent,
                    end: end,
                    subjectId: subject.id,
                    custom: scenario,
                  )
                  case final own?
                  when missedIn(own) > 0 &&
                      own.lines.last.finalPct < subject.requiredPercent - 1e-9)
                (
                  name: subject.name,
                  percent: own.lines.last.finalPct,
                  target: subject.requiredPercent,
                ),
      ],
    );
  }
}
