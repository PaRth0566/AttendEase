import 'package:attend_ease/services/timetable_learner.dart';
import 'package:attend_ease/services/timetable_memory.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/semester_start_report.dart';

/// Lectures on successive Mondays from 5 January 2026. Each week lists
/// `period: subject`; 0 is 9 AM, 1 is 10 AM and so on.
List<Map<String, String>> mondays(List<Map<int, String>> weeks) => [
  for (final (week, lectures) in weeks.indexed)
    for (final MapEntry(key: period, value: subject) in lectures.entries)
      {
        'date': _monday(week),
        'subject': subject,
        'time': clockLabel((9 + period) * 60),
        'status': 'P',
      },
];

String _monday(int week) =>
    DateTime.utc(2026, 1, 5 + week * 7).toIso8601String().substring(0, 10);

List<String> subjectsOn(LearnedTimetable t, int day) => [
  for (final s in t.days[day] ?? const <InferredSlot>[]) s.subject,
];

void main() {
  group('a real semester, one report a day', () {
    final dates = {
      for (final r in semesterStartReport) r['date']!.split('_').first,
    }.toList();

    LearnedTimetable upTo(String date, {String from = ''}) =>
        TimetableLearner.learn([
          for (final r in semesterStartReport)
            if (r['date']!.split('_').first.compareTo(date) <= 0 &&
                r['date']!.compareTo(from) >= 0)
              r,
        ]);
    int errors(LearnedTimetable t) => timetableErrors({
      for (final day in t.days.keys) day: subjectsOn(t, day),
    });

    test('has every lecture right once each has happened, and stays right', () {
      // The Tuesday practical first ran on 8 December.
      for (final date in dates) {
        final wrong = errors(upTo(date));
        if (date.compareTo('2026-12-08') >= 0) {
          expect(wrong, 0, reason: date);
        } else if (date.compareTo('2026-12-02') >= 0) {
          expect(wrong, 2, reason: date);
        }
      }
    });

    test('is useful within the first week, and says it is still learning', () {
      final week = upTo('2026-11-21');
      expect(errors(week), lessThan(22), reason: 'an empty one gets 22 wrong');
      expect(subjectsOn(week, DateTime.thursday), [or, or]);
      expect(week.stillLearning, isTrue);
      expect(upTo('2026-12-23').stillLearning, isFalse);
    });

    test('never asks about what the records settle themselves', () {
      for (final date in dates) {
        expect(upTo(date).questions, isEmpty, reason: date);
      }
    });

    test('a report that starts later leads to the same timetable', () {
      expect(errors(upTo('2026-12-23', from: '2026-11-30')), 0);
    });

    test('of two subjects in one period, takes the one that was held', () {
      // 25 November, 9:20: AI was left unmarked, the practical was marked.
      final wednesday = upTo('2026-11-25').days[DateTime.wednesday]!;
      expect(
        wednesday.singleWhere((s) => s.time.startsWith('9:20')).subject,
        ccPrac,
      );
    });
  });

  group('questions', () {
    test('two subjects taking turns: asks which, once per set of periods', () {
      final t = TimetableLearner.learn(mondays([
        for (var week = 0; week < 6; week++)
          {
            0: 'Maths',
            1: week.isEven ? 'Physics' : 'Biology',
            2: week.isEven ? 'Physics' : 'Biology',
          },
      ]));
      final q = t.questions.single;
      expect(q.kind, TimetableQuestionKind.which);
      expect(q.minutes, [600, 660]);
      expect({for (final o in q.options) o.subject}, {'Physics', 'Biology'});
      expect(q.options.map((o) => o.seen), [3, 3]);
    });

    test('one substitute is not worth asking about', () {
      final t = TimetableLearner.learn(mondays([
        for (var week = 0; week < 6; week++)
          {0: 'Maths', 1: week == 5 ? 'Biology' : 'Physics'},
      ]));
      expect(t.questions, isEmpty);
      expect(subjectsOn(t, 1), ['Maths', 'Physics']);
    });

    test('a changed lecture is followed, asked about, then settled', () {
      List<Map<String, String>> weeks(int changed) => mondays([
        for (var week = 0; week < 5; week++) {0: 'Maths', 1: 'Physics'},
        for (var week = 0; week < changed; week++) {0: 'Maths', 1: 'Biology'},
      ]);
      final asking = TimetableLearner.learn(weeks(2));
      expect(subjectsOn(asking, 1), ['Maths', 'Biology']);
      expect(asking.questions.single.kind, TimetableQuestionKind.which);

      final settled = TimetableLearner.learn(weeks(3));
      expect(subjectsOn(settled, 1), ['Maths', 'Biology']);
      expect(settled.questions, isEmpty);
    });

    test('a lecture that stops stays on while asking, then comes off', () {
      LearnedTimetable after(int missed) => TimetableLearner.learn(mondays([
        for (var week = 0; week < 5; week++) {0: 'Maths', 1: 'Physics'},
        for (var week = 0; week < missed; week++) {0: 'Maths'},
      ]));
      expect(after(1).questions, isEmpty);
      expect(subjectsOn(after(1), 1), ['Maths', 'Physics']);
      expect(after(2).questions.single.kind, TimetableQuestionKind.stillOn);
      expect(subjectsOn(after(2), 1), ['Maths', 'Physics']);
      expect(after(3).questions, hasLength(1));
      expect(subjectsOn(after(3), 1), ['Maths']);
      expect(after(4).questions, isEmpty, reason: 'plain by now');
    });

    test('a weekday that goes quiet is asked about; a holiday is not', () {
      List<Map<String, String>> term(int quietSaturdays) => [
        for (var week = 0; week < 6 + quietSaturdays; week++)
          for (final day in [0, 1, 2, if (week < 6) 5])
            {
              'date': DateTime.utc(2026, 1, 5 + week * 7 + day)
                  .toIso8601String()
                  .substring(0, 10),
              'subject': 'Maths',
              'time': '9:00 AM',
              'status': 'P',
            },
      ];
      // Its fourth quiet week is not over until the next report.
      expect(TimetableLearner.learn(term(2)).questions, isEmpty);
      final t = TimetableLearner.learn(term(4));
      expect(t.questions.single.kind, TimetableQuestionKind.dayQuiet);
      expect(t.questions.single.day, DateTime.saturday);
      expect(subjectsOn(t, DateTime.saturday), isEmpty);
    });
  });

  group('answers', () {
    final turns = mondays([
      for (var week = 0; week < 6; week++)
        {0: 'Maths', 1: week.isEven ? 'Physics' : 'Biology'},
    ]);

    test('settle the period and are not asked for again', () {
      final asked = TimetableLearner.learn(turns).questions.single;
      final memory = const TimetableMemory().withAnswer(asked.answer('Physics'));
      final t = TimetableLearner.learn(turns, memory: memory);
      expect(subjectsOn(t, 1), ['Maths', 'Physics']);
      expect(t.questions, isEmpty);

      final none = TimetableLearner.learn(
        turns,
        memory: const TimetableMemory().withAnswer(asked.answer(null)),
      );
      expect(subjectsOn(none, 1), ['Maths']);
      expect(none.questions, isEmpty);
    });

    test('give way once three later lectures all say otherwise', () {
      final asked = TimetableLearner.learn(turns).questions.single;
      final memory = const TimetableMemory().withAnswer(asked.answer('Physics'));
      LearnedTimetable later(int weeks) => TimetableLearner.learn([
        ...turns,
        for (final r in mondays([
          for (var i = 0; i < 6; i++) const {},
          for (var i = 0; i < weeks; i++) {0: 'Maths', 1: 'Biology'},
        ]))
          r,
      ], memory: memory);
      expect(subjectsOn(later(2), 1), ['Maths', 'Physics']);
      expect(subjectsOn(later(3), 1), ['Maths', 'Biology']);
      expect(later(3).memory.answers, isEmpty);
    });

    test('survive being stored', () {
      final memory = TimetableMemory(
        plans: const {
          2: DayPlan(
            since: '2026-11-22',
            slots: [
              PlannedLecture('Physics', 660),
              PlannedLecture('Maths', null),
            ],
          ),
        },
        answers: const [
          SlotAnswer(day: 1, minutes: [540], subjects: [], asOf: '2026-12-01'),
          SlotAnswer(day: 6, minutes: [], subjects: [], asOf: '2026-12-01', keepDay: true),
        ],
      );
      final back = TimetableMemory.decode(memory.encode());
      expect(back.encode(), memory.encode());
      expect(back.plans[2]!.slots.first.minute, 660);
      expect(back.answers.last.keepDay, isTrue);
      expect(TimetableMemory.decode('not json').isEmpty, isTrue);
    });

    test('a timetable uploaded in 1.1.4 is kept as the student\'s own', () {
      final memory = TimetableMemory.decode(
        '{"v":1,"plans":{"2":{"since":"2026-11-22","up":true,"slots":['
        '{"l":"Major I (Practical)","m":660},'
        '{"l":"Mathematics","s":"Maths","m":540}]}},"answers":[]}',
      );
      final slot = memory.plans[2]!.slots.single;
      expect((slot.subject, slot.minute), ('Maths', 540));
    });
  });

  group('the student\'s own timetable', () {
    TimetableMemory plan(Map<int, String> lectures) => TimetableMemory(
      plans: {
        1: DayPlan(
          slots: [
            for (final e in lectures.entries)
              PlannedLecture(e.value, (9 + e.key) * 60),
          ],
        ),
      },
    );

    test('stands against a messy first week', () {
      final t = TimetableLearner.learn(
        mondays([
          {0: 'Biology', 3: 'Chemistry'},
        ]),
        memory: plan({0: 'Maths', 1: 'Physics'}),
      );
      expect(subjectsOn(t, 1), ['Maths', 'Physics']);
      expect(t.questions, isEmpty);
    });

    test('SAP disagreeing for good raises a question', () {
      final t = TimetableLearner.learn(
        mondays([
          for (var i = 0; i < 3; i++) {0: 'Maths', 1: 'Biology', 3: 'Chemistry'},
        ]),
        memory: plan({0: 'Maths', 1: 'Physics', 2: 'History'}),
      );
      expect({
        for (final q in t.questions) q.kind: q.options.first.subject,
      }, {
        TimetableQuestionKind.which: 'Biology',
        TimetableQuestionKind.stillOn: 'History',
        TimetableQuestionKind.extra: 'Chemistry',
      });
    });
  });
}
