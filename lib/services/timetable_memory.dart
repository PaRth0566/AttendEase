import 'dart:convert';

/// What the student has told the app about one semester's timetable: the days
/// they edited, and their answers to its questions. Everything else is worked
/// out afresh from the attendance records on every sync.
///
/// Subjects are kept by name, as SAP writes them, so they survive a report
/// being imported into a clean app.
class TimetableMemory {
  const TimetableMemory({this.plans = const {}, this.answers = const []});

  /// Weekday (`DateTime.monday`…) → the student's own version of it.
  final Map<int, DayPlan> plans;
  final List<SlotAnswer> answers;

  bool get isEmpty => plans.isEmpty && answers.isEmpty;

  /// [answer] on record, in place of any earlier one for the same period.
  TimetableMemory withAnswer(SlotAnswer answer) => TimetableMemory(
    plans: plans,
    answers: [
      for (final a in answers)
        if (a.day != answer.day ||
            a.minutes.isEmpty != answer.minutes.isEmpty ||
            !a.minutes.every(answer.minutes.contains))
          a,
      answer,
    ],
  );

  /// [changed] days replaced. Earlier answers about them no longer apply.
  TimetableMemory withPlans(Map<int, DayPlan> changed) => TimetableMemory(
    plans: {...plans, ...changed},
    answers: [
      for (final a in answers)
        if (!changed.containsKey(a.day)) a,
    ],
  );

  /// The same notes after the student renamed subjects, old name → new.
  TimetableMemory renamed(Map<String, String> names) => TimetableMemory(
    plans: {
      for (final MapEntry(key: day, value: plan) in plans.entries)
        day: DayPlan(
          since: plan.since,
          slots: [
            for (final s in plan.slots)
              PlannedLecture(names[s.subject] ?? s.subject, s.minute),
          ],
        ),
    },
    answers: [
      for (final a in answers)
        SlotAnswer(
          day: a.day,
          minutes: a.minutes,
          subjects: [for (final s in a.subjects) names[s] ?? s],
          asOf: a.asOf,
          keepDay: a.keepDay,
        ),
    ],
  );

  String encode() => jsonEncode({
    'v': 1,
    'plans': {for (final e in plans.entries) '${e.key}': e.value._toJson()},
    'answers': [for (final a in answers) a._toJson()],
  });

  /// Reads [encode]'s output; empty for anything unreadable, since the records
  /// can rebuild a timetable without it.
  factory TimetableMemory.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const TimetableMemory();
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return TimetableMemory(
        plans: {
          for (final e in (json['plans'] as Map<String, dynamic>).entries)
            int.parse(e.key): DayPlan._fromJson(
              e.value as Map<String, dynamic>,
            ),
        },
        answers: [
          for (final a in json['answers'] as List)
            SlotAnswer._fromJson(a as Map<String, dynamic>),
        ],
      );
    } on Object {
      return const TimetableMemory();
    }
  }
}

/// One weekday as the student gave it.
class DayPlan {
  const DayPlan({required this.slots, this.since = ''});

  final List<PlannedLecture> slots;

  /// Only lectures after this date (`yyyy-MM-dd`) can disagree with the plan.
  final String since;

  Map<String, dynamic> _toJson() => {
    'since': since,
    'slots': [
      for (final s in slots) {'s': s.subject, 'm': ?s.minute},
    ],
  };

  factory DayPlan._fromJson(Map<String, dynamic> j) => DayPlan(
    since: j['since'] as String? ?? '',
    slots: [
      // 1.1.4 could store a lecture it had no subject for.
      for (final s in j['slots'] as List)
        if (s['s'] case final String subject)
          PlannedLecture(subject, (s['m'] as num?)?.toInt()),
    ],
  );
}

class PlannedLecture {
  const PlannedLecture(this.subject, this.minute);

  final String subject;

  /// Start time in minutes since midnight; null when SAP has none for it.
  final int? minute;
}

/// The student's answer about one period, or with no [minutes], a whole day.
class SlotAnswer {
  const SlotAnswer({
    required this.day,
    required this.minutes,
    required this.subjects,
    required this.asOf,
    this.keepDay = false,
  });

  final int day;
  final List<int> minutes;

  /// What is taught then. Empty: nothing regular.
  final List<String> subjects;

  /// For a whole-day answer: lectures do still happen on it.
  final bool keepDay;

  /// The latest record when it was given; only later ones can overtake it.
  final String asOf;

  Map<String, dynamic> _toJson() => {
    'd': day,
    'm': minutes,
    's': subjects,
    'on': asOf,
    if (keepDay) 'keep': true,
  };

  factory SlotAnswer._fromJson(Map<String, dynamic> j) => SlotAnswer(
    day: (j['d'] as num).toInt(),
    minutes: [for (final m in j['m'] as List) (m as num).toInt()],
    subjects: [for (final s in j['s'] as List) s as String],
    asOf: j['on'] as String,
    keepDay: j['keep'] == true,
  );
}
