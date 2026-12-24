import 'timetable_memory.dart';

/// Works out the weekly timetable from the lectures SAP has recorded, and says
/// where it needs the student's help.
///
/// It runs again on every sync, over everything recorded so far, so the
/// timetable follows the college as it settles. Three things feed it:
///
///   1. **the records** — a lecture that keeps happening at the same time on
///      the same weekday is on the timetable;
///   2. **a plan** for a weekday, when the student has uploaded their timetable
///      or edited that day by hand. The records are then checked against it
///      instead of building the day from nothing;
///   3. **answers** the student gave to earlier questions.
///
/// Anything the records settle by themselves is never asked about. A question
/// is raised only when they genuinely point two ways, and it disappears on its
/// own if the following weeks make the answer clear.

/// One recurring lecture in a weekly timetable.
typedef InferredSlot = ({String subject, String time, int minute});

final _spaces = RegExp(r'\s+');
final _clock = RegExp(r'^\s*(\d{1,2})[:.](\d{2})(?:[:.]\d{2})?\s*([AaPp])?');

/// Matches the same course across rows, reports and uploaded timetables.
String subjectKey(String name) =>
    name.trim().replaceAll(_spaces, ' ').toLowerCase();

/// Minutes since midnight for `9:20:01 AM`, `9:20 AM` or `13:30`; 0 when the
/// text is not a time.
int clockMinutes(String time) {
  final m = _clock.firstMatch(time);
  if (m == null) return 0;
  var hours = int.parse(m.group(1)!);
  final half = m.group(3)?.toUpperCase();
  if (half == 'P' && hours < 12) hours += 12;
  if (half == 'A' && hours == 12) hours = 0;
  return hours * 60 + int.parse(m.group(2)!);
}

/// `560` → `9:20 AM`.
String clockLabel(int minute) {
  final hour = minute ~/ 60 % 24;
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  return '$h12:${(minute % 60).toString().padLeft(2, '0')} '
      '${hour < 12 ? 'AM' : 'PM'}';
}

/// A `yyyy-MM-dd` date in UTC, so no day is ever 23 or 25 hours long.
DateTime? _utc(String date) => DateTime.tryParse('${date}T00Z');

enum TimetableQuestionKind {
  /// Two or more subjects keep turning up in the same period.
  which,

  /// A lecture on the timetable has stopped appearing.
  stillOn,

  /// A lecture that isn't on the student's own timetable keeps happening.
  extra,

  /// A whole weekday has had no lectures for weeks.
  dayQuiet,
}

/// One answer the student can tap, with what the records say for it.
class TimetableOption {
  const TimetableOption(this.subject, {this.seen = 0, this.lastSeen});

  final String subject;

  /// On how many of [TimetableQuestion.weeks] SAP recorded it.
  final int seen;
  final String? lastSeen;
}

/// Something only the student can settle.
class TimetableQuestion {
  const TimetableQuestion({
    required this.kind,
    required this.day,
    required this.minutes,
    required this.options,
    required this.weeks,
    required this.asOf,
  });

  final TimetableQuestionKind kind;

  /// `DateTime.monday`…
  final int day;

  /// When the lectures in question start. Empty for a whole-day question.
  final List<int> minutes;

  /// The subjects to choose from, the likeliest first. Empty for a whole-day
  /// question.
  final List<TimetableOption> options;

  /// How many of that weekday's latest dates the evidence covers.
  final int weeks;

  /// The latest date recorded for that weekday, which the answer is based on.
  final String asOf;

  /// The answer that puts [subject] in this period, or nothing when null.
  SlotAnswer answer(String? subject) =>
      SlotAnswer(day: day, minutes: minutes, subjects: [?subject], asOf: asOf);

  /// The answer to a whole-day question.
  SlotAnswer answerDay({required bool stillOn}) => SlotAnswer(
    day: day,
    minutes: const [],
    subjects: const [],
    keepDay: stillOn,
    asOf: asOf,
  );
}

class LearnedTimetable {
  const LearnedTimetable({
    required this.days,
    required this.questions,
    required this.memory,
    required this.stillLearning,
  });

  /// Weekday → its lectures in time order. A weekday nothing is known about is
  /// absent; one known to be free is present and empty.
  final Map<int, List<InferredSlot>> days;
  final List<TimetableQuestion> questions;

