import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/day_picker.dart';
import 'package:attend_ease/widgets/month_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime? answer;

  Future<void> open(
    WidgetTester tester, {
    required DateTime initial,
    DateTime? first,
    DateTime? last,
    Size size = const Size(400, 800),
    double textScale = 1,
    ThemeData? theme,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    answer = null;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.darkTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await pickDay(
              context: context,
              initialDate: initial,
              firstDate: first ?? DateTime(2026, 7, 6),
              lastDate: last ?? DateTime(2026, 11, 20),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('it answers with a local day at midnight', (tester) async {
    await open(tester, initial: DateTime(2026, 8, 10, 15, 30));
    expect(find.text('Monday, 10 August 2026'), findsOneWidget);
    await tester.tap(find.text('21').first);
    await tester.pumpAndSettle();
    expect(find.text('Friday, 21 August 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    // Turning the month picks nothing by itself.
    expect(find.text('Friday, 21 August 2026'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(answer, DateTime(2026, 8, 21));
    expect(answer!.isUtc, isFalse);
  });

  testWidgets('cancel, Back and a tap outside answer nothing', (tester) async {
    for (final close in <Future<void> Function()>[
      () => tester.tap(find.text('Cancel')),
      () => tester.binding.handlePopRoute(),
      () => tester.tapAt(const Offset(4, 4)),
    ]) {
      await open(tester, initial: DateTime(2026, 8, 10));
      await tester.tap(find.text('21').first);
      await close();
      await tester.pumpAndSettle();
      expect(find.byType(DayPickerDialog), findsNothing);
      expect(answer, isNull);
    }
  });

  testWidgets('a day outside the range moves to its nearest end', (
    tester,
  ) async {
    for (final (initial, nearest) in [
      (DateTime(2020), DateTime(2026, 7, 6)),
      (DateTime(2030), DateTime(2026, 11, 20)),
    ]) {
      await open(tester, initial: initial);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(answer, nearest);
    }
  });

  testWidgets('it has no legend, and fits small phones and large text', (
    tester,
  ) async {
    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      for (final size in const [Size(300, 560), Size(700, 330)]) {
        await open(
          tester,
          initial: DateTime(2026, 8, 10),
          size: size,
          textScale: 1.6,
          theme: theme,
        );
        expect(find.byType(CalendarLegend), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('the wheel reaches a far year in one go', (tester) async {
    await open(
      tester,
      initial: DateTime(2026, 8, 10),
      first: DateTime(2020),
      last: DateTime(2031, 12, 31),
    );
    await tester.tap(find.text('August 2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2028'));
    await tester.pumpAndSettle();
    expect(find.text('August 2028'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
