// Messages must never pile up: tapping a button many times used to queue one
// copy of its message per tap, and they played one after another.
import 'package:attend_ease/screens/profile/bug_report_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/app_messenger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ScaffoldMessengerState> _pump(
  WidgetTester tester, [
  Widget home = const Scaffold(),
]) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.lightTheme,
      // Mounted where main.dart mounts it.
      builder: (_, child) => AppMessenger(child: child!),
      home: home,
    ),
  );
  return ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first));
}

/// Long enough for a slide in or out to finish, and its timer to start.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

SnackBar _bar(String text) => SnackBar(content: Text(text));

void main() {
  testWidgets('many taps on Submit show the message once', (tester) async {
    // A toast's title takes no full stop.
    const message = 'Please fill out both the title and description';
    final submit = find.text('Submit Bug Report');
    await _pump(tester, const BugReportScreen());
    for (var i = 0; i < 8; i++) {
      await tester.tap(submit);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _settle(tester);
    expect(find.text(message), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    expect(find.text(message), findsNothing);

    // A later empty submit still explains itself.
    await tester.tap(submit);
    await _settle(tester);
    expect(find.text(message), findsOneWidget);
  });

  testWidgets('a repeat with an icon beside its text is a repeat too', (
    tester,
  ) async {
    final messenger = await _pump(tester);
    SnackBar bar() => const SnackBar(
      content: Row(
        children: [
          Icon(Icons.error),
          Expanded(child: Text('Failed')),
        ],
      ),
    );
    final first = messenger.showSnackBar(bar());
    await _settle(tester);
    expect(messenger.showSnackBar(bar()), same(first));
  });

  testWidgets('a different message replaces the one on screen', (tester) async {
    final messenger = await _pump(tester);
    messenger.showSnackBar(_bar('one'));
    await _settle(tester);
    messenger
      ..showSnackBar(_bar('two'))
      ..showSnackBar(_bar('three'))
      ..showSnackBar(_bar('four'));
    await _settle(tester);
    expect(find.text('one'), findsNothing);
    expect(find.text('four'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a failure repeated late gets its full time on screen', (
    tester,
  ) async {
    final messenger = await _pump(tester);
    messenger.showSnackBar(_bar('Sync failed'));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 3));
    messenger.showSnackBar(_bar('Sync failed'));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Sync failed'), findsOneWidget);
  });

  testWidgets('a second Undo bar with the same words runs its own undo', (
    tester,
  ) async {
    final messenger = await _pump(tester);
    final undone = <int>[];
    for (final record in [1, 2]) {
      messenger.showSnackBar(
        SnackBar(
          content: const Text('Maths deleted'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => undone.add(record),
          ),
        ),
      );
      await _settle(tester);
    }
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(undone, [2]);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('works with a screen reader, where bars close at once', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final messenger = await _pump(tester);
    messenger.showSnackBar(_bar('one'));
    await _settle(tester);
    messenger.showSnackBar(_bar('two'));
    await _settle(tester);
    expect(find.text('one'), findsNothing);
    expect(find.text('two'), findsOneWidget);
  });
}
