// The browser flow keeps its report in localStorage (via shared_preferences)
// and never touches Firebase. These pin down the store's round-trip, that
// calendar edits flow into the dashboard numbers, and the router's web guard.
import 'dart:convert';
import 'dart:io';

import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/router/web_routes.dart';
import 'package:attend_ease/screens/web/web_calendar_page.dart';
import 'package:attend_ease/screens/web/web_dashboard_page.dart';
import 'package:attend_ease/screens/web/web_home_page.dart';
import 'package:attend_ease/screens/web/web_profile_page.dart';
import 'package:attend_ease/screens/web/web_timetable_page.dart';
import 'package:attend_ease/services/web_report_importer.dart';
import 'package:attend_ease/services/web_report_store.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

/// A report whose lectures end yesterday, so the week planner, trend and
/// calendar all have something to show relative to "today".
WebReport sampleReport() {
  final subjects = [
    for (final (i, n) in const [
      'Data Structures',
      'Operating Systems',
      'Computer Networks',
      'Discrete Mathematics',
      'Database Management Systems',
    ].indexed)
      Subject(id: i + 1, name: n, requiredPercent: 75, semester: 1),
  ];
  // Mon..Sat timetable: weekday -> subject ids.
  const timetable = {
    1: [1, 2, 3],
    2: [4, 5, 1],
    3: [2, 3],
    4: [1, 4, 5],
    5: [3, 2, 4],
    6: [5],
  };
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final lectures = <WebLecture>[];
  var n = 0;
  for (var d = today.subtract(const Duration(days: 84));
      d.isBefore(today);
      d = d.add(const Duration(days: 1))) {
    final ids = timetable[d.weekday] ?? const [];
    for (final (slot, id) in ids.indexed) {
      n++;
      // Deterministic spread: subject 3 is shaky, subject 5 is solid.
      final absent = switch (id) {
        3 => n % 3 == 0,
        5 => false,
        _ => n % 6 == 0,
      };
      final recent = today.difference(d).inDays <= 2;
      lectures.add(
        WebLecture(
          date: DateFormat('yyyy-MM-dd').format(d),
          subjectId: id,
          time: '${9 + slot}:20:00 AM',
          status: recent && slot == 0 ? 'NU' : (absent ? 'A' : 'P'),
        ),
      );
    }
  }
  return WebReport(
    studentName: 'AARAV MEHUL SHAH',
    program: 'B.Tech Computer Engineering',
    semester: '5',
    academicYear: '2026-27',
    collegeType: 'degree',
    startDate: DateFormat('yyyy-MM-dd').format(lectures.first.day!),
    endDate: DateFormat('yyyy-MM-dd').format(lectures.last.day!),
    fileName: 'AttendanceReport.pdf',
    uploadedAt: DateTime(2026, 10, 3, 10, 30),
    source: 'local',
    overallTarget: 75,
    subjects: subjects,
    lectures: lectures,
    fixedStats: const {},
  );
}

/// The next [weekday] strictly after today.
DateTime _nextWeekday(int weekday) {
  final now = DateTime.now();
  var d = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
  while (d.weekday != weekday) {
    d = d.add(const Duration(days: 1));
  }
  return d;
}

