import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/screens/web/web_lecture_budget.dart';
import 'package:attend_ease/services/web_report_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

WebReport _report({
  double overall = 75,
  double subjectTarget = 50,
  String collegeType = 'degree',
  List<WebLecture> extra = const [],
  String termEnd = '',
}) => WebReport(
  studentName: 'Student',
  program: '',
  semester: '',
  academicYear: '',
  collegeType: collegeType,
  startDate: '2026-11-27',
  endDate: '2026-11-27',
  fileName: 'sample.pdf',
  uploadedAt: DateTime(2026, 11, 27),
  source: 'local',
  overallTarget: overall,
  subjects: [
    Subject(
      id: 1,
      name: 'Accounts',
      requiredPercent: subjectTarget,
      semester: 1,
    ),
    Subject(
      id: 2,
      name: 'Statistics',
      requiredPercent: subjectTarget,
      semester: 1,
    ),
  ],
  lectures: [
    for (final id in [1, 2])
      WebLecture(date: '2026-11-27', subjectId: id, time: '', status: 'P'),
    ...extra,
  ],
  fixedStats: const {},
  termEnd: termEnd,
  customTimetable: const {
    DateTime.monday: [
      TimetableSlot(1, '9:00 AM'),
      TimetableSlot(1, '10:00 AM'),
      TimetableSlot(2, '11:00 AM'),
      TimetableSlot(2, '12:00 PM'),
    ],
  },
);

void main() {
  test('subject minima count toward the overall target', () {
    final result = LectureBudget.fromReport(_report(), 8)!;
    expect(result.open, 8);
    expect(result.subjectMinimum, 4);
    expect(result.minimum, 6);
    expect(result.reachable, isTrue);
    final strict = LectureBudget.fromReport(
      _report(overall: 50, subjectTarget: 75),
      8,
    )!;
    expect(strict.minimum, 6);
    expect(strict.overallNeeded, 3);
  });

  test('counts only marked history and calendar marks inside the window', () {
    final source = _report(
      extra: const [
        WebLecture(date: '2026-11-27_2', subjectId: 1, time: '', status: 'NU'),
        WebLecture(date: '2026-11-27_2', subjectId: 2, time: '', status: 'NC'),
      ],
    );
    final slots = source.nextScheduled(source.lastRecordedDay!, 5);
    final report = source.copyWith(
      lectures: [
        ...source.lectures,
        slots[0].withStatus('P'),
        slots[1].withStatus('A'),
        slots[2].withStatus('A'),
      ],
    );
    final result = LectureBudget.fromReport(report, 2)!;
    expect(result.scheduled, 2);
    expect(result.open, 0);
    expect(result.minimum, 0);
    expect(result.reachable, isTrue); // (2 recorded + 1 simulated) / 4
    expect(result.bestOverallPercent, 75);
  });

  test(
    'a subject with no upcoming slots can block an otherwise viable plan',
    () {
      final report = _report(
        overall: 0,
        subjectTarget: 100,
        extra: const [
          WebLecture(date: '2026-11-26', subjectId: 2, time: '', status: 'A'),
        ],
      );
      final result = LectureBudget.fromReport(report, 2)!;
      final blocker = result.subjects.first;
      expect(blocker.name, 'Statistics');
      expect(blocker.open, 0);
      expect(blocker.bestPercent, 50);
      expect(result.overallNeeded, 0);
      expect(result.reachable, isFalse);
    },
  );

  test('junior college uses only its fixed overall target', () {
    final report = _report(
      collegeType: 'junior',
      overall: 100,
      subjectTarget: 100,
    );
    final result = LectureBudget.fromReport(report, 8)!;
    expect(result.subjects, isEmpty);
    expect(result.minimum, 6);
  });

  test('term end truncates the timetable, including the final day', () {
    final short = LectureBudget.fromReport(_report(termEnd: '2026-11-30'), 20)!;
    expect(short.scheduled, 4);
    expect(short.last, DateTime(2026, 11, 30));
    expect(
      LectureBudget.fromReport(_report(termEnd: '2026-11-27'), 20),
      isNull,
    );
    expect(LectureBudget.fromReport(_report(), 0), isNull);
    expect(
      LectureBudget.fromReport(_report().copyWith(lectures: []), 10),
      isNull,
    );
  });

  test('minimum matches every possible schedule across target boundaries', () {
    const targets = [0.0, 50.0, 66.7, 75.0, 100.0];
    for (final overall in targets) {
      for (final subjectTarget in targets) {
        final report = _report(overall: overall, subjectTarget: subjectTarget);
        final result = LectureBudget.fromReport(report, 4)!;
        int? best;
        // Independently enumerate the 16 ways to attend four upcoming lectures.
        for (var mask = 0; mask < 16; mask++) {
          final a = (mask & 1) + ((mask >> 1) & 1);
          final b = ((mask >> 2) & 1) + ((mask >> 3) & 1);
          if (100 * (a + b + 2) < overall * 6 ||
              100 * (a + 1) < subjectTarget * 3 ||
              100 * (b + 1) < subjectTarget * 3) {
            continue;
          }
          final cost = a + b;
          if (best == null || cost < best) best = cost;
        }
        expect(result.reachable, best != null);
        if (best != null) expect(result.minimum, best);
      }
    }
  });

  testWidgets('horizon and subject details work at phone width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WebLectureBudget(report: _report()),
          ),
        ),
      ),
    );
    expect(find.text('Attend 7 of 10'), findsOneWidget);
    await tester.tap(find.text('See subject breakdown'));
    await tester.pumpAndSettle();
    expect(find.text('Accounts'), findsOneWidget);
    await tester.tap(find.text('Next 20'));
    await tester.pumpAndSettle();
    expect(find.text('Attend 15 of 20'), findsOneWidget);

    Rect buttonSurface(String label) => tester.getRect(
      find.descendant(
        of: find.widgetWithText(ChoiceChip, label),
        matching: find.byType(Ink),
      ),
    );
    expect(buttonSurface('Next 20').left - buttonSurface('Next 10').right, 8);
    expect(buttonSurface('Custom').left - buttonSurface('Next 20').right, 8);

    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '0');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a number from 1 to 10,000.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '37');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Attend 28 of 37'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Custom'))
          .selected,
      isTrue,
    );

    await tester.tap(find.text('Next 10'));
    await tester.pumpAndSettle();
    expect(find.text('Attend 7 of 10'), findsOneWidget);

    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();
    expect(buttonSurface('Next 20').left - buttonSurface('Next 10').right, 8);
    expect(buttonSurface('Custom').left - buttonSurface('Next 20').right, 8);
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    final field = find.byType(EditableText);
    expect(tester.widget<EditableText>(field).controller.text, '37');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Attend 7 of 10'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
