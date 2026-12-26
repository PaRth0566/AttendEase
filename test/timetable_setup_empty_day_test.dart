// Regression test: the setup timetable's empty-day message overflowed its
// space by a few pixels on a 360×780 dp phone (Samsung A35), painting Flutter's
// yellow-and-black overflow strip above the Back / Finish Setup buttons.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/database/subject_dao.dart';
import 'package:attend_ease/database/timetable_dao.dart';
import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/models/timetable_entry.dart';
import 'package:attend_ease/screens/setup/timetable_setup_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'semester': 4});
    DBHelper.databaseFileName = 'timetable_setup_empty_day_test.db';
    await DBHelper.resetForTest();
    final path = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await databaseFactory.deleteDatabase(path);
  });

  testWidgets('an empty day fits on a 360×780 phone', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(
        size: Size(360, 780),
        devicePixelRatio: 3,
        padding: EdgeInsets.only(top: 24, bottom: 16),
      ),
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: const TimetableSetupScreen(),
      ),
    ));
    // Let the database load the (empty) day.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('No lectures on Monday'), findsOneWidget);
    expect(tester.takeException(), isNull); // no RenderFlex overflow
  });

  testWidgets('tapping through days quickly keeps lectures on their day', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dao = TimetableDao();
    await tester.runAsync(() async {
      final id = await SubjectDao().insertSubject(
        Subject(name: 'Maths', requiredPercent: 70, semester: 4),
      );
      await dao.insertEntry(
        TimetableEntry(dayOfWeek: 1, subjectId: id, lectureOrder: 1),
      );
    });
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    // The bar paints its words, so a day is found by what a screen reader says.
    Future<void> tapDay(String name) =>
        tester.tapAt(tester.getCenter(find.bySemanticsLabel(name)));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const TimetableSetupScreen(isEditMode: true),
      ),
    );
    await settle();
    expect(find.text('Maths'), findsOneWidget);

    // The second tap lands while the first day is still loading.
    await tapDay('Tuesday');
    await tapDay('Wednesday');
    await settle();
    // The last day tapped is the one the bar shows, so it is the one to open.
    expect(find.text('No lectures on Wednesday'), findsOneWidget);
    await tapDay('Thursday');
    await settle();

    final lectures = (await tester.runAsync(
      () async => [
        for (var day = 1; day <= 6; day++)
          (await dao.getEntriesForDay(day, 4)).length,
      ],
    ))!;
    expect(lectures, [1, 0, 0, 0, 0, 0]);
  });
}
