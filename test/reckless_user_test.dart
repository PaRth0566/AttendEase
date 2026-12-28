// What happens when the app is used in ways nobody planned for: Back in the
// middle of things, two fingers at once, the same button over and over, names
// made of emoji, and files that are not what they claim to be.
import 'dart:async';
import 'dart:math';

import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/router/back_button.dart';
import 'package:attend_ease/screens/root/root_screen.dart';
import 'package:attend_ease/screens/setup/add_subjects_screen.dart';
import 'package:attend_ease/screens/setup/attendance_criteria_screen.dart';
import 'package:attend_ease/services/attendance_report_pdf.dart';
import 'package:attend_ease/services/auto_refresh_service.dart';
import 'package:attend_ease/services/local_pdf_parser.dart';
import 'package:attend_ease/services/pdf_attendance_import_service.dart';
import 'package:attend_ease/services/portal/portal_credentials_store.dart';
import 'package:attend_ease/services/report_picker.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/utils/calculation_utils.dart';
import 'package:attend_ease/widgets/app_overlays.dart';
import 'package:attend_ease/widgets/app_tour.dart';
import 'package:attend_ease/widgets/setup_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;

  Future<Database> freshDatabase() async {
    DBHelper.databaseFileName = 'reckless_user_test.db';
    await DBHelper.resetForTest();
    await deleteDatabase(
      path.join(await getDatabasesPath(), DBHelper.databaseFileName),
    );
    return DBHelper.instance.database;
  }

  tearDown(DBHelper.resetForTest);

  /// A home page with [page] opened on top of it.
  Future<void> open(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => page),
              ),
              child: const Text('home'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('home'));
    await tester.pumpAndSettle();
  }

  group('Back', () {
    Widget worker(void Function(VoidCallback close) started) => Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => started(showProgressOverlay(context)),
          child: const Text('work'),
        ),
      ),
    );

    testWidgets('does not close a progress overlay, or the page under it', (tester) async {
      late VoidCallback close;
      await open(tester, worker((c) => close = c));
      await tester.tap(find.text('work'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      for (var i = 0; i < 3; i++) {
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      close();
      close();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('work'), findsOneWidget, reason: 'the page must stay');
    });

    testWidgets('a progress overlay leaves a dialog opened above it alone', (tester) async {
      late VoidCallback close;
      late BuildContext page;
      await open(
        tester,
        Builder(
          builder: (context) {
            page = context;
            return worker((c) => close = c);
          },
        ),
      );
      await tester.tap(find.text('work'));
      await tester.pump(const Duration(seconds: 1));
      unawaited(
        showAppDialog<void>(context: page, builder: (_) => const Text('question')),
      );
      await tester.pump(const Duration(seconds: 1));
      close();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('question'), findsOneWidget);
    });

    testWidgets('goes to the Dashboard, and leaves the app from there', (tester) async {
      SharedPreferences.setMockInitialValues({
        AppTour.seenKey: true,
        'battery_prompt_shown': true,
      });
      await tester.runAsync(freshDatabase);
      tester.view.physicalSize = const Size(390, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final left = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemNavigator.pop') left.add(call.method);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      StatefulShellBranch branch(String path) => StatefulShellBranch(
        routes: [GoRoute(path: path, builder: (_, _) => const SizedBox.shrink())],
      );
      final navigator = GlobalKey<NavigatorState>();
      final router = GoRouter(
        navigatorKey: navigator,
        initialLocation: '/dashboard',
        routes: [
          GoRoute(path: '/web/home', builder: (_, _) => const Text('website')),
          StatefulShellRoute.indexedStack(
            builder: (_, _, shell) => RootScreen(navigationShell: shell),
            branches: [branch('/dashboard'), branch('/calendar'), branch('/profile')],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: withAppBackButton(router, navigator),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 25; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      String location() => router.routerDelegate.currentConfiguration.uri.path;
      await settle();
      tester.widget<GlassTabBar>(find.byType(GlassTabBar)).onTabSelected(2);
      await settle();
      expect(location(), '/profile');

      // A dialog over a tab: Back closes that and nothing else.
      unawaited(
        showAppDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => const Text('question'),
        ),
      );
      await settle();
      expect(find.text('question'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle();
      expect(find.text('question'), findsNothing);
      expect(location(), '/profile');
      expect(left, isEmpty);

      await tester.binding.handlePopRoute();
      await settle();
      expect(location(), '/dashboard');
      expect(left, isEmpty);

      await tester.binding.handlePopRoute();
      await settle();
      expect(left, ['SystemNavigator.pop']);
      expect(find.text('website'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 1));
    });
  });

  group('too many taps', () {
    testWidgets('two fingers on a dialog press one button', (tester) async {
      final pressed = <String>[];
      await open(
        tester,
        Builder(
          builder: (page) => Scaffold(
            body: TextButton(
              onPressed: () => showAppDialog<void>(
                context: page,
                builder: (dialog) => AlertDialog(
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final name in ['one', 'two'])
                        TextButton(
                          onPressed: () {
                            pressed.add(name);
                            Navigator.pop(dialog);
                          },
                          child: Text(name),
                        ),
                    ],
                  ),
                ),
              ),
              child: const Text('ask'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ask'));
      await tester.pumpAndSettle();

      final first = await tester.startGesture(tester.getCenter(find.text('one')));
      await tester.pump(const Duration(milliseconds: 16));
      final second = await tester.startGesture(
        tester.getCenter(find.text('two')),
        pointer: 9001, // one the test binding has not handed out
      );
      await tester.pump(const Duration(milliseconds: 16));
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(pressed, ['one']);
      expect(find.text('ask'), findsOneWidget, reason: 'only the dialog closes');
    });

    testWidgets('Save runs once, and Back waits for it', (tester) async {
      var saves = 0;
      final saving = Completer<void>();
      await open(
        tester,
        Builder(
          builder: (context) => SetupPage(
            title: 'Subjects',
            onBack: () => Navigator.pop(context),
            onNext: () async {
              saves++;
              await saving.future;
              if (context.mounted) context.popOnce();
            },
            nextLabel: 'Save',
            child: const SizedBox.shrink(),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.tap(find.text('Save'));
      }
      await tester.tap(find.text('Back'));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      expect(saves, 1);
      expect(find.text('Subjects'), findsOneWidget);

      saving.complete();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a failed save says so and can be tried again', (tester) async {
      var saves = 0;
      await open(
        tester,
        SetupPage(
          title: 'Subjects',
          onBack: () {},
          onNext: () async {
            saves++;
            throw StateError('disk full');
          },
          nextLabel: 'Save',
          child: const SizedBox.shrink(),
        ),
      );
      await tester.tap(find.text('Save'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Could not save. Please try again.'), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(saves, 2);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });
  });

  group('odd input', () {
    testWidgets('the same subject can not be added twice, however it is typed', (tester) async {
      SharedPreferences.setMockInitialValues({'semester': 1});
      await tester.runAsync(freshDatabase);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.lightTheme, home: const AddSubjectsScreen()),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      Future<void> add(String name) async {
        await tester.enterText(find.byType(TextField), name);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump(const Duration(milliseconds: 100));
      }

      await add('Data Structures');
      await add('  data   STRUCTURES ');
      expect(find.byTooltip('Delete Data Structures'), findsOneWidget);
      expect(find.textContaining('already in your list'), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);

      await add('x' * 5000);
      expect(find.text('x' * 80), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('a target takes a comma and nothing but a number', (tester) async {
      SharedPreferences.setMockInitialValues({'college_type': 'degree'});
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.lightTheme, home: const AttendanceCriteriaScreen()),
      );
      await tester.pumpAndSettle();
      Future<String> type(String text) async {
        await tester.enterText(find.byType(TextField).first, text);
        return tester.widget<TextField>(find.byType(TextField).first).controller!.text;
      }

      expect(await type('72,5'), '72.5');
      expect(await type('-1e9'), '19');
      expect(await type('NaN'), '');
      expect(await type('99999999999'), '99999');
    });

    test('emoji and other scripts still make a PDF', () async {
      final bytes = await buildAttendanceReportPdf(
        meta: const ReportMeta(
          periodKind: 'Semester',
          periodLabel: 'Semester 5',
          semester: 5,
          studentName: '😀 पार्थ',
          course: '🎓' ' BSc',
        ),
        rows: [
          for (final name in ['🧪', 'गणित', 'العربية', 'x' * 200, ''])
            ReportSubjectRow(name: name, attended: 1, total: 2, requiredPercent: 75),
        ],
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('files that are not reports are refused, never a crash', () async {
      final random = Random(7);
      Uint8List noise(int n) =>
          Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);
      final files = <Uint8List>[
        Uint8List(0),
        noise(10),
        noise(4000),
        Uint8List.fromList('%PDF-1.7'.codeUnits),
        Uint8List.fromList([...'%PDF-1.7\n'.codeUnits, ...noise(4000)]),
        Uint8List.fromList('%PDF-1.4\ntrailer<</Root 1 0 R>>\n%%EOF'.codeUnits),
      ];
      for (final (i, file) in files.indexed) {
        Object? error;
        try {
          await LocalPdfParser.extractAttendanceFromPdf(
            file,
          ).timeout(const Duration(seconds: 25));
        } catch (e) {
          error = e;
        }
        expect(error, isNotNull, reason: 'file $i');
        expect(error, isNot(isA<TimeoutException>()), reason: 'file $i');
      }
    });

    test('a file too big for a report is refused before it is read', () {
      checkReportSize(maxReportBytes);
      expect(
        () => checkReportSize(maxReportBytes + 1),
        throwsA(isA<FormatException>()),
      );
    });

    test('a report whose dates span centuries does not fill the database', () async {
      SharedPreferences.setMockInitialValues({});
      final db = await freshDatabase();
      await PdfAttendanceImportService().replaceSemesterFromParsedPdf(
        data: {
          'subjects': ['Maths'],
          'startDate': '0001-01-01',
          'endDate': '2199-12-31',
          'attendanceRecords': [
            {'date': '2199-12-30', 'subject': 'Maths', 'status': 'P', 'time': '9:00 AM'},
          ],
        },
        semester: 1,
      );
      expect(await db.query('attendance_records'), hasLength(1));
      expect(await db.query('imported_report_dates'), hasLength(1));
    });
  });

  test('the skip counts are exact for every target a student can set', () {
    // Whole numbers throughout, so there is nothing to round.
    for (var half = 2; half <= 200; half++) {
      final target = half / 2;
      for (var total = 1; total <= 120; total++) {
        for (var attended = 0; attended <= total; attended++) {
          bool ok(int a, int t) => a * 200 >= half * t;
          final why = '$attended of $total for $target%';
          final spare = lecturesToSpare(attended, total, target);
          final needed = lecturesToAttend(attended, total, target);
          if (meetsTarget(calculatePercentage(attended, total), target) !=
              ok(attended, total)) {
            fail('standing: $why');
          }
          if (ok(attended, total)) {
            if (!ok(attended, total + spare) || ok(attended, total + spare + 1)) {
              fail('$spare to spare: $why');
            }
          } else if (half < 200) {
            if (!ok(attended + needed, total + needed) ||
                ok(attended + needed - 1, total + needed - 1)) {
              fail('$needed to attend: $why');
            }
          }
        }
      }
    }
  });

  group('logging out during a fetch', () {
    test('stops it from storing anything afterwards', () async {
      final account = AutoRefreshService.accountForTest;
      await AutoRefreshService.abandonRuns();
      var stored = false;
      await expectLater(
        AutoRefreshService.writeForTest(account, () async => stored = true),
        throwsStateError,
      );
      expect(stored, isFalse);
    });

    test('waits for what it was already storing, even if that fails', () async {
      final storing = Completer<void>();
      final write = AutoRefreshService.writeForTest(
        AutoRefreshService.accountForTest,
        () => storing.future,
      );
      final failed = expectLater(write, throwsStateError);
      var cleared = false;
      final clearing = AutoRefreshService.abandonRuns().then((_) => cleared = true);
      await pumpEventQueue();
      expect(cleared, isFalse);
      storing.completeError(StateError('disk full'));
      await clearing;
      await failed;
      expect(cleared, isTrue);
    });
  });

  test('a login the phone can no longer unlock counts as none', () async {
    const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final saved = <String, String>{};
    var broken = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'deleteAll') {
        broken = false;
        saved.clear();
        return null;
      }
      if (broken) throw PlatformException(code: 'Exception encountered');
      if (call.method == 'write') saved[args['key'] as String] = args['value'] as String;
      return call.method == 'read' ? saved[args['key']] : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    const store = PortalCredentialsStore();
    expect(await store.has(), isFalse);
    expect(await store.read(), isNull);
    await store.write('40721', 'secret');
    expect((await store.read())?.password, 'secret');
  });
}