  /// The memory it was given, minus answers the records have since overtaken.
  final TimetableMemory memory;

  /// The semester is too young for the records alone to be trusted, and no
  /// timetable has been uploaded.
  final bool stillLearning;
}

/// One lecture seen in a period on one date.
class _Sighting {
  const _Sighting(this.subject, this.time, this.minute, {this.pending = false});
  final String subject;
  final String time;
  final int minute;

  /// Not marked yet (NU).
  final bool pending;
}

/// Every date a weekday was taught on → period → its lectures.
class _DayRecords {
  _DayRecords(this.byDate) : dates = byDate.keys.toList()..sort();

  final Map<String, Map<int, List<_Sighting>>> byDate;
  final List<String> dates;

  _DayRecords after(String date) => _DayRecords({
    for (final e in byDate.entries)
      if (e.key.compareTo(date) > 0) e.key: e.value,
  });

  List<String> latest(int n) =>
      dates.sublist(dates.length <= n ? 0 : dates.length - n);

  List<String> subjectsAt(String date, int bucket) =>
      [for (final s in byDate[date]![bucket] ?? const <_Sighting>[]) s.subject]
        ..sort();

  /// The dates that held anything in [bucket].
  List<String> held(int bucket) => [
    for (final d in dates)
      if (byDate[d]![bucket] != null) d,
  ];

  int taughtOn(String date, String subject) => [
    for (final lectures in byDate[date]!.values)
      for (final s in lectures)
        if (s.subject == subject) s,
  ].length;

  /// The three dates before the latest: what this weekday was like until now.
  late final List<String> _before = dates.length < 2
      ? dates
      : dates.sublist(
          dates.length <= 4 ? 0 : dates.length - 4,
          dates.length - 1,
        );

  /// How many lectures of [subject] this weekday held until now.
  int usual(String subject) {
    final tally = <int, int>{};
    for (final d in _before) {
      final n = taughtOn(d, subject);
      if (n > 0) tally[n] = (tally[n] ?? 0) + 1;
    }
    if (tally.isEmpty) return 0;
    return tally.entries
        .reduce(
          (a, b) => b.value > a.value || (b.value == a.value && b.key > a.key)
              ? b
              : a,
        )
        .key;
  }

  /// The subject has moved, so its old period is no longer its own: on the
  /// latest date it wasn't here, and was taught as often as usual, some of it
  /// in a period that is new to it. Without a new period it was only cancelled
  /// here that day.
  bool movedAway(String subject, int bucket) {
    final latest = dates.last;
    if (subjectsAt(latest, bucket).contains(subject)) return false;
    final usually = usual(subject);
    if (usually == 0 || taughtOn(latest, subject) < usually) return false;
    return byDate[latest]!.keys.any(
      (b) =>
          subjectsAt(latest, b).contains(subject) &&
          _before.where((d) => subjectsAt(d, b).contains(subject)).length * 2 <
              _before.length,
    );
  }

  bool heldNear(String date, int minute, int within, [String? subject]) =>
      byDate[date]!.entries.any(
        (e) =>
            (e.key - minute).abs() < within &&
            (subject == null || e.value.any((s) => s.subject == subject)),
      );

  /// The time as SAP last wrote it for [subject] around [minute].
  InferredSlot slotFor(String subject, int minute, int within) {
    for (final d in dates.reversed) {
      for (final e in byDate[d]!.entries) {
        if ((e.key - minute).abs() >= within) continue;
        for (final s in e.value) {
          if (s.subject == subject) {
            return (subject: subject, time: s.time, minute: s.minute);
          }
        }
      }
    }
    return (subject: subject, time: clockLabel(minute), minute: minute);
  }
}

class TimetableLearner {
  TimetableLearner._();

  /// How long new lectures are taken at their word. Before this many weeks a
  /// lecture in a free period goes straight onto the timetable; after it, one
  /// has to happen twice, because by then a single one is usually an extra.
  static const _settlingWeeks = 4;

  /// Weekday → the slots proven by repetition alone, in time order.
  ///
  /// Slot by slot — a weekday and a start time — because that is what a
  /// timetable is, and because the things that muddy the data act on slots: a
  /// substitution puts another subject in the period for a week, a timetable
  /// change moves or replaces the slot for good. See [_settled].
  static Map<int, List<InferredSlot>> settledSlots(
    List<Map<String, String>> records,
  ) {
    final byDay = _index(records, needTime: false);
    return {
      for (final day in byDay.keys.toList()..sort())
        if (_settled(byDay[day]!) case final slots when slots.isNotEmpty)
          day: slots,
    };
  }

