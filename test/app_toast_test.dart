// The app's toast: how it leaves, what a finger does to it, and where it sits.
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/app_messenger.dart';
import 'package:attend_ease/widgets/app_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<SnackBarClosedReason> closed;
  late int undone;

  Future<ScaffoldMessengerState> pump(
    WidgetTester tester, {
    ThemeData? theme,
    double width = 400,
    double textScale = 1,
  }) async {
    closed = [];
    undone = 0;
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.withResponsiveOverlays(
          theme ?? AppTheme.darkTheme,
          width,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: AppMessenger(child: child!),
        ),
        home: const Scaffold(
          extendBody: true,
          bottomNavigationBar: SizedBox(height: 90),
        ),
      ),
    );
    return ScaffoldMessenger.of(tester.element(find.byType(Scaffold)));
  }

  Future<void> run(WidgetTester tester, [int milliseconds = 1000]) async {
    for (var i = 0; i < milliseconds ~/ 50; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  void show(ScaffoldMessengerState messenger, {bool undo = false}) => messenger
      .showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 4),
          content: const Text('Sync failed. Please try again.'),
          action: undo
              ? SnackBarAction(label: 'Undo', onPressed: () => undone++)
              : null,
        ),
      )
      .closed
      .then(closed.add);

  final card = find.byType(ToastCard);

  testWidgets('it leaves by itself', (tester) async {
    show(await pump(tester));
    await run(tester);
    expect(find.text('Sync failed'), findsOneWidget);
    expect(find.text('Please try again.'), findsOneWidget);
    expect(find.byIcon(Icons.error_rounded), findsOneWidget);
    await run(tester, 2800);
    expect(card, findsOneWidget);
    await run(tester, 700);
    expect(card, findsNothing);
    expect(closed, [SnackBarClosedReason.timeout]);
  });

  testWidgets('it arrives from below and comes to rest over the bar', (
    tester,
  ) async {
    show(await pump(tester));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final double early = tester.getRect(card).bottom;
    await run(tester);
    final Rect rest = tester.getRect(card);
    expect(early, greaterThan(rest.bottom + 10));
    expect(rest, Rect.fromLTRB(16, rest.top, 384, 800 - 90 - 4));
  });

  testWidgets('a flick down takes it away', (tester) async {
    show(await pump(tester));
    await run(tester);
    await tester.drag(card, const Offset(0, 80));
    await run(tester, 400);
    expect(card, findsNothing);
    expect(closed, [SnackBarClosedReason.swipe]);
  });

  testWidgets('a slow swipe down is not taken for one to the side', (
    tester,
  ) async {
    show(await pump(tester));
    await run(tester);
    await tester.timedDrag(
      card,
      const Offset(0, 90),
      const Duration(milliseconds: 400),
    );
    await run(tester, 400);
    expect(closed, [SnackBarClosedReason.swipe]);
  });

  testWidgets('let go early, it returns and gets its time again', (
    tester,
  ) async {
    show(await pump(tester));
    await run(tester);
    final Rect rest = tester.getRect(card);
    await run(tester, 2500);
    final finger = await tester.startGesture(tester.getCenter(card));
    await finger.moveBy(const Offset(0, 24));
    await finger.moveBy(const Offset(0, 6));
    await run(tester, 3000);
    expect(card, findsOneWidget, reason: 'held');
    await finger.moveBy(Offset.zero);
    await finger.up();
    await run(tester, 3000);
    expect(tester.getRect(card).top, moreOrLessEquals(rest.top, epsilon: 0.5));
    await run(tester, 1500);
    expect(card, findsNothing);
  });

  testWidgets('pulled left it shows Clear, which clears it', (tester) async {
    show(await pump(tester));
    await run(tester);
    final double left = tester.getRect(card).left;
    await tester.timedDrag(
      card,
      const Offset(-80, 0),
      const Duration(milliseconds: 400),
    );
    await run(tester, 600);
    expect(tester.getRect(card).left, moreOrLessEquals(left - 76, epsilon: 1));
    await tester.tap(find.text('Clear'));
    await run(tester, 800);
    expect(card, findsNothing);
    expect(closed, [SnackBarClosedReason.dismiss]);
  });

  testWidgets('pulled left and tapped, it closes over Clear', (tester) async {
    show(await pump(tester));
    await run(tester);
    final double left = tester.getRect(card).left;
    await tester.timedDrag(
      card,
      const Offset(-80, 0),
      const Duration(milliseconds: 400),
    );
    await run(tester, 600);
    await tester.tap(find.text('Sync failed'));
    await run(tester, 600);
    expect(tester.getRect(card).left, moreOrLessEquals(left, epsilon: 0.5));
  });

  testWidgets('pulled all the way left it goes at once', (tester) async {
    show(await pump(tester));
    await run(tester);
    await tester.drag(card, const Offset(-340, 0));
    await run(tester, 800);
    expect(card, findsNothing);
    expect(closed, [SnackBarClosedReason.dismiss]);
  });

  testWidgets('Undo runs once, however fast it is tapped', (tester) async {
    show(await pump(tester), undo: true);
    await run(tester);
    await tester.tap(find.text('Undo'));
    await tester.tap(find.text('Undo'), warnIfMissed: false);
    await run(tester, 400);
    expect(undone, 1);
    expect(card, findsNothing);
    expect(closed, [SnackBarClosedReason.action]);
  });

  testWidgets('a finger on an Undo does not buy it time', (tester) async {
    show(await pump(tester), undo: true);
    await run(tester);
    final finger = await tester.startGesture(
      tester.getCenter(find.text('Sync failed')),
    );
    await finger.moveBy(const Offset(0, -30));
    await run(tester, 3400);
    expect(card, findsNothing);
    await finger.up();
    await run(tester, 200);
  });

  testWidgets('swiping one away as another arrives leaves the new one', (
    tester,
  ) async {
    final messenger = await pump(tester);
    show(messenger);
    await run(tester);
    await tester.drag(card, const Offset(-340, 0));
    await tester.pump(const Duration(milliseconds: 60));
    messenger.showSnackBar(const SnackBar(content: Text('Timetable updated!')));
    await run(tester, 1500);
    expect(find.text('Timetable updated!'), findsOneWidget);
  });

  testWidgets('it lives on when its page closes, for no longer than it had', (
    tester,
  ) async {
    await pump(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('2'))),
    );
    await run(tester);
    show(ScaffoldMessenger.of(tester.element(find.text('2'))));
    await run(tester, 500);
    navigator.pop();
    await run(tester, 1500);
    expect(find.text('2'), findsNothing);
    expect(card, findsOneWidget);
    await run(tester, 2500);
    expect(card, findsNothing);
  });

  for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    testWidgets('long text fits a narrow phone, ${theme.brightness.name}', (
      tester,
    ) async {
      final messenger = await pump(
        tester,
        theme: theme,
        width: 320,
        textScale: 1.3,
      );
      messenger.showSnackBar(
        SnackBar(
          content: const Text(
            'Your nightly fetch now runs at 10:15 PM. That way everyone '
            'doesn\'t load the SVKM portal at once. Change it in Profile → '
            'Auto-Refresh from SAP.',
          ),
          action: SnackBarAction(label: 'Undo', onPressed: () {}),
        ),
      );
      await run(tester);
      expect(tester.takeException(), isNull);
      final Rect rect = tester.getRect(card);
      expect(rect.left, 16);
      expect(rect.right, 304);
    });
  }

  testWidgets('on a wide window it stays a chip in the middle', (tester) async {
    show(await pump(tester, width: 1000));
    await run(tester);
    final Rect rect = tester.getRect(card);
    expect(rect.width, AppTheme.snackBarMaxWidth);
    expect(rect.center.dx, 500);
  });
}
