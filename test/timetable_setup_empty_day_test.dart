// Regression test: the setup timetable's "Free Day?" message overflowed its
// space by a few pixels on a 360×780 dp phone (Samsung A35), painting Flutter's
// yellow-and-black overflow strip above the Back / Finish Setup buttons.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attend_ease/database/db_helper.dart';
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

    expect(find.text('Free Day? 🏖️'), findsOneWidget);
    expect(tester.takeException(), isNull); // no RenderFlex overflow
  });
}