  /// The timetable as [records] and [memory] now have it.
  ///
  /// [records] use the parser's shape: `date` (`yyyy-MM-dd`, optionally with a
  /// `_n` suffix), `subject`, `time` and `status`. NU rows count, since the
  /// lecture took place; NC rows don't.
  static LearnedTimetable learn(
    List<Map<String, String>> records, {
    TimetableMemory memory = const TimetableMemory(),
  }) {
    final byDay = _index(records, needTime: true);
    final clash = _clashMinutes(byDay.values);
    final weeks = _TeachingWeeks(byDay);
    final plans = memory.plans;

    final days = <int, List<InferredSlot>>{};
    final questions = <TimetableQuestion>[];
    final answers = <SlotAnswer>[];
    for (var day = DateTime.monday; day <= DateTime.sunday; day++) {
      final plan = plans[day];
      final records = byDay[day] ?? _DayRecords(const {});
      if (plan == null && records.dates.isEmpty) continue;

      final kept = [
        for (final a in memory.answers)
          if (a.day == day && !_overtaken(a, records, clash)) a,
      ];
      answers.addAll(kept);
      final learned = plan == null
          ? _fromRecords(day, records, weeks, clash, byDay, kept)
          : _againstPlan(day, plan, records, clash);
      final slots = learned.slots;
      final asked = learned.questions;

      for (final answer in kept) {
        if (answer.minutes.isEmpty) {
          if (!answer.keepDay) slots.clear();
          asked.removeWhere(
            (q) => !answer.keepDay || q.kind == TimetableQuestionKind.dayQuiet,
          );
          continue;
        }
        bool covered(int minute) =>
            answer.minutes.any((m) => (m - minute).abs() < clash);
        slots.removeWhere((s) => covered(s.minute));
        asked.removeWhere((q) => q.minutes.any(covered));
        for (final minute in answer.minutes) {
          for (final subject in answer.subjects) {
            slots.add(records.slotFor(subject, minute, clash));
          }
        }
      }
      slots.sort((a, b) => a.minute.compareTo(b.minute));
      days[day] = slots;
      questions.addAll(asked);
    }
    questions.sort((a, b) => a.kind.index.compareTo(b.kind.index));
    return LearnedTimetable(
      days: days,
      questions: questions,
      memory: TimetableMemory(plans: plans, answers: answers),
      stillLearning:
          weeks.count < _settlingWeeks && !plans.values.any((p) => p.uploaded),
    );
  }

  // ── Reading the records ─────────────────────────────────────────────────

  static Map<int, _DayRecords> _index(
    List<Map<String, String>> records, {
    required bool needTime,
  }) {
    final byDay = <int, Map<String, Map<int, List<_Sighting>>>>{};
    // One spelling per subject, so a re-cased row is not a second course.
    final names = <String, String>{};
    final weekdays = <String, int?>{};
    for (final r in records) {
      if (r['status'] == 'NC') continue;
      final raw = (r['subject'] ?? '').trim();
      final time = (r['time'] ?? '').trim();
      if (raw.isEmpty || (needTime && time.isEmpty)) continue;
      final subject = names.putIfAbsent(subjectKey(raw), () => raw);
      final date = (r['date'] ?? '').split('_').first;
      final weekday = weekdays.putIfAbsent(date, () => _utc(date)?.weekday);
      if (weekday == null) continue;
      final minute = clockMinutes(time);
      // Periods drift by a minute or two ("10:20:01", "10:21:00"); the nearest
      // five minutes is the period.
      ((byDay[weekday] ??= {})[date] ??= {})
          .putIfAbsent((minute + 2) ~/ 5 * 5, () => [])
          .add(_Sighting(subject, time, minute, pending: r['status'] == 'NU'));
    }
    return {for (final e in byDay.entries) e.key: _DayRecords(e.value)};
  }

