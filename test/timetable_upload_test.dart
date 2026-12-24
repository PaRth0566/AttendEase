import 'dart:math' as math;

import 'package:attend_ease/services/timetable_matcher.dart';
import 'package:attend_ease/services/timetable_photo_reader.dart';
import 'package:attend_ease/services/timetable_upload.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/photographed_timetable.dart';
import 'fixtures/printed_timetable.dart';
import 'fixtures/semester_start_report.dart';

void main() {
  TimetableDraft draftOf(ReadTimetable read, List<Map<String, String>> records) =>
      TimetableDraft.from(
        read,
        semester: 6,
        subjects: {for (final r in records) r['subject']!}.toList(),
        records: records,
      );

  group('reading the printed timetable', () {
    final read = readTimetable(printedTimetable)!;
    List<String> day(ReadTimetable t, int day) => [
      for (final l in t.days[day]!) '${l.minute ~/ 60}:${(l.minute % 60).toString().padLeft(2, '0')} ${l.label}',
    ];
    const week = {
      DateTime.monday: [
        '7:00 Cloud Computing', '8:00 Cloud Computing', '9:20 Artificial Intelligence', //
        '11:00 Internet of Things (Practical)', '12:00 Internet of Things (Practical)',
      ],
      DateTime.tuesday: [
        '7:00 Cryptography and Network Security', '8:00 Cryptography and Network Security', //
        '9:20 Artificial Intelligence',
        '11:00 Artificial Intelligence (Practical)', '12:00 Artificial Intelligence (Practical)',
      ],
      DateTime.wednesday: [
        '7:00 Artificial Intelligence', '8:00 Artificial Intelligence', //
        '9:20 Cloud Computing (Practical)', '10:20 Cloud Computing (Practical)',
        // This cell gives its own time, half an hour after the row's.
        '11:30 Cryptography and Network Security (Practical)',
        '12:30 Cryptography and Network Security (Practical)',
      ],
      DateTime.thursday: ['7:00 Operation Research', '8:00 Operation Research'],
      DateTime.friday: ['7:00 Cloud Computing', '8:00 Cryptography and Network Security'],
      DateTime.saturday: ['7:00 Internet of Things', '8:00 Internet of Things'],
    };

    test('gets every lecture, with full names from the list of papers', () {
      expect({for (final d in read.days.keys) d: day(read, d)}, week);
      expect(read.since, '2026-11-22', reason: 'in effect from 23.11.2026');
    });

    test('spots the one lecture given to another paper\'s teacher', () {
      final unsure = [
        for (final d in read.days.values)
          for (final l in d)
            if (l.unsure) (l.day, l.minute),
      ];
      expect(unsure, [(DateTime.tuesday, 9 * 60 + 20)]);
    });

    test('copes with a photo taken at an angle', () {
      for (final degrees in [-4.0, 4.0]) {
        final a = degrees * math.pi / 180;
        final tilted = [
          for (final w in printedTimetable)
            () {
              final x = w.x * math.cos(a) - w.y * math.sin(a);
              final y = w.x * math.sin(a) + w.y * math.cos(a);
              final half = (w.right - w.left) / 2;
              return OcrWord(w.text, x - half, y - 6, x + half, y + 6);
            }(),
        ];
        final t = readTimetable(tilted);
        expect({for (final d in t!.days.keys) d: day(t, d)}, week, reason: '$degrees°');
      }
    });

    test('copes with misread letters and a weekday it can\'t read', () {
      const misread = {
        'THURSDAY': 'TIIURSDAV', 'TUESDAY': '~~~', 'III': 'lll', 'II': '11', //
        '(OM)': '(0M)', '9.20': '9,20',
      };
      final t = readTimetable([
        for (final w in printedTimetable)
          OcrWord(misread[w.text] ?? w.text, w.left, w.top, w.right, w.bottom),
      ]);
      expect({for (final d in t!.days.keys) d: day(t, d)}, week);
    });
  });

  test('a real photo, as the phone reads it, ends at the real week', () {
    final read = readTimetable(photographedTimetable)!;
    expect(read.lectureCount, 22);
    expect(read.since, '2026-11-22');
    // One "III" was read as "l", which nothing on the page can put right.
    expect([
      for (final d in read.days.values)
        for (final l in d) l.code.replaceAll('Eiective', 'Elective'),
    ], [
      'Elective', 'Elective', 'Major I', 'Major I', 'Major I', //
      'Major II', 'Major II', 'Major I', 'Major I', 'Major I',
      'Major I', 'Major I', 'Elective', 'Elective', 'Major II', 'Major II',
      'Minor', 'Minor',
      'Elective', 'Major II',
      'Major III', 'Major III',
    ]);
    // SAP can, and the rest of the week comes out right with it.
    final draft = draftOf(read, semesterStartReport);
    expect({
      for (final e in draft.days.entries) e.key: [for (final l in e.value) l.subject],
    }, collegeTimetable);
    expect(draft.needingLook, inInclusiveRange(1, 3));

    // Two weeks in, that misread practical can only be guessed at, and is.
    final early = draftOf(read, [
      for (final r in semesterStartReport)
        if (r['date']!.compareTo('2026-11-29') < 0) r,
    ]);
    final tuesday = early.days[DateTime.tuesday]!;
    expect([for (final l in tuesday) l.needsLook], [false, false, false, true, true]);
    expect(early.days[DateTime.monday]!.any((l) => l.needsLook), isFalse);
  });

  test('a badly read photo still ends at the real week, and says where', () {
    final read = readTimetable(tiltedTimetable)!;
    // The list of papers puts "Major I" right, for a semester with no history.
    expect(
      {for (final l in read.days[DateTime.wednesday]!) l.title},
      contains(startsWith('Artificial')),
    );
    final draft = draftOf(read, semesterStartReport);
    expect({
      for (final e in draft.days.entries) e.key: [for (final l in e.value) l.subject],
    }, collegeTimetable);
    // The class whose "11.30" was read as "12.30" is an hour short.
    final wednesday = draft.days[DateTime.wednesday]!;
    expect(
      [for (final l in wednesday) if (l.added) (l.minute, l.subject)],
      [(11 * 60 + 30, prac13)],
    );
  });

  test('a photo on its side or upside down is not taken as it lies', () {
    // The same words with their boxes turned, which is how Android gives them.
    for (final turned in <OcrWord Function(OcrWord)>[
      (w) => OcrWord(w.text, 1600 - w.bottom, w.left, 1600 - w.top, w.right),
      (w) => OcrWord(w.text, w.top, 1700 - w.right, w.bottom, 1700 - w.left),
      (w) => OcrWord(w.text, 1700 - w.right, 1600 - w.bottom, 1700 - w.left, 1600 - w.top),
    ]) {
      expect(readTimetable(photographedTimetable.map(turned).toList()), isNull);
      expect(readTimetable(printedTimetable.map(turned).toList()), isNull);
    }
  });

  test('reads a timetable with the days down the side', () {
    final t = readTimetable([
      for (final (i, time) in ['9:00 - 10:00', '10:00 - 11:00', '11:15 - 12:15', '1:00 - 2:00'].indexed)
        ...wordsAt(120.0 + i * 110, 40, time),
      for (final (row, (day, cells)) in [
        ('Mon', ['DBMS', 'OS', 'Break', 'Maths']),
        ('Tue', ['OS', 'DBMS', 'Maths', '']),
        ('Wed', ['Maths', '', 'DBMS Lab', 'DBMS Lab']),
      ].indexed) ...[
        ...wordsAt(20, 90.0 + row * 50, day),
        for (final (i, cell) in cells.indexed)
          if (cell.isNotEmpty) ...wordsAt(130.0 + i * 110, 90.0 + row * 50, cell),
      ],
    ])!;
    expect(
      {for (final d in t.days.entries) d.key: [for (final l in d.value) '${l.minute} ${l.label}']},
      {
        1: ['540 DBMS', '600 OS', '780 Maths'],
        2: ['540 OS', '600 DBMS', '675 Maths'],
        3: ['540 Maths', '675 DBMS Lab', '780 DBMS Lab'],
      },
    );
  });

  test('a page that is not a timetable is not taken for one', () {
    expect(
      readTimetable([
        for (var i = 0; i < 12; i++)
          ...wordsAt(20, 20.0 + i * 20, 'Notice to all students about the exam on Monday at 9.00'),
      ]),
      isNull,
    );
  });

  group('matching it to SAP\'s names', () {
    final read = readTimetable(printedTimetable)!;

    test('gives the real week, misprint corrected and pointed out', () {
      final draft = draftOf(read, semesterStartReport);
      expect({
        for (final e in draft.days.entries) e.key: [for (final l in e.value) l.subject],
      }, collegeTimetable);
      final look = [
        for (final d in draft.days.values)
          for (final l in d)
            if (l.needsLook) l,
      ];
      expect(look.single.subject, iot);
      expect(look.single.printed, 'Artificial Intelligence', reason: 'as printed');
      expect(draft.since, '2026-12-23', reason: 'only later lectures can argue');
    });

    test('in the first week, takes what it can and leaves the rest open', () {
      final draft = draftOf(read, [
        for (final r in semesterStartReport)
          if (r['date']!.compareTo('2026-11-22') < 0) r,
      ]);
      expect(draft.days[DateTime.thursday]!.map((l) => l.subject), [or, or]);
      expect(draft.days[DateTime.friday]!.map((l) => l.subject), [cc, cis]);
      // SAP has no practicals yet, and nothing should be made up for them.
      final practicals = [
        for (final d in draft.days.values)
          for (final l in d)
            if (l.label.endsWith('(Practical)')) l.subject,
      ];
      expect(practicals, hasLength(8));
      expect(practicals.toSet(), {null});
    });

    test('knows names that differ from names that only look alike', () {
      expect(nameLikeness('Cryptography and Network Security', cis), greaterThan(0.6));
      expect(nameLikeness('IoT', iot), greaterThan(0.9));
      expect(nameLikeness('AI', ai), greaterThan(0.9));
      expect(nameLikeness('Cloud Comp.', cc), 1);
      expect(nameLikeness('Operation Research', 'Operating Systems'), lessThan(0.6));
      expect(nameLikeness(prac11, prac12), lessThan(1));
    });
  });
}
