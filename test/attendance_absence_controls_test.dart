import 'package:attend_ease/utils/attendance_absence.dart';
import 'package:attend_ease/widgets/attendance_absence_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the first date is after today and the last attendance record', () {
    final today = DateTime(2026, 12, 8, 15);
    final tomorrow = DateTime(2026, 12, 9);
    expect(firstPlannableAbsence(DateTime(2026, 12, 7), today), tomorrow);
    expect(firstPlannableAbsence(today, today), tomorrow);
    expect(
      firstPlannableAbsence(DateTime(2026, 12, 10), today),
      DateTime(2026, 12, 11),
    );
  });

  for (final rangeMode in [false, true]) {
    final mode = rangeMode ? 'date range' : 'specific dates';
    testWidgets('$mode calendar greys out and blocks unavailable dates', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AbsenceCalendarDialog(
              first: DateTime(2026, 12, 9),
              last: DateTime(2027, 1, 15),
              rangeMode: rangeMode,
              plan: null,
            ),
          ),
        ),
      );

      final previousMonth = find.widgetWithIcon(IconButton, Icons.chevron_left);
      final nextMonth = find.widgetWithIcon(IconButton, Icons.chevron_right);
      expect(tester.widget<IconButton>(previousMonth).onPressed, isNull);
      final recordedDay = find.text('8');
      final firstAvailable = find.text('9');
      final saturday = find.text('12');
      expect(tester.widget<Text>(recordedDay).style!.color!.a, lessThan(1));
      expect(tester.widget<Text>(find.text('5')).style!.color!.a, lessThan(1));
      expect(tester.widget<Text>(saturday).style!.color!.a, 1);
      expect(
        tester.widget<Text>(saturday).style,
        tester.widget<Text>(firstAvailable).style,
      );
      expect(
        tester.widget<Text>(find.text('Sat')).style,
        tester.widget<Text>(find.text('Wed')).style,
      );
      await tester.tap(recordedDay);
      await tester.pumpAndSettle();
      expect(
        find.text(rangeMode ? 'Tap the first day off' : 'Apply (0)'),
        findsOneWidget,
      );

      await tester.tap(firstAvailable);
      await tester.pumpAndSettle();
      final selectedStyle = tester.widget<Text>(firstAvailable).style!;
      expect(selectedStyle.fontWeight, FontWeight.bold);
      expect(selectedStyle.color!.a, 1);
      final accent = Theme.of(
        tester.element(firstAvailable),
      ).colorScheme.primary;
      final filledDay = find.byWidgetPredicate(
        (widget) =>
            widget is AnimatedContainer &&
            widget.decoration ==
                BoxDecoration(color: accent, shape: BoxShape.circle),
      );
      expect(
        find.ancestor(of: firstAvailable, matching: filledDay),
        findsOneWidget,
      );
      expect(find.ancestor(of: recordedDay, matching: filledDay), findsNothing);
      expect(
        find.text(rangeMode ? 'Tap the last day off' : 'Apply (1)'),
        findsOneWidget,
      );

      await tester.tap(nextMonth);
      await tester.pumpAndSettle();
      expect(find.text('January 2027'), findsOneWidget);
      expect(tester.widget<IconButton>(nextMonth).onPressed, isNull);
      final afterTerm = find.text('16');
      expect(tester.widget<Text>(afterTerm).style!.color!.a, lessThan(1));
      await tester.tap(afterTerm);
      await tester.pumpAndSettle();
      expect(
        find.text(rangeMode ? 'Tap the last day off' : 'Apply (1)'),
        findsOneWidget,
      );

      await tester.tap(previousMonth);
      await tester.pumpAndSettle();
      expect(find.text('December 2026'), findsOneWidget);
      expect(tester.widget<IconButton>(previousMonth).onPressed, isNull);
      await tester.tap(saturday);
      await tester.pumpAndSettle();
      if (rangeMode) {
        expect(find.text('9–12 Dec 2026'), findsOneWidget);
        expect(
          tester.widget<Text>(find.text('10')).style!.fontWeight,
          FontWeight.bold,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Apply range'),
              )
              .onPressed,
          isNotNull,
        );
      } else {
        expect(find.text('Apply (2)'), findsOneWidget);
      }
    });
  }
}