Future<void> _loadFonts() async {
  final inter = FontLoader('Inter');
  for (final f in ['Regular', 'SemiBold', 'Bold']) {
    final bytes = File('assets/fonts/Inter-$f.ttf').readAsBytesSync();
    inter.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await inter.load();
  final poppinsLoader = FontLoader('Poppins');
  for (final f in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    final bytes = File('assets/fonts/Poppins-$f.ttf').readAsBytesSync();
    poppinsLoader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await poppinsLoader.load();
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  final icons = File(
    '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await WebReportStore.instance.clear();
  });

  group('WebReportStore', () {
    test('persists to local storage and restores', () async {
      await WebReportStore.instance.save(sampleReport());
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('web_report_v1');
      expect(raw, isNotNull);
      expect(jsonDecode(raw!)['studentName'], 'AARAV MEHUL SHAH');

      await WebReportStore.instance.load();
      final r = WebReportStore.instance.report!;
      expect(r.subjects, hasLength(5));
      expect(r.lectures, hasLength(sampleReport().lectures.length));
    });

    test('stats count only P and A, and follow calendar edits', () async {
      final report = sampleReport();
      await WebReportStore.instance.save(report);
      final before = WebReportStore.instance.report!.stats[1]!;

      final nu = report.lectures.firstWhere(
        (l) => l.subjectId == 1 && l.status == 'NU',
      );
      await WebReportStore.instance.setLectureStatus(nu, 'P');
      final after = WebReportStore.instance.report!.stats[1]!;
      expect(after['total'], before['total']! + 1);
      expect(after['attended'], before['attended']! + 1);
      expect(WebReportStore.instance.report!.editedCount, 1);

      await WebReportStore.instance.revertAllEdits();
      expect(WebReportStore.instance.report!.stats[1], before);
      expect(WebReportStore.instance.report!.editedCount, 0);
    });

    test('editing back to the report value clears the edit marker', () {
      const l = WebLecture(date: '2026-09-01', subjectId: 1, time: '', status: 'A');
      final edited = l.withStatus('P');
      expect(edited.isEdited, isTrue);
      expect(edited.originalStatus, 'A');
      final back = edited.withStatus('A');
      expect(back.isEdited, isFalse);
      expect(back.originalStatus, isNull);
    });

    test('a custom timetable drives expectedOn, persists, and resets', () async {
      await WebReportStore.instance.save(sampleReport());
      final nextMonday = _nextWeekday(DateTime.monday);
      final inferred = WebReportStore.instance.report!.expectedOn(nextMonday);
      expect(inferred.map((l) => l.subjectId), [1, 2, 3]);

      await WebReportStore.instance.simulate(inferred.first, 'P');
      expect(WebReportStore.instance.report!.simulatedCount, 1);

      // Monday becomes a single 8 AM lecture of subject 4.
      await WebReportStore.instance.setTimetable({
        DateTime.monday: [const TimetableSlot(4, '8:00:00 AM')],
      });
      var r = WebReportStore.instance.report!;
      expect(r.hasCustomTimetable, isTrue);
      expect(r.expectedOn(nextMonday).map((l) => l.subjectId), [4]);
      expect(r.expectedOn(nextMonday).single.time, '8:00:00 AM');
      // The simulated lecture no longer matches a slot, so it is dropped
      // rather than left counting toward every number.
      expect(r.simulatedCount, 0);

      await WebReportStore.instance.load();
      r = WebReportStore.instance.report!;
      expect(r.expectedOn(nextMonday).map((l) => l.subjectId), [4]);

      await WebReportStore.instance.setTimetable(null);
      r = WebReportStore.instance.report!;
      expect(r.hasCustomTimetable, isFalse);
      expect(r.expectedOn(nextMonday).map((l) => l.subjectId), [1, 2, 3]);
    });

    test('simulated lectures count, stay flagged, and clear in one go', () async {
      await WebReportStore.instance.save(sampleReport());
      final r = WebReportStore.instance.report!;
      final nextMonday = _nextWeekday(DateTime.monday);
      expect(r.canSimulate(nextMonday), isTrue);
      // The sample timetable holds subjects 1, 2, 3 on Mondays.
      final slots = r.expectedOn(nextMonday);
      expect(slots.map((l) => l.subjectId), [1, 2, 3]);
      expect(slots.first.time, isNotEmpty);

      final before = r.stats[1]!;
      await WebReportStore.instance.simulate(slots.first, 'A');
      final after = WebReportStore.instance.report!;
      expect(after.simulatedCount, 1);
      expect(after.editedCount, 0);
      expect(after.stats[1]!['total'], before['total']! + 1);
      expect(after.stats[1]!['attended'], before['attended']);

      // Survives a reload from local storage.
      await WebReportStore.instance.load();
      expect(WebReportStore.instance.report!.simulatedCount, 1);

      await WebReportStore.instance.simulate(slots.first, null);
      expect(WebReportStore.instance.report!.simulatedCount, 0);
      await WebReportStore.instance.simulateAll(slots, 'P');
      expect(WebReportStore.instance.report!.simulatedCount, 3);
      await WebReportStore.instance.clearSimulation();
      expect(WebReportStore.instance.report!.simulatedCount, 0);
      expect(WebReportStore.instance.report!.stats[1], before);
    });

    test('days the report covers cannot be simulated', () async {
      await WebReportStore.instance.save(sampleReport());
      final r = WebReportStore.instance.report!;
      expect(r.canSimulate(r.lastRecordedDay!), isFalse);
    });

    test('clear removes the saved report', () async {
      await WebReportStore.instance.save(sampleReport());
      await WebReportStore.instance.clear();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('web_report_v1'), isNull);
      expect(WebReportStore.instance.hasReport, isFalse);
    });
  });

  group('WebReportImporter', () {
    /// An SVKM-style report: header block, then one row per lecture in the
    /// "<Sr> <Course> <Date> <Start> <End> <Status>" shape the parser anchors on.
    Future<Uint8List> svkmPdf() async {
      final doc = pw.Document();
      const rows = [
        ('Data Structures', 'Aug 3, 2026', '9:20:00 AM', 'P'),
        ('Data Structures', 'Aug 5, 2026', '9:20:00 AM', 'A'),
        ('Operating Systems', 'Aug 3, 2026', '10:20:00 AM', 'P'),
        ('Operating Systems', 'Aug 5, 2026', '10:20:00 AM', 'NU'),
      ];
      doc.addPage(
        pw.Page(
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Attendance Report HARDIK RATHOD Student Name'),
              pw.Text('Academic Year & Academic Session 2026-2027, Semester V'),
              pw.Text('Program Name Bachelor of Science (Computer Science)'),
              pw.Text('Attendance Report Duration : From 01.08.2026 to 06.08.2026'),
              for (final (i, r) in rows.indexed)
                pw.Text('${i + 1} ${r.$1} ${r.$2} ${r.$3} 11:00:00 AM ${r.$4}'),
            ],
          ),
        ),
      );
      return doc.save();
    }

    test('parses an SVKM report entirely on device', () async {
      final report = await WebReportImporter.parseLocally(
        fileName: 'report.pdf',
        bytes: await svkmPdf(),
        overallTarget: 80,
        subjectTarget: 65,
      );
      expect(report.source, 'local');
      expect(report.studentName, 'HARDIK RATHOD');
      expect(report.semester, '5');
      expect(report.overallTarget, 80);
      expect(report.subjects.map((s) => s.name),
          ['Data Structures', 'Operating Systems']);
      expect(report.subjects.every((s) => s.requiredPercent == 65), isTrue);
      expect(report.lectures, hasLength(4));
      // NU never counts toward attended/total.
      expect(report.stats[1], {'attended': 1, 'total': 2});
      expect(report.stats[2], {'attended': 1, 'total': 1});
    });

    test('a non-SVKM PDF asks for AI without signing anyone in', () async {
      final doc = pw.Document()
        ..addPage(pw.Page(build: (_) => pw.Text('Quarterly sales summary')));
      await expectLater(
        WebReportImporter.parseLocally(
          fileName: 'other.pdf',
          bytes: await doc.save(),
          overallTarget: 75,
          subjectTarget: 70,
        ),
        // No Firebase app in tests, so there is no current user: the AI path
        // is offered only to someone already signed in, never by creating one.
        throwsA(
          isA<WebImportNeedsAi>().having((e) => e.canUseAi, 'canUseAi', false),
        ),
      );
    });
  });

  group('web screens render', () {
    setUpAll(_loadFonts);
    late GoRouter router;

    Future<void> pumpAt(
      WidgetTester tester,
      String location, {
      Size size = const Size(1440, 1000),
      ThemeMode mode = ThemeMode.light,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Mirrors how AppRouter mounts the web routes, without pulling in the
      // mobile app (and its Firebase/Play plugins) through app_router.dart.
      router = GoRouter(
        initialLocation: location,
        routes: WebRoutes.routes,
        redirect: (context, state) =>
            WebRoutes.webRedirect(state.matchedLocation),
      );
      await tester.pumpWidget(
        MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: mode,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('gated pages send a visitor with no report home', (
      tester,
    ) async {
      await pumpAt(tester, '/web/dashboard');
      expect(find.byType(WebHomePage), findsOneWidget);
      await pumpAt(tester, '/web/upload');
      expect(find.byType(WebHomePage), findsOneWidget);
    });

    testWidgets('a subject row opens its lectures inline', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard');
      expect(find.textContaining('LECTURES'), findsNothing);
      // The ledger sits below "What stands out", past the fold at 1000px.
      // Centre it, clear of the sticky header.
      await Scrollable.ensureVisible(
        tester.element(find.text('Computer Networks').first),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Computer Networks').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('LECTURES'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('upload dialog opens from the header', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/profile');
      await tester.tap(find.text('New report'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('Drop your report here.'), findsOneWidget);
      expect(find.textContaining('Terms and Conditions'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('marking a lecture in the calendar updates the store', (
      tester,
    ) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/calendar');
      final before = WebReportStore.instance.report!.editedCount;
      await tester.tap(find.byTooltip('Mark present').first);
      await tester.pumpAndSettle();
      expect(WebReportStore.instance.report!.editedCount, before + 1);
      expect(find.textContaining('Edited (was'), findsOneWidget);
    });

    testWidgets('timetable: edit, add a lecture and save', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/timetable');
      expect(WebReportStore.instance.report!.hasCustomTimetable, isFalse);
      final before = WebReportStore.instance.report!.weeklySlots[DateTime.monday]!;

      await tester.tap(find.text('Edit timetable'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add lecture').first);
      await tester.pumpAndSettle();
      // Pinned: reachable without scrolling to the end of the week.
      await tester.tap(find.text('Save timetable'));
      await tester.pumpAndSettle();

      final r = WebReportStore.instance.report!;
      expect(r.hasCustomTimetable, isTrue);
      expect(r.weeklySlots[DateTime.monday], hasLength(before.length + 1));
      expect(find.text('Edit timetable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone: timetable save bar stays on screen', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/timetable', size: const Size(390, 844));
      await tester.tap(find.text('Edit timetable'));
      await tester.pumpAndSettle();
      final save = tester.getRect(find.text('Save timetable'));
      expect(save.bottom, lessThanOrEqualTo(844));
      expect(save.top, greaterThan(0));
      await tester.tap(find.text('Save timetable'));
      await tester.pumpAndSettle();
      expect(WebReportStore.instance.report!.hasCustomTimetable, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone: bottom tabs switch screens', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard', size: const Size(390, 844));
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      expect(find.byType(WebCalendarPage), findsOneWidget);
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.byType(WebProfilePage), findsOneWidget);
    });

    testWidgets('phone: tapping a day opens it in a sheet', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/calendar', size: const Size(390, 844));
      // The inline day panel is desktop-only; on a phone it lives in a sheet.
      expect(find.byType(BottomSheet), findsNothing);
      // 15 is always inside the visible month and never a spill-over day.
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      // The sheet must cover the phone tab bar, not open beneath it (it did
      // when it attached to the tab's own navigator).
      expect(find.text('Dashboard').hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone: top bar hides while scrolling down', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard', size: const Size(390, 844));
      double barTop() => tester
          .getTopLeft(find.byType(AnimatedSlide))
          .dy;
      Offset slide() =>
          tester.widget<AnimatedSlide>(find.byType(AnimatedSlide)).offset;
      expect(slide(), Offset.zero);
      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(slide(), const Offset(0, -1));
      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(slide(), Offset.zero);
      expect(barTop(), 0);
    });

    testWidgets('a future day offers a simulation that reaches the dashboard', (
      tester,
    ) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/calendar');
      // Next month always lies past the report, so every day there plans.
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      final now = DateTime.now();
      var monday = DateTime(now.year, now.month + 1, 1);
      while (monday.weekday != DateTime.monday) {
        monday = monday.add(const Duration(days: 1));
      }
      // Grid spill-over from the previous month is always >= 22, so the first
      // match for a day <= 7 is the in-month cell.
      await tester.tap(find.text('${monday.day}').first);
      await tester.pumpAndSettle();
      expect(find.text('SIMULATION'), findsOneWidget);
      await tester.tap(find.byTooltip('Simulate absent').first);
      await tester.pumpAndSettle();
      expect(WebReportStore.instance.report!.simulatedCount, 1);
      expect(tester.takeException(), isNull);

      router.go('/web/dashboard');
      await tester.pumpAndSettle();
      expect(find.textContaining('Simulation on.'), findsOneWidget);
      await tester.tap(find.text('Clear simulation'));
      await tester.pumpAndSettle();
      expect(WebReportStore.instance.report!.simulatedCount, 0);
      expect(find.textContaining('Simulation on.'), findsNothing);
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final size in const [Size(1440, 1000), Size(390, 844)]) {
        final tag = '${mode.name}_${size.width.toInt()}';

        testWidgets('home $tag', (tester) async {

          await pumpAt(tester, '/web/home', size: size, mode: mode);
          expect(find.byType(WebHomePage), findsOneWidget);
          expect(tester.takeException(), isNull);
        });

        testWidgets('dashboard, calendar, profile $tag', (tester) async {
          await WebReportStore.instance.save(sampleReport());
          await pumpAt(tester, '/web/dashboard', size: size, mode: mode);
          expect(find.byType(WebDashboardPage), findsOneWidget);
          expect(tester.takeException(), isNull);

          router.go('/web/calendar');
          await tester.pumpAndSettle();
          expect(find.byType(WebCalendarPage), findsOneWidget);
          expect(tester.takeException(), isNull);

          router.go('/web/timetable');
          await tester.pumpAndSettle();
          expect(find.byType(WebTimetablePage), findsOneWidget);
          expect(tester.takeException(), isNull);

          router.go('/web/profile');
          await tester.pumpAndSettle();
          expect(find.byType(WebProfilePage), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
