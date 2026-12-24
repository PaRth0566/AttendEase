import 'package:attend_ease/screens/setup/timetable_upload_screen.dart';
import 'package:attend_ease/services/timetable_learner.dart';
import 'package:attend_ease/services/timetable_memory.dart';
import 'package:attend_ease/services/timetable_upload.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/timetable_questions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  const which = TimetableQuestion(
    kind: TimetableQuestionKind.which,
    day: DateTime.tuesday,
    minutes: [560],
    options: [
      TimetableOption('Internet Of Things DIV D', seen: 3, lastSeen: '2026-12-22'),
      TimetableOption('Artificial Intelligence DIV D', seen: 2, lastSeen: '2026-12-15'),
    ],
    weeks: 5,
    asOf: '2026-12-22',
  );
  const stillOn = TimetableQuestion(
    kind: TimetableQuestionKind.stillOn,
    day: DateTime.friday,
    minutes: [660, 720],
    options: [TimetableOption('Practical', lastSeen: '2026-12-04')],
    weeks: 3,
    asOf: '2026-12-18',
  );

  for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    testWidgets('each question takes one tap (${theme.brightness.name})', (tester) async {
      phone(tester);
      final answers = <SlotAnswer>[];
      bool? done;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('open'),
                onPressed: () async => done = await showModalBottomSheet<bool>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => TimetableQuestionSheet(
                    questions: const [which, stillOn],
                    onAnswer: (a) async => answers.add(a),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Which lecture is on Tuesday at 9:20 AM?'), findsOneWidget);
      expect(find.text('3 of the last 5 times, last on 22 Dec'), findsOneWidget);
      await tester.tap(find.text('Internet Of Things DIV D'));
      await tester.pumpAndSettle();

      expect(
        find.text('Is Practical still on Friday at 11:00 AM and 12:00 PM?'),
        findsOneWidget,
      );
      await tester.tap(find.text('No, it\'s off my timetable'));
      await tester.pumpAndSettle();
      expect(done, isTrue);
      expect([for (final a in answers) a.subjects], [
        ['Internet Of Things DIV D'],
        <String>[],
      ]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the review page marks what needs a look and takes corrections', (tester) async {
    phone(tester);
    final draft = TimetableDraft(
      semester: 6,
      since: '',
      subjects: ['Maths', 'Physics', 'Physics Practical'],
      days: {
        1: [
          DraftLecture(minute: 420, label: 'Maths', subject: 'Maths'),
          DraftLecture(minute: 480, label: 'Major I (Practical)', subject: null),
          DraftLecture(minute: 540, label: 'Major I (Practical)', subject: null),
        ],
        2: [
          DraftLecture(minute: 420, label: 'Maths', subject: 'Physics', printed: 'Maths'),
        ],
        3: [],
      },
    );
    TimetableDraft? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: TimetableReviewScreen(draft: draft, onSave: (d) async => saved = d),
      ),
    );
    expect(find.textContaining('3 lectures are worth a look'), findsOneWidget);
    expect(find.text('SAP shows this here. Your timetable says Maths.'), findsOneWidget);
    expect(find.text('No lectures'), findsOneWidget);

    // One answer settles both hours of the practical.
    await tester.tap(find.text('Major I (Practical)').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Physics Practical'));
    await tester.pumpAndSettle();
    expect(find.text('Physics Practical'), findsNWidgets(2));
    expect(find.textContaining('One lecture is worth a look'), findsOneWidget);

    await tester.tap(find.text('Physics'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No lecture then'));
    await tester.pumpAndSettle();
    expect(find.text('Tap any lecture to change it.'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(saved!.plans[2]!.slots, isEmpty);
    expect([for (final s in saved!.plans[1]!.slots) s.subject], [
      'Maths', 'Physics Practical', 'Physics Practical', //
    ]);
    expect(tester.takeException(), isNull);
  });
}