  /// Two lectures starting closer together than this can't both be attended:
  /// two thirds of the usual gap between one lecture and the next.
  static int _clashMinutes(Iterable<_DayRecords> days) {
    final gaps = <int, int>{};
    for (final day in days) {
      for (final lectures in day.byDate.values) {
        final starts = lectures.keys.toList()..sort();
        for (var i = 1; i < starts.length; i++) {
          final gap = starts[i] - starts[i - 1];
          if (gap >= 30 && gap <= 120) gaps[gap] = (gaps[gap] ?? 0) + 1;
        }
      }
    }
    var usual = 60;
    for (final e in gaps.entries) {
      final best = gaps[usual] ?? 0;
      if (e.value > best || (e.value == best && e.key < usual)) usual = e.key;
    }
    return usual * 2 ~/ 3;
  }

  // ── Slots proven by repetition ──────────────────────────────────────────
  //
  // Looking at the dates that held any lecture:
  //   1. a slot is current when it ran on ≥ 2 of the last 3 dates (and on
  //      ≥ 2 dates in all), or when it ran on the latest date with a subject
  //      that recurs on that weekday — a slot the timetable just moved to;
  //   2. a subject that has moved is no candidate for its old slot
  //      ([_DayRecords.movedAway]). Had it been taught fewer times than usual,
  //      its old slot was only cancelled;
  //   3. of the candidates, the slot holds the subject of the last 2 dates
  //      when they agree — a change that has stuck — and otherwise the
  //      majority over the last 6, so occasional substitutes are outvoted;
  //   4. its lecture count (two batches in one period) is the usual count
  //      over the last 6.

  static List<InferredSlot> _settled(_DayRecords day) {
    if (day.dates.isEmpty) return [];
    final recent = day.latest(3);
    final needRecent = recent.length < 2 ? recent.length : 2;
    final latest = day.dates.last;
    // A subject recurs on this weekday when it ran on ≥ 2 of the last 3.
    bool recurs(String subject) =>
        recent.where((d) => day.taughtOn(d, subject) > 0).length >= 2;

    final slots = <InferredSlot>[];
    for (final b in {for (final d in recent) ...day.byDate[d]!.keys}) {
      final held = day.held(b);
      final heldRecent = recent.where(held.contains).length;
      final steady = held.length >= 2 && heldRecent >= needRecent;
      // More lectures than usual is an extra one, not a move.
      final justMoved =
          held.last == latest &&
          day
              .subjectsAt(latest, b)
              .every(
                (s) => recurs(s) && day.taughtOn(latest, s) <= day.usual(s),
              );
      if (!steady && !justMoved) continue;

      final window = [
        for (final d in day.latest(6))
          if (held.contains(d)) d,
      ];
      final candidates = {
        for (final d in window)
          for (final s in day.subjectsAt(d, b))
            if (!day.movedAway(s, b)) s,
      };
      if (candidates.isEmpty) continue; // everything here has moved on

      // Lectures in this period: the usual count, ties to the latest.
      final counts = <int, int>{};
      for (final d in window) {
        final n = day.byDate[d]![b]!.length;
        counts[n] = (counts[n] ?? 0) + 1;
      }
      var count = day.byDate[window.last]![b]!.length;
      for (final e in counts.entries) {
        if (e.value > counts[count]!) count = e.key;
      }
      count = count.clamp(1, candidates.length > 8 ? 8 : candidates.length);

      final last = day.subjectsAt(window.last, b);
      final agreed =
          window.length >= 2 &&
          _same(last, day.subjectsAt(window[window.length - 2], b)) &&
          last.every(candidates.contains);
      final votes = _votes(day, b, window);
      final chosen = agreed
          ? last
          : (candidates.toList()..sort((x, y) {
              final c = votes[y]!.seen.compareTo(votes[x]!.seen);
              return c != 0 ? c : votes[y]!.last.compareTo(votes[x]!.last);
            }));

      for (final subject in chosen.take(count)) {
        // The time as SAP last wrote it for this subject in this period.
        final seen = [
          for (final d in held.reversed)
            for (final s in day.byDate[d]![b]!)
              if (s.subject == subject) s,
        ].first;
        slots.add((subject: subject, time: seen.time, minute: seen.minute));
      }
    }
    return slots..sort((a, b) => a.minute.compareTo(b.minute));
  }

