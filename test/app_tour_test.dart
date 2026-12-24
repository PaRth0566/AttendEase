import 'dart:async';

import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/database/subject_dao.dart';
import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/screens/root/root_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/app_tour.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String databasePath;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'app_tour_test.db';
    databasePath = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await databaseFactory.deleteDatabase(databasePath);
    await SubjectDao().insertSubject(
      Subject(name: 'Mathematics', requiredPercent: 75, semester: 1),
    );
  });

  tearDownAll(() async {
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(databasePath);
  });

  final bubble = find.byType(TourBubble);
  Finder tourText(String text) =>
      find.descendant(of: bubble, matching: find.text(text));

  /// Lets the app and the database run until [text] can be tapped.
  Future<void> waitFor(WidgetTester tester, String text) async {
    final target = tourText(text).hitTestable();
    await tester.runAsync(() async {
      for (var attempt = 0; attempt < 120; attempt++) {
        await tester.pump(const Duration(milliseconds: 80));
        if (target.evaluate().isNotEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(target, findsOneWidget);
  }

  /// Opens the app and starts the tour, up to its first step.
  Future<void> startTour(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({
      AppTour.seenKey: true,
      'battery_prompt_shown': true,
    });
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const RootScreen()),
    );
    AppTour.instance.requestStart();
    await waitFor(tester, 'Start tour');
    await tester.tap(tourText('Start tour').hitTestable());
    await waitFor(tester, '1 of 10');
  }

  /// Skips the rest of the tour and closes the app. Skipping goes back to the
  /// Dashboard, which reads its data again, and a test may not end during that.
  Future<void> skipTour(WidgetTester tester) async {
    await tester.tap(tourText('Skip').hitTestable());
    await tester.pumpAndSettle();
    expect(bubble, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      final db = await DBHelper.instance.database;
      // Reads are served in order, so each of these returns after the ones
      // before it. A few, because one read can lead to the next.
      for (var i = 0; i < 10; i++) {
        await db.rawQuery('SELECT 1');
        await tester.pump();
      }
    });
  }

  testWidgets('Back revisits previous steps within and across tabs', (
    tester,
  ) async {
    Future<void> move(String action, int step) async {
      await tester.tap(tourText(action).hitTestable());
      await waitFor(tester, '$step of 10');
    }

    await startTour(tester);
    expect(tourText('Back'), findsNothing);
    await move('Next', 2);
    await move('Back', 1);
    for (var step = 2; step <= 7; step++) {
      await move('Next', step);
    }
    expect(tourText('Auto-Refresh from SAP'), findsOneWidget);

    await move('Back', 6);
    expect(tourText('Correct an attendance mark'), findsOneWidget);
    await move('Back', 5);
    expect(tourText('Your attendance calendar'), findsOneWidget);
    await move('Back', 4);
    await move('Back', 3);
    for (var step = 4; step <= 9; step++) {
      await move('Next', step);
    }
    expect(tourText('Account Settings'), findsOneWidget);

    await skipTour(tester);
  });

  testWidgets('a Calendar that is slow to load loses none of its steps', (
    tester,
  ) async {
    await startTour(tester);
    // Every other read now waits its turn, the Calendar's included.
    final loaded = Completer<void>();
    await tester.runAsync(() async {
      final db = await DBHelper.instance.database;
      unawaited(db.transaction((_) => loaded.future));
    });
    for (var step = 2; step <= 4; step++) {
      await tester.tap(tourText('Next').hitTestable());
      await waitFor(tester, '$step of 10');
    }
    await tester.tap(tourText('Next').hitTestable());
    await tester.runAsync(() async {
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 80));
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(bubble, findsNothing);

    loaded.complete();
    await waitFor(tester, '5 of 10');
    await tester.tap(tourText('Next').hitTestable());
    await waitFor(tester, '6 of 10');

    await skipTour(tester);
  });
}
