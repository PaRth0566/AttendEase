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

  testWidgets('Back revisits previous steps within and across tabs', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      AppTour.seenKey: true,
      'battery_prompt_shown': true,
    });
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final bubble = find.byType(TourBubble);
    Finder tourText(String text) =>
        find.descendant(of: bubble, matching: find.text(text));

    Future<void> waitFor(String text) async {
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

    Future<void> move(String action, int step) async {
      await tester.tap(tourText(action).hitTestable());
      await waitFor('$step of 10');
    }

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const RootScreen()),
    );
    AppTour.instance.requestStart();
    await waitFor('Start tour');
    await move('Start tour', 1);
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

    await tester.tap(tourText('Skip').hitTestable());
    await tester.pumpAndSettle();
    expect(bubble, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