  /// How often, and when last, each subject held [bucket] across [dates].
  static Map<String, ({int seen, String last})> _votes(
    _DayRecords day,
    int bucket,
    List<String> dates,
  ) {
    final votes = <String, ({int seen, String last})>{};
    for (final d in dates) {
      for (final s in day.subjectsAt(d, bucket).toSet()) {
        votes[s] = (seen: (votes[s]?.seen ?? 0) + 1, last: d);
      }
    }
    return votes;
  }

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // ── A weekday built from the records alone ──────────────────────────────

  static ({List<InferredSlot> slots, List<TimetableQuestion> questions})
  _fromRecords(
    int day,
    _DayRecords records,
    _TeachingWeeks weeks,
    int clash,
    Map<int, _DayRecords> week,
    List<SlotAnswer> answers,
  ) {
    final slots = _settled(records);
    final questions = <TimetableQuestion>[];
    final keptOn = answers
        .where((a) => a.minutes.isEmpty && a.keepDay)
        .fold('', (last, a) => a.asOf.compareTo(last) > 0 ? a.asOf : last);
    final since = keptOn.compareTo(records.dates.last) > 0
        ? keptOn
        : records.dates.last;
    final missedWeeks = weeks.missed(day, since);

    if (records.dates.length < 3) {
      // A weekday taught once or twice and then not for weeks was never on
      // the timetable.
      if (missedWeeks >= 2) return (slots: [], questions: questions);
    } else if (missedWeeks >= 3) {
      // After six the answer is plain, and asking would only be noise.
      if (missedWeeks < 6) {
        questions.add(
          TimetableQuestion(
            kind: TimetableQuestionKind.dayQuiet,
            day: day,
            minutes: const [],
            options: const [],
            weeks: missedWeeks,
            asOf: weeks.lastDate,
          ),
        );
      }
      return (slots: [], questions: questions);
    }

    if (weeks.opportunities(day) <= _settlingWeeks) {
      _addNewLectures(slots, records, clash, week);
    }
    if (records.dates.length >= 3) {
      questions
        ..addAll(_whichQuestions(day, slots, records))
        ..addAll(_quietQuestions(day, slots, records, clash));
    }
    return (slots: slots, questions: questions);
  }

  /// Adds the latest date's lectures that sit in a free period. While a
  /// timetable is still being put up, a new lecture in an empty period is
  /// usually the timetable growing, and one in a taken period a substitute.
  static void _addNewLectures(
    List<InferredSlot> slots,
    _DayRecords records,
    int clash,
    Map<int, _DayRecords> week,
  ) {
    final latest = records.byDate[records.dates.last]!;
    // Of two lectures that overlap, the one in a period the college uses on
    // other days too is the likelier.
    int useOf(int bucket) =>
        [for (final day in week.values) ...day.held(bucket)].length;
    final buckets = latest.keys.toList()
      ..sort((a, b) {
        final byUse = useOf(b).compareTo(useOf(a));
        return byUse != 0 ? byUse : a.compareTo(b);
      });
    for (final b in buckets) {
      if (slots.any((s) => (s.minute - b).abs() < clash)) continue;
      // With two subjects down for one period, the marked one took place.
      final s = latest[b]!.firstWhere(
        (s) => !s.pending,
        orElse: () => latest[b]!.first,
      );
      slots.add((subject: s.subject, time: s.time, minute: s.minute));
    }
  }

  /// Periods where the records keep pointing at more than one subject.
  static List<TimetableQuestion> _whichQuestions(
    int day,
    List<InferredSlot> slots,
    _DayRecords records,
  ) {
    final found = <({int minute, List<TimetableOption> options, int weeks})>[];
    for (final slot in slots) {
      final b = (slot.minute + 2) ~/ 5 * 5;
      // Two batches share this period, so both subjects are right.
      if (slots.where((s) => (s.minute + 2) ~/ 5 * 5 == b).length > 1) continue;
      final held = records.held(b);
      if (held.length < 3) continue;
      final window = held.sublist(held.length <= 6 ? 0 : held.length - 6);
      if (window
          .sublist(window.length - 3)
          .every((d) => records.subjectsAt(d, b).contains(slot.subject))) {
        continue; // three weeks running: settled
      }
      final votes = _votes(records, b, window);
      final rivals = [
        for (final s in votes.keys)
          if (s != slot.subject && !records.movedAway(s, b)) s,
      ]..sort((x, y) => votes[y]!.seen.compareTo(votes[x]!.seen));
      if (rivals.isEmpty) continue;
      final own = votes[slot.subject]?.seen ?? 0;
      final top = votes[rivals.first]!.seen;
      final everyWeekDifferent = own <= 1 && rivals.length >= 2;
      if (!everyWeekDifferent && (top < 2 || own >= 2 * top)) continue;
      found.add((
        minute: slot.minute,
        weeks: window.length,
        options: [
          for (final s in [slot.subject, ...rivals.take(2)])
            TimetableOption(s, seen: votes[s]!.seen, lastSeen: votes[s]!.last),
        ],
      ));
    }
    return _grouped(TimetableQuestionKind.which, day, found, records);
  }

