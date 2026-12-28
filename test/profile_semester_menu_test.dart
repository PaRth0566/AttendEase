// The profile card's semester button opens the app's own menu, and the card
// stays where it is while the menu closes back into it.
import 'dart:async';

import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/profile/profile_screen.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/glass_menu_picker.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Switching semester backs up, which skips itself with nobody signed in.
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    // There is no phone to answer these. Left unanswered, they are no error.
    for (final listener in ['IdToken', 'AuthState']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
            'dev.flutter.pigeon.firebase_auth_platform_interface'
            '.FirebaseAuthHostApi.register${listener}Listener',
            (_) => Completer<ByteData?>().future,
          );
    }
    sqfliteFfiInit();
    ShowcaseView.register();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'profile_semester_menu_test.db';
  });

  tearDownAll(() async {
    final path = '${await getDatabasesPath()}/${DBHelper.databaseFileName}';
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(path);
  });

  final button = find.byType(GlassMenuPicker<int>);

  /// Lets the database answer until [found] is on the page.
  Future<void> waitFor(WidgetTester tester, Finder found) async {
    for (var i = 0; i < 100 && found.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(found, findsOneWidget);
  }

  /// Lets the menu finish moving. A long frame only slows it down.
  Future<void> move(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> show(
    WidgetTester tester,
    Map<String, Object> saved, {
    double width = 390,
    double textScale = 1,
  }) async {
    SharedPreferences.setMockInitialValues({
      'full_name': 'Asha Venkataraman Kulkarni',
      'course': 'B.Sc. Information Technology',
      'year': '2026',
      ...saved,
    });
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const ProfileScreen(),
      ),
    );
    await waitFor(tester, button);
  }

  testWidgets('a semester is chosen from the menu', (tester) async {
    await show(tester, {'semester': 5, 'portal_current_semester': 6});
    expect(find.text('Sem 5'), findsOneWidget);
    await tester.tap(button);
    await move(tester);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Semester 8'), findsOneWidget);
    expect(find.text('Semester 6 (current)'), findsOneWidget);

    await tester.tap(find.text('Semester 3'));
    // The card may not make way for a spinner: the menu is on its way back.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(button, findsOneWidget);
    }
    expect(find.text('Sem 3'), findsOneWidget);
    await waitFor(tester, find.text('Switched to Semester 3'));
    await move(tester);
    expect(find.text('Semester 8'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('semester'), 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a junior college student chooses a term', (tester) async {
    await show(tester, {
      'semester': 11,
      'college_type': 'junior',
      'term': 'FYJC',
    });
    await tester.tap(button);
    await move(tester);
    await tester.tap(find.text('SYJC'));
    await waitFor(tester, find.text('Switched to SYJC'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('semester'), 12);
    expect(prefs.getString('term'), 'SYJC');
    expect(tester.takeException(), isNull);
  });

  testWidgets('it fits a narrow phone and large text', (tester) async {
    await show(tester, {'semester': 5}, width: 320, textScale: 1.6);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(button).height, greaterThanOrEqualTo(36));
    await tester.tap(button);
    await move(tester);
    expect(find.text('Semester 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