  /// Lectures that ran for weeks and have just gone quiet. One that missed two
  /// of the last three dates stays on until the student answers; after three
  /// in a row it comes off.
  static List<TimetableQuestion> _quietQuestions(
    int day,
    List<InferredSlot> slots,
    _DayRecords records,
    int clash,
  ) {
    final found = <({int minute, List<TimetableOption> options, int weeks})>[];
    final recent = records.latest(3);
    for (final b in {
      for (final d in records.dates) ...records.byDate[d]!.keys,
    }) {
      if (slots.any((s) => (s.minute - b).abs() < clash)) continue;
      final held = records.held(b);
      if (held.length < 3 || held.length * 2 < records.dates.length) continue;
      final missedInARow =
          records.dates.length - 1 - records.dates.indexOf(held.last);
      if (missedInARow > 3) continue; // long gone
      // Whoever held it lately, not whoever held it longest.
      final votes = _votes(records, b, held.sublist(held.length - 3));
      final subject = votes.keys.reduce(
        (x, y) => votes[y]!.seen >= votes[x]!.seen ? y : x,
      );
      if (records.movedAway(subject, b)) continue;
      found.add((
        minute: b,
        weeks: recent.length,
        options: [
          TimetableOption(
            subject,
            seen: recent.where(held.contains).length,
            lastSeen: votes[subject]!.last,
          ),
        ],
      ));
      if (missedInARow < 3) slots.add(records.slotFor(subject, b, clash));
    }
    return _grouped(TimetableQuestionKind.stillOn, day, found, records);
  }

  /// One question per set of choices, so a two-hour practical is asked about
  /// once rather than once an hour.
  static List<TimetableQuestion> _grouped(
    TimetableQuestionKind kind,
    int day,
    List<({int minute, List<TimetableOption> options, int weeks})> found,
    _DayRecords records,
  ) {
    final groups = <String, TimetableQuestion>{};
    for (final f in found..sort((a, b) => a.minute.compareTo(b.minute))) {
      final key = ([for (final o in f.options) o.subject]..sort()).join('|');
      final same = groups[key];
      groups[key] = TimetableQuestion(
        kind: kind,
        day: day,
        minutes: [...?same?.minutes, f.minute],
        options: same?.options ?? f.options,
        weeks: same?.weeks ?? f.weeks,
        asOf: records.dates.last,
      );
    }
    return groups.values.toList();
  }

  // ── A weekday checked against the student's own timetable ───────────────

  static ({List<InferredSlot> slots, List<TimetableQuestion> questions})
  _againstPlan(int day, DayPlan plan, _DayRecords all, int clash) {
    final records = all.after(plan.since);
    final slots = <InferredSlot>[];
    final open = [
      for (final p in plan.slots)
        if (p.subject != null) p,
    ];
    if (records.dates.length < 2) {
      for (final p in open) {
        slots.add(_plannedSlot(p, all, slots, clash));
      }
      return (slots: slots, questions: []);
    }

    final steady = _settled(records);
    bool near(PlannedLecture p, InferredSlot s) =>
        p.minute == null || (p.minute! - s.minute).abs() < clash;
    // The same subject at the same time first, then at any time that day.
    for (final sameTime in [true, false]) {
      for (final p in [...open]) {
        final i = steady.indexWhere(
          (s) => s.subject == p.subject && (!sameTime || near(p, s)),
        );
        if (i < 0) continue;
        slots.add(steady.removeAt(i));
        open.remove(p);
      }
    }

    final recent = records.latest(3);
    final which = <({int minute, List<TimetableOption> options, int weeks})>[];
    final quiet = <({int minute, List<TimetableOption> options, int weeks})>[];
    final extra = <({int minute, List<TimetableOption> options, int weeks})>[];
    TimetableOption option(String subject, int? minute) {
      final seen = [
        for (final d in recent)
          if (minute == null
              ? records.taughtOn(d, subject) > 0
              : records.heldNear(d, minute, clash, subject))
            d,
      ];
      return TimetableOption(
        subject,
        seen: seen.length,
        lastSeen: seen.lastOrNull,
      );
    }

    for (final p in open) {
      final i = steady.indexWhere((s) => near(p, s));
      if (i >= 0) {
        final rival = steady.removeAt(i);
        slots.add(rival);
        which.add((
          minute: rival.minute,
          weeks: recent.length,
          options: [
            option(rival.subject, rival.minute),
            option(p.subject!, rival.minute),
          ],
        ));
        continue;
      }
      final planned = _plannedSlot(p, all, slots, clash);
      slots.add(planned);
      final own = option(p.subject!, p.minute);
      if (recent.length == 3 && own.seen == 0) {
        quiet.add((
          minute: planned.minute,
          weeks: recent.length,
          options: [own],
        ));
      }
    }
    for (final s in steady) {
      slots.add(s);
      extra.add((
        minute: s.minute,
        weeks: recent.length,
        options: [option(s.subject, s.minute)],
      ));
    }
    return (
      slots: slots,
      questions: [
        ..._grouped(TimetableQuestionKind.which, day, which, records),
        ..._grouped(TimetableQuestionKind.stillOn, day, quiet, records),
        ..._grouped(TimetableQuestionKind.extra, day, extra, records),
      ],
    );
  }

  /// [p] with the time SAP gives it, or its own, or for a lecture added by
  /// hand with neither, the end of the day.
  static InferredSlot _plannedSlot(
    PlannedLecture p,
    _DayRecords records,
    List<InferredSlot> before,
    int clash,
  ) {
    final minute = p.minute;
    if (minute != null) return records.slotFor(p.subject!, minute, clash);
    final last = before.fold(0, (m, s) => s.minute > m ? s.minute : m);
    return (subject: p.subject!, time: '', minute: last + 1);
  }

  // ── Answers ─────────────────────────────────────────────────────────────

  /// Three lectures on, and none of them matched: the college has moved past
  /// this answer, so the records decide again.
  static bool _overtaken(SlotAnswer answer, _DayRecords records, int clash) {
    final later = records.after(answer.asOf);
    if (answer.minutes.isEmpty) {
      return answer.keepDay ? false : later.dates.length >= 2;
    }
    if (later.dates.length < 3) return false;
    return !later
        .latest(3)
        .any(
          (d) => answer.subjects.isEmpty
              ? !answer.minutes.any((m) => later.heldNear(d, m, clash))
              : answer.subjects.any(
                  (s) =>
                      answer.minutes.any((m) => later.heldNear(d, m, clash, s)),
                ),
        );
  }
}

/// The weeks college was in session, so holidays and exam weeks don't read as
/// a lecture having stopped.
class _TeachingWeeks {
  _TeachingWeeks(Map<int, _DayRecords> byDay)
    : _dates = {for (final d in byDay.values) ...d.dates} {
    for (final date in _dates) {
      final day = _utc(date)!;
      final monday = day.subtract(Duration(days: day.weekday - 1));
      (_byWeek[monday] ??= {}).add(day.weekday);
    }
  }

  final Set<String> _dates;
  final Map<DateTime, Set<int>> _byWeek = {};

  int get count => _byWeek.length;

  late final String lastDate = _dates.fold(
    '',
    (last, d) => d.compareTo(last) > 0 ? d : last,
  );

  static String _key(DateTime d) => d.toIso8601String().substring(0, 10);

  /// Weeks after [date] that were taught, but not on [day].
  int missed(int day, String date) => _byWeek.entries.where((week) {
    final key = _key(week.key.add(Duration(days: day - 1)));
    return key.compareTo(date) > 0 &&
        key.compareTo(lastDate) <= 0 &&
        week.value.length >= 2 &&
        !week.value.contains(day);
  }).length;

  /// How many times [day] has come round in weeks that were taught.
  int opportunities(int day) => _byWeek.keys
      .where(
        (monday) =>
            _key(monday.add(Duration(days: day - 1))).compareTo(lastDate) <= 0,
      )
      .length;
}
