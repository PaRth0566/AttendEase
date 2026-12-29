// The browser flow keeps its report in localStorage (via shared_preferences)
// and never touches Firebase. These pin down the store's round-trip, that
// calendar edits flow into the dashboard numbers, and the router's web guard.
import 'dart:convert';
import 'dart:io';

import 'package:attend_ease/models/subject.dart';
import 'package:attend_ease/router/web_routes.dart';
import 'package:attend_ease/screens/web/web_account_navigation.dart';
import 'package:attend_ease/screens/web/web_app_shell.dart'
    show WebPageScaffold, WebSwipeTabs;
import 'package:attend_ease/screens/web/web_calendar_page.dart';
import 'package:attend_ease/screens/web/web_dashboard_page.dart';
import 'package:attend_ease/screens/web/web_day_planner.dart';
import 'package:attend_ease/screens/web/web_faq_page.dart';
import 'package:attend_ease/screens/web/web_glass_optics.dart';
import 'package:attend_ease/screens/web/web_home_demo.dart'
    show WebSamplePlanner;
import 'package:attend_ease/screens/web/web_home_page.dart';
import 'package:attend_ease/screens/web/web_lecture_budget.dart';
import 'package:attend_ease/screens/web/web_links.dart';
import 'package:attend_ease/screens/web/web_profile_page.dart';
import 'package:attend_ease/screens/web/web_projection.dart' show WebProjection, WebProjectionChart;
import 'package:attend_ease/screens/web/web_pull_to_refresh.dart';
import 'package:attend_ease/screens/web/web_share.dart';
import 'package:attend_ease/screens/web/web_terms_page.dart';
import 'package:attend_ease/screens/web/web_timetable_page.dart';
import 'package:attend_ease/screens/web/web_ui.dart'
    show WebControlGrid, WebPalette, WebThemeToggle, WebWordmark, kDisplay, marginLectures;
import 'package:attend_ease/services/web_report_importer.dart';
import 'package:attend_ease/services/web_report_store.dart';
import 'package:attend_ease/services/auth_service.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/theme_provider.dart';
import 'package:attend_ease/utils/attendance_absence.dart';
import 'package:attend_ease/widgets/attendance_absence_controls.dart';
import 'package:attend_ease/screens/web/website_theme.dart';
import 'package:attend_ease/widgets/day_picker.dart';
import 'package:attend_ease/widgets/month_calendar.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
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
  final webFontLoader = FontLoader(kDisplay);
  for (final f in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    final bytes = File('assets/fonts/PlusJakartaSans-$f.ttf').readAsBytesSync();
    webFontLoader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await webFontLoader.load();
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

  test('web startup restores the account route or the local website', () async {
    String? accountRoute(String path, {required bool signedIn}) =>
        WebRoutes.accountRedirect(path, signedIn: signedIn);

    expect(accountRoute('/', signedIn: false), WebRoutes.home);
    expect(accountRoute('/', signedIn: true), WebRoutes.accountDashboard);
    expect(accountRoute('/login', signedIn: false), isNull);
    expect(accountRoute('/login', signedIn: true), WebRoutes.accountDashboard);

    await WebReportStore.instance.save(sampleReport());
    expect(accountRoute('/', signedIn: true), WebRoutes.accountDashboard);
    expect(accountRoute('/', signedIn: false), WebRoutes.dashboard);
    expect(accountRoute('/app/profile', signedIn: false), WebRoutes.dashboard);
    expect(accountRoute('/setup', signedIn: false), WebRoutes.dashboard);
    expect(WebRoutes.webRedirect('/web'), WebRoutes.dashboard);
  });

  test('WhatsApp uses the public links and the right device endpoint', () {
    for (final platform in TargetPlatform.values) {
      final url = attendEaseWhatsAppLink(platform);
      final mobile =
          platform == TargetPlatform.android || platform == TargetPlatform.iOS;
      expect(url.host, mobile ? 'wa.me' : 'web.whatsapp.com');
      expect(url.path, mobile ? '/' : '/send');
      expect(url.queryParameters.keys, ['text']);
      final message = url.queryParameters['text']!;
      final lines = message.split('\n');
      expect(lines.first, contains('Can I bunk this lecture'));
      expect(lines.skip(1).take(2), [
        'Website: $kWebUrl',
        'Android app on Google Play: $kPlayUrl',
      ]);
      expect(message, contains('SVKM junior and degree college'));
      expect(message, contains('Upload your SAP attendance PDF'));
      expect(message, contains('Smart Bunk Planner'));
      expect(message, contains('optional SAP auto-sync'));
    }
  });

  for (final reduceMotion in [false, true]) {
    testWidgets('web theme toggles change the whole page in one frame (reduced motion: $reduceMotion)', (tester) async {
      themeProvider.initializeTheme('light');
      final router = GoRouter(
        initialLocation: '/web',
        routes: [
          GoRoute(
            path: '/web',
            builder: (_, _) => const Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: WebThemeToggle(),
                ),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      addTearDown(() => themeProvider.initializeTheme(null));
      await tester.pumpWidget(
        AnimatedBuilder(
          animation: themeProvider,
          builder: (context, _) => MaterialApp.router(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: themeProvider.themeMode,
            themeAnimationDuration: Duration.zero,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
              child: WebsiteTheme(router: router, child: child!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byType(WebThemeToggle);
      final light = const WebPalette(Brightness.light).paper;
      final dark = const WebPalette(Brightness.dark).paper;
      Color paper() => WebPalette.of(tester.element(toggle)).paper;

      expect(paper(), light);
      for (var cycle = 0; cycle < 4; cycle++) {
        await tester.tap(toggle);
        await tester.pump();
        expect(themeProvider.themeMode, ThemeMode.dark);
        expect(paper(), dark);
        // Buttons included: easing on their own, they flashed.
        expect(
          Theme.of(tester.element(toggle)).textButtonTheme.style?.animationDuration,
          Duration.zero,
        );
        await tester.tap(toggle);
        await tester.pump();
        expect(themeProvider.themeMode, ThemeMode.light);
        expect(paper(), light);
        await tester.pumpAndSettle();
        expect(paper(), light);
      }
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(paper(), dark);
      expect(find.byIcon(Icons.light_mode_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test('day planner replaces simulations on its date and keeps earlier ones', () {
    const monday = '2026-11-30';
    final report = sampleReport().copyWith(
      customTimetable: const {
        DateTime.monday: [TimetableSlot(1, '9:20:00 AM'), TimetableSlot(2, '10:20:00 AM')],
      },
      lectures: const [
        WebLecture(date: '2026-11-23', subjectId: 1, time: '', status: 'P'),
        WebLecture(date: '2026-11-24', subjectId: 1, time: '', status: 'P'),
        WebLecture(date: '2026-11-25', subjectId: 1, time: '', status: 'A'),
        WebLecture(date: '2026-11-26', subjectId: 2, time: '', status: 'NU'),
        WebLecture(date: '2026-11-27', subjectId: 1, time: '', status: 'P', simulated: true),
        WebLecture(date: monday, subjectId: 1, time: '9:20:00 AM', status: 'P', simulated: true),
        WebLecture(date: '2026-12-01', subjectId: 1, time: '', status: 'P', simulated: true),
      ],
    );
    final day = DateTime.parse(monday);
    final first = report.expectedOn(day).first;
    final plan = evaluateDayPlan(report, day, {first.key});
    expect(plan.missed, 1);
    expect(plan.overall.attended, 4);
    expect(plan.overall.total, 6);
    expect(plan.subjects.first.label, 'Data Structures');
    expect(marginLectures(3, 5, 75), -3);
    expect(evaluateDayPlan(report, day, {}).overall.attended, 5);
    expect(report.stats[1], {'attended': 5, 'total': 6});
  });

  test(
    'saving an inclusive date range replaces only selected Calendar days',
    () async {
      final now = DateTime.now();
      final first = DateTime(now.year, now.month, now.day + 1);
      final last = DateTime(now.year, now.month, now.day + 2);
      final other = DateTime(now.year, now.month, now.day + 3);
      final days = DateFormat('yyyy-MM-dd');
      final report = sampleReport().copyWith(
        termEnd: days.format(other),
        customTimetable: {
          for (final day in [first, last, other])
            day.weekday: const [TimetableSlot(1, '9:20:00 AM')],
        },
        lectures: [
          WebLecture(
            date: days.format(now),
            subjectId: 1,
            time: '',
            status: 'P',
          ),
          for (final day in [first, other])
            WebLecture(
              date: days.format(day),
              subjectId: 1,
              time: '9:20:00 AM',
              status: 'P',
              simulated: true,
            ),
        ],
      );
      final store = WebReportStore.instance;
      await store.save(report);
      final plan = AbsencePlan.range(first, last);
      expect(
        await store.saveAbsencePlan(plan, uploadedAt: report.uploadedAt),
        isTrue,
      );
      expect(
        await store.saveAbsencePlan(plan, uploadedAt: report.uploadedAt),
        isTrue,
      );
      await store.load();
      final marks = {
        for (final lecture in store.report!.lectures)
          lecture.baseDate: lecture.status,
      };
      expect(marks, {
        days.format(now): 'P',
        days.format(first): 'A',
        days.format(last): 'A',
        days.format(other): 'P',
      });
      expect(store.report!.simulatedCount, 3);
    },
  );

  test('existing and newly selected light/dark modes survive reload', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('webAppearance', 'clay');
    await prefs.setString('themeMode', 'dark');
    final provider = ThemeProvider();
    addTearDown(provider.dispose);
    provider.initializeTheme(prefs.getString('themeMode'));
    expect(provider.themeMode, ThemeMode.dark);
    await provider.setThemeMode(ThemeMode.light);
    final restored = ThemeProvider();
    addTearDown(restored.dispose);
    restored.initializeTheme(prefs.getString('themeMode'));
    expect(restored.themeMode, ThemeMode.light);
  });

  group('WebReportStore', () {
    test('persists to local storage and restores', () async {
      final store = WebReportStore.instance;
      final report = sampleReport();
      expect(await store.save(report), isTrue);
      final edited = report.lectures.firstWhere((l) => l.status == 'P');
      await store.setLectureStatus(edited, 'A');
      await store.setOverallTarget(80);
      await store.setSubjectTarget(1, 72);
      final monday = _nextWeekday(DateTime.monday);
      final termEnd = monday.add(const Duration(days: 21));
      await store.setTermEnd(termEnd);
      await store.setTimetable(const {
        DateTime.monday: [TimetableSlot(1, '9:00 AM'), TimetableSlot(2, '10:00 AM')],
      });
      final slots = store.report!.expectedOn(monday);
      await store.simulate(slots.first, 'P');
      final nextWeek = store.report!.expectedOn(termEnd);
      await store.simulate(nextWeek.first, 'P');
      expect(await store.saveDayPlan(monday, {slots.first.key}), isTrue);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('web_report_v1');
      expect(raw, isNotNull);
      expect(jsonDecode(raw!)['studentName'], 'AARAV MEHUL SHAH');

      await store.load();
      final r = store.report!;
      expect(r.subjects, hasLength(5));
      expect(r.lectures, hasLength(report.lectures.length + 3));
      expect(r.lectures.singleWhere((l) => l.key == edited.key).isEdited, isTrue);
      expect(r.overallTarget, 80);
      expect(r.subjects.first.requiredPercent, 72);
      expect(r.termEndDay, termEnd);
      expect(r.expectedOn(monday).map((l) => l.key), slots.map((l) => l.key));
      expect(r.lectures.singleWhere((l) => l.key == slots[0].key).status, 'A');
      expect(r.lectures.singleWhere((l) => l.key == slots[1].key).status, 'P');
      expect(r.lectures.singleWhere((l) => l.key == nextWeek.first.key).status, 'P');
    });

    test('stats count only P and A, and follow calendar edits', () async {
      final report = sampleReport();
      await WebReportStore.instance.save(report);
      final nu = report.lectures.firstWhere((l) => l.status == 'NU');
      final subjectId = nu.subjectId;
      final before = WebReportStore.instance.report!.stats[subjectId]!;
      await WebReportStore.instance.setLectureStatus(nu, 'P');
      final after = WebReportStore.instance.report!.stats[subjectId]!;
      expect(after['total'], before['total']! + 1);
      expect(after['attended'], before['attended']! + 1);
      expect(WebReportStore.instance.report!.editedCount, 1);

      await WebReportStore.instance.revertAllEdits();
      expect(WebReportStore.instance.report!.stats[subjectId], before);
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
    Future<Uint8List> svkmPdf({String period = 'Semester V'}) async {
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
              pw.Text('Academic Year & Academic Session 2026-2027, $period'),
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

    test('retains the year label from a Junior College report', () async {
      final report = await WebReportImporter.parseLocally(
        fileName: 'attendance.pdf',
        bytes: await svkmPdf(period: 'FYJC'),
        overallTarget: 75,
        subjectTarget: 75,
      );
      expect(report.isJunior, isTrue);
      expect(report.periodLabel, 'FYJC');
    });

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
      expect(report.periodLabel, 'Semester 5');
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
      RefreshCallback? onRefresh,
      double bottomInset = 0,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(bottom: bottomInset);
      addTearDown(tester.view.reset);
      // Mirrors how AppRouter mounts the web routes, without pulling in the
      // mobile app (and its Firebase/Play plugins) through app_router.dart.
      router = GoRouter(
        initialLocation: location,
        routes: [
          ...WebRoutes.routes,
          GoRoute(
            path: '/login',
            builder: (_, _) => Scaffold(appBar: AppBar(actions: const [WebsiteButton()])),
          ),
          GoRoute(
            path: WebRoutes.accountDashboard,
            builder: (_, _) => Scaffold(appBar: AppBar(actions: const [WebsiteButton()])),
          ),
        ],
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
          builder: (context, child) =>
              WebPullToRefresh(onRefresh: onRefresh, child: child!),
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

    testWidgets('the report header opens login and can return to the saved report', (
      tester,
    ) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, WebRoutes.dashboard, size: const Size(320, 700));

      await tester.tap(find.widgetWithText(TextButton, 'Log in'));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/login');

      await tester.tap(find.widgetWithText(TextButton, 'Back to website'));
      await tester.pumpAndSettle();
      expect(find.byType(WebDashboardPage), findsOneWidget);
      expect(WebReportStore.instance.hasReport, isTrue);
    });

    testWidgets('the account switch opens the website with or without a report', (
      tester,
    ) async {
      await pumpAt(tester, WebRoutes.accountDashboard);
      final switchButton = find.widgetWithText(TextButton, 'Back to website');
      await tester.tap(switchButton);
      await tester.pumpAndSettle();
      expect(find.byType(WebHomePage), findsOneWidget);

      final store = WebReportStore.instance;
      await store.save(sampleReport());
      await store.setOverallTarget(83);
      router.go(WebRoutes.accountDashboard);
      await tester.pumpAndSettle();
      await tester.tap(switchButton);
      await tester.pumpAndSettle();
      expect(find.byType(WebDashboardPage), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      await AuthService.clearAccountPreferences(prefs, preserveBrowserPreferences: true);
      await prefs.reload();
      await store.load();
      await tester.pumpAndSettle();
      expect(find.textContaining('83% overall target'), findsOneWidget);
    });

    testWidgets('pulling down refreshes every phone web page', (tester) async {
      var refreshes = 0;
      const viewport = Size(390, 780);
      await pumpAt(
        tester,
        '/web/home',
        size: viewport,
        onRefresh: () async { refreshes++; },
      );
      Future<void> pull() async {
        await tester.dragFrom(const Offset(180, 170), const Offset(0, 500));
        await tester.pumpAndSettle();
      }

      await pull();
      expect(refreshes, 1);
      await tester.dragFrom(const Offset(180, 620), const Offset(0, -460));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(180, 310), const Offset(0, 170));
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      await WebReportStore.instance.save(sampleReport());
      final report = WebReportStore.instance.report;
      for (final (index, route) in const [
        '/web/dashboard', '/web/calendar', '/web/timetable', '/web/profile',
        '/web/faq', '/web/terms',
      ].indexed) {
        router.go(route);
        await tester.pumpAndSettle();
        await pull();
        expect(refreshes, index + 2, reason: route);
        expect(router.routeInformationProvider.value.uri.path, route);
        expect(WebReportStore.instance.report, same(report));
      }
    });

    testWidgets('sample timetable updates without creating a report', (tester) async {
      await pumpAt(tester, '/web/home', size: const Size(320, 700));
      expect(find.text('Dashboard preview', skipOffstage: false), findsNothing);
      await tester.scrollUntilVisible(
        find.text('82.8%'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('82.8%'), findsOneWidget);
      expect(
        find.text('Computer Networks drops to 71.4%, below its 75% target.'),
        findsOneWidget,
      );
      final networks = find.text('Computer Networks');
      // Clear of the bar floating over the top of the page.
      Scrollable.ensureVisible(tester.element(networks), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(networks);
      await tester.pumpAndSettle();
      expect(find.text('84.5%'), findsOneWidget);
      expect(find.text('All three subjects meet their 75% target.'), findsOneWidget);
      expect(WebReportStore.instance.hasReport, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a subject row opens its lectures inline', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard');
      expect(find.textContaining('LECTURES'), findsNothing);
      final row = find.descendant(
        of: find.byKey(const ValueKey('web_subject_ledger')),
        matching: find.text('Computer Networks'),
      );
      await Scrollable.ensureVisible(
        tester.element(row),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(row);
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
      await WebReportStore.instance.save(sampleReport().copyWith(
        customTimetable: const {DateTime.monday: [TimetableSlot(1, '9:20:00 AM')]},
      ));
      await pumpAt(tester, '/web/timetable', size: const Size(390, 844));
      await tester.tap(find.text('Edit timetable'));
      await tester.pumpAndSettle();
      final save = tester.getRect(find.text('Save timetable'));
      final dock = tester.getRect(
        find.byKey(const ValueKey('web-phone-nav-dock')),
      );
      expect(save.bottom, lessThanOrEqualTo(dock.top));
      expect(save.top, greaterThan(0));
      await tester.tap(find.text('Save timetable'));
      await tester.pumpAndSettle();
      expect(WebReportStore.instance.report!.hasCustomTimetable, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the missed-lecture options fit at every window width', (
      tester,
    ) async {
      await WebReportStore.instance.save(sampleReport());
      for (var width = 320.0; width <= 680; width += 12) {
        await pumpAt(tester, '/web/dashboard', size: Size(width, 844));
        for (final option in [
          'Miss a number',
          'Specific dates',
          'Date range',
          'Skip slots or days',
        ]) {
          // The day planner has buttons with some of the same names.
          final button = find.descendant(
            of: find.byType(WebProjection),
            matching: find.text(option),
          );
          // Centred, clear of the bars over the top and bottom of the page.
          Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$option at $width');
        }
      }
    });

    testWidgets('phone: bottom tabs switch screens', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      const size = Size(480, 844);
      await pumpAt(tester, '/web/dashboard', size: size, bottomInset: 24);
      final dock = find.byKey(const ValueKey('web-phone-nav-dock'));
      final capsule = tester.widget<Material>(dock);
      expect(capsule.shape, isA<StadiumBorder>());
      final bounds = tester.getRect(dock);
      expect(
        find.ancestor(
          of: dock,
          matching: find.byWidgetPredicate(
            (widget) => widget is ColoredBox && identical(widget.child, capsule),
          ),
        ),
        findsNothing,
      );
      expect(bounds.width, closeTo(420.0, 0.01));
      expect(bounds.center.dx, closeTo(size.width / 2, 0.01));
      // Floats clear of the edge, so its rim and shadow show all round.
      expect(bounds.bottom, size.height - 10);
      expect(
        tester.getRect(find.byType(WebPageScaffold)).bottom,
        size.height,
      );
      final dashboardTab = find.byKey(const ValueKey('Dashboard'));
      expect(tester.getRect(dashboardTab).bottom, lessThan(bounds.bottom));
      // The dock and the top bar are the only panes that blur.
      expect(find.byType(GlassBackdropFilter), findsNWidgets(2));
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      expect(find.byType(WebCalendarPage), findsOneWidget);
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.byType(WebProfilePage), findsOneWidget);
    });

    for (final (mode, width, inset) in [
      (ThemeMode.light, 320.0, 0.0),
      (ThemeMode.dark, 640.0, 24.0),
    ]) {
      testWidgets('phone: only the visible dock blocks the page ($mode)', (
        tester,
      ) async {
        await WebReportStore.instance.save(sampleReport());
        const height = 844.0;
        await pumpAt(
          tester,
          '/web/dashboard',
          size: Size(width, height),
          mode: mode,
          bottomInset: inset,
        );
        final dock = find.byKey(const ValueKey('web-phone-nav-dock'));
        final bounds = tester.getRect(dock);
        final page = tester.renderObject(find.byType(WebPageScaffold));
        bool hitsPage(Offset point) =>
            tester.hitTestOnBinding(point).path.any((entry) {
              final target = entry.target;
              if (target is! RenderObject) return false;
              RenderObject? ancestor = target;
              while (ancestor != null) {
                if (identical(ancestor, page)) return true;
                ancestor = ancestor.parent;
              }
              return false;
            });

        expect(bounds.width, closeTo((width - 24).clamp(0, 420), 0.01));
        expect(bounds.bottom, height - 10);
        expect(bounds.height, 60);
        expect(hitsPage(bounds.topCenter - const Offset(0, 1)), isTrue);
        expect(hitsPage(bounds.centerLeft - const Offset(1, 0)), isTrue);
        expect(hitsPage(bounds.centerRight + const Offset(1, 0)), isTrue);
        expect(hitsPage(bounds.bottomLeft + const Offset(1, -1)), isTrue);
        expect(hitsPage(bounds.center), isFalse);
        expect(hitsPage(bounds.topCenter + const Offset(0, 1)), isFalse);
      });
    }

    testWidgets('phone: seven planner days fit in one row at 320 px', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard', size: const Size(320, 700));
      final strip = find.byKey(const ValueKey('web-week-strip'));
      final row = tester.widget<Table>(strip).children.single.children;
      expect(row, hasLength(7));
      final cells = row.map((cell) => tester.getRect(find.byWidget(cell))).toList();
      expect(cells.map((cell) => cell.top).toSet(), hasLength(1));
      expect(cells.first.left, closeTo(tester.getRect(strip).left, 0.5));
      expect(cells.last.right, closeTo(tester.getRect(strip).right, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the mouse wheel glides and adds up its notches', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard');
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      Future<void> notch(double by) => tester.sendEventToBinding(
        PointerScrollEvent(
          position: const Offset(700, 500),
          scrollDelta: Offset(0, by),
        ),
      );
      await notch(100);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      expect(page.pixels, inExclusiveRange(0, 60));
      await notch(100);
      var last = page.pixels;
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(page.pixels, greaterThan(last - 0.01));
        last = page.pixels;
      }
      await tester.pumpAndSettle();
      expect(page.pixels, closeTo(200, 1));
      // Fine movement from a trackpad goes straight through.
      await notch(-12);
      expect(page.pixels, closeTo(188, 1));
      await tester.pumpAndSettle();
    });

    testWidgets('the other tabs are made ready while the first is read', (
      tester,
    ) async {
      WebSwipeTabs.warmUp = true;
      addTearDown(() => WebSwipeTabs.warmUp = false);
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard');
      final calendar = find.byType(WebCalendarPage, skipOffstage: false);
      final timetable = find.byType(WebTimetablePage, skipOffstage: false);
      expect(calendar, findsNothing);
      await tester.pump(const Duration(milliseconds: 1500));
      expect(calendar, findsOneWidget);
      expect(timetable, findsNothing, reason: 'one page at a time');
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(timetable, findsOneWidget);
      expect(find.byType(WebDashboardPage), findsOneWidget);
      expect(find.byType(WebCalendarPage), findsNothing);
    });

    testWidgets('changing tab eases the new page in', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard');
      final rest = tester.getTopLeft(find.byType(WebPageScaffold)).dx;
      router.go('/web/calendar');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final page = find.descendant(
        of: find.byType(WebCalendarPage),
        matching: find.byType(WebPageScaffold),
      );
      expect(tester.getTopLeft(page).dx, greaterThan(rest));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(page).dx, rest);
    });

    testWidgets('phone: horizontal swipes follow the order of the tabs', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/dashboard', size: const Size(390, 844));

      final calendar = find.byType(WebCalendarPage);
      expect(find.byType(WebCalendarPage, skipOffstage: false), findsNothing);
      await tester.dragFrom(const Offset(308, 135), const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(calendar, findsOneWidget);
      await tester.tap(find.text('Dashboard'));
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(const Offset(308, 135));
      await gesture.moveBy(const Offset(-48, 0));
      await tester.pump();
      expect(calendar, findsOneWidget);
      expect(tester.getTopLeft(calendar).dx, closeTo(342, 1));
      expect(router.routeInformationProvider.value.uri.path, '/web/dashboard');
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(calendar, findsNothing);

      Future<void> swipe(bool left) async {
        await tester.dragFrom(
          Offset(left ? 308 : 82, 135),
          Offset(left ? -220 : 220, 0),
        );
        await tester.pumpAndSettle();
      }

      await swipe(false);
      expect(find.byType(WebDashboardPage), findsOneWidget);
      await swipe(true);
      expect(find.byType(WebCalendarPage), findsOneWidget);
      await swipe(true);
      expect(find.byType(WebTimetablePage), findsOneWidget);
      await swipe(true);
      expect(find.byType(WebProfilePage), findsOneWidget);
      await swipe(true);
      expect(find.byType(WebProfilePage), findsOneWidget);
      await swipe(false);
      expect(find.byType(WebTimetablePage), findsOneWidget);
      await swipe(false);
      expect(find.byType(WebCalendarPage), findsOneWidget);
      await swipe(false);
      expect(find.byType(WebDashboardPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone: timetable can focus on one day of the week', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/timetable', size: const Size(320, 844));
      final allDays = find.widgetWithText(ChoiceChip, 'All days');
      final monday = find.widgetWithText(ChoiceChip, 'Mon');
      final tuesday = find.widgetWithText(ChoiceChip, 'Tue');
      final thursday = find.widgetWithText(ChoiceChip, 'Thu');
      expect(tester.getTopLeft(monday).dy, tester.getTopLeft(tuesday).dy);
      expect(tester.getTopLeft(monday).dx, tester.getTopLeft(thursday).dx);
      expect(tester.getSize(monday), tester.getSize(thursday));
      expect(
        tester.getRect(allDays).bottom,
        lessThan(tester.getRect(monday).top),
      );
      await tester.tap(monday);
      await tester.pumpAndSettle();
      expect(find.text('Monday'), findsOneWidget);
      expect(find.text('Tuesday'), findsNothing);
      await tester.tap(allDays);
      await tester.pumpAndSettle();
      expect(find.text('Tuesday'), findsOneWidget);
    });

    testWidgets('phone: day planner and projection controls fit at 320px', (tester) async {
      await WebReportStore.instance.save(sampleReport().copyWith(
        customTimetable: {
          for (var day = DateTime.monday; day <= DateTime.sunday; day++)
            day: const [TimetableSlot(1, '9:20:00 AM'), TimetableSlot(2, '10:20:00 AM')],
        },
      ));
      await pumpAt(tester, '/web/dashboard', size: const Size(320, 700));
      final planner = find.byType(WebDayPlanner);
      Rect chipFace(Finder chip) => tester.getRect(
        find.descendant(of: chip, matching: find.byType(Material)).first,
      );
      List<Rect> plannerModes() => [
        for (final label in ['One day', 'Specific dates', 'Date range'])
          chipFace(find.descendant(
            of: planner,
            matching: find.widgetWithText(
              ChoiceChip,
              tester.view.physicalSize.width == 320
                  ? label.replaceFirst(' ', '\n')
                  : label,
            ),
          )),
      ];
      void expectCompactPlannerRow() {
        final modes = plannerModes();
        expect(modes.map((rect) => rect.top), everyElement(modes.first.top));
        expect(modes.last.right, lessThanOrEqualTo(tester.getRect(planner).right - 15));
        expect(modes.map((rect) => rect.size), everyElement(modes.first.size));
      }
      expectCompactPlannerRow();
      for (final label in ['One\nday', 'Specific\ndates', 'Date\nrange']) {
        // The chip's default text style can silently drop the second line.
        expect(tester.getSize(find.text(label)).height, greaterThan(24));
      }
      final segments = [
        for (final label in ['Skip slots or days', 'Miss a number', 'Specific dates', 'Date range'])
          tester.getRect(find.ancestor(
            of: find.descendant(of: find.byType(WebProjection), matching: find.text(label)),
            matching: find.byType(InkWell),
          ).first),
      ];
      expect(segments.map((rect) => rect.top), everyElement(segments.first.top));
      expect(segments.last.right, lessThan(320));
      final dateGrid = find.descendant(
        of: find.byType(WebDayPlanner),
        matching: find.byType(WebControlGrid),
      ).last;
      final dates = find.descendant(
        of: dateGrid,
        matching: find.byType(ChoiceChip),
      );
      void expectMatchingPlannerRows() {
        final modes = plannerModes();
        for (final (index, mode) in modes.indexed) {
          final date = chipFace(dates.at(index));
          expect(mode.left, closeTo(date.left, 0.01));
          expect(mode.width, closeTo(date.width, 0.01));
          expect(mode.height, closeTo(date.height, 0.01));
          expect(date.top - mode.bottom, closeTo(8, 0.01));
        }
      }
      expect(dates, findsNWidgets(4));
      final firstDate = tester.getRect(dates.at(0));
      expect(tester.getRect(dates.at(1)).top, firstDate.top);
      expect(tester.getRect(dates.at(2)).left, firstDate.left);
      expect(tester.getSize(dates.at(3)), firstDate.size);
      final picker = find.widgetWithText(OutlinedButton, 'Pick a date');
      expect(tester.getSize(picker), firstDate.size);
      expect(
        tester.getRect(picker).top,
        greaterThan(tester.getRect(dates.at(3)).bottom),
      );
      final time = find.widgetWithText(ChoiceChip, '10:20 AM');
      final skipDays = find.text('Skip days');
      expect(tester.getRect(skipDays).top, greaterThan(tester.getRect(time).bottom));
      final missAll = find.descendant(of: find.byType(WebDayPlanner), matching: find.text('Miss all'));
      await Scrollable.ensureVisible(tester.element(missAll), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(missAll);
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 lectures missed'), findsOneWidget);
      expect(WebReportStore.instance.report!.simulatedCount, 0);
      final save = find.text('Save to Calendar');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(WebReportStore.instance.report!.simulatedCount, 2);
      final missNumber = find.text('Miss a number');
      await Scrollable.ensureVisible(tester.element(missNumber), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(missNumber);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(565, 700);
      await tester.pumpAndSettle();
      expectMatchingPlannerRows();

      tester.view.physicalSize = const Size(1440, 1000);
      await tester.pumpAndSettle();
      expectCompactPlannerRow();
      expectMatchingPlannerRows();
      final lastDate = tester.getRect(dates.at(3));
      expect(plannerModes().map((rect) => rect.size), everyElement(lastDate.size));
      expect(tester.getSize(picker), lastDate.size);
      expect(tester.getRect(picker).top, lastDate.top);
      expect(tester.getRect(picker).left - lastDate.right, 8);
      await Scrollable.ensureVisible(tester.element(picker), alignment: 0.5);
      await tester.pumpAndSettle();
      final pickerRect = tester.getRect(picker);
      final blankSpace = Offset(pickerRect.right + 30, pickerRect.center.dy);
      final plannerRect = tester.getRect(planner);
      expect(plannerRect.contains(blankSpace), isTrue);
      await tester.tapAt(blankSpace);
      await tester.pumpAndSettle();
      expect(tester.getRect(planner), plannerRect);
      expect(tester.getRect(picker), pickerRect);
      expect(find.byType(DayPickerDialog), findsNothing);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.byType(DayPickerDialog), findsOneWidget);
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byType(DayPickerDialog), findsNothing);
      expect(tester.getRect(planner), plannerRect);
      expect(tester.getRect(picker), pickerRect);
    });

    testWidgets(
      'phone: a multi-day plan previews and saves both range endpoints',
      (tester) async {
        final now = DateTime.now();
        final first = DateTime(now.year, now.month, now.day + 1);
        final last = DateTime(now.year, now.month, now.day + 2);
        final end = DateTime(now.year, now.month, now.day + 5);
        await WebReportStore.instance.save(
          sampleReport().copyWith(
            termEnd: DateFormat('yyyy-MM-dd').format(end),
            customTimetable: {
              for (final day in [first, last])
                day.weekday: const [TimetableSlot(1, '9:20:00 AM')],
            },
          ),
        );
        await pumpAt(tester, '/web/dashboard', size: const Size(320, 700));
        Finder inPlanner(Finder matching) =>
            find.descendant(of: find.byType(WebDayPlanner), matching: matching);
        Future<void> tapPlanner(Finder target) async {
          await Scrollable.ensureVisible(
            tester.element(target),
            alignment: 0.4,
          );
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await tapPlanner(inPlanner(find.text('Date\nrange')));
        expect(
          inPlanner(find.textContaining('Both dates are included.')),
          findsOneWidget,
        );
        await tapPlanner(inPlanner(find.text('Pick a date range')));
        final dialog = find.byType(AbsenceCalendarDialog);
        final calendar = find.byType(MonthCalendar);
        Finder day(DateTime date) => find.descendant(of: calendar, matching: find.text('${date.day}'));
        await tester.tap(day(first));
        await tester.pumpAndSettle();
        if (first.month != last.month) {
          await tester.tap(find.byTooltip('Next month'));
          await tester.pumpAndSettle();
        }
        await tester.tap(day(last));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply range'));
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(
          inPlanner(
            find.textContaining('miss 2 classes on 2 school days'),
          ),
          findsOneWidget,
        );
        expect(WebReportStore.instance.report!.simulatedCount, 0);
        await tapPlanner(inPlanner(find.text('Save to Calendar')));
        expect(WebReportStore.instance.report!.simulatedCount, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a returning browser opens the saved dashboard directly', (tester) async {
      final store = WebReportStore.instance;
      await store.save(sampleReport());
      await store.setOverallTarget(83);
      await store.load();
      await pumpAt(tester, '/web/home', size: const Size(390, 844));
      expect(find.byType(WebDashboardPage), findsOneWidget);
      expect(find.textContaining('83% overall target'), findsOneWidget);

      router.go('/web/upload');
      await tester.pumpAndSettle();
      expect(find.byType(WebDashboardPage), findsOneWidget);
    });

    for (final size in const [Size(1440, 1000), Size(390, 844)]) {
      testWidgets('the wordmark opens the dashboard at ${size.width}px', (tester) async {
        await WebReportStore.instance.save(sampleReport());
        await pumpAt(tester, '/web/profile', size: size);
        await tester.tap(find.byType(WebWordmark));
        await tester.pumpAndSettle();
        expect(find.byType(WebDashboardPage), findsOneWidget);
        expect(find.byType(WebHomePage), findsNothing);
      });
    }

    testWidgets('clearing the report returns to the landing page', (tester) async {
      await WebReportStore.instance.save(sampleReport());
      await pumpAt(tester, '/web/profile', size: const Size(390, 844));
      await WebReportStore.instance.clear();
      await tester.pumpAndSettle();
      expect(find.byType(WebHomePage), findsOneWidget);
      expect(find.text('Import attendance PDF'), findsOneWidget);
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
      final topBarSlide = find.ancestor(
        of: find.byType(WebThemeToggle),
        matching: find.byType(AnimatedSlide),
      );
      Offset slide() => tester.widget<AnimatedSlide>(topBarSlide).offset;
      expect(slide(), Offset.zero);
      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -400));
      await tester.pumpAndSettle();
      // Past its own height, so its shadow leaves the screen as well.
      expect(slide().dy, lessThan(-1));
      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(slide(), Offset.zero);
      expect(tester.getTopLeft(topBarSlide).dy, 0);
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

    final headerLogo = find.descendant(
      of: find.byType(WebWordmark),
      matching: find.byWidgetPredicate((widget) {
        if (widget is! Image) return false;
        final image = widget.image;
        return image is AssetImage &&
            image.assetName == 'assets/icon/app_icon_small.png';
      }),
    );
    final shareButton = find.byType(WebWhatsAppShareButton);
    void expectShareBeside(WidgetTester tester, Finder title) {
      final heading = tester.getRect(title);
      final button = tester.getRect(shareButton);
      expect(button.left, greaterThan(heading.left));
      expect(button.center.dy, closeTo(heading.center.dy, 1));
      expect(
        find.descendant(of: shareButton, matching: find.text('Share')),
        findsOneWidget,
      );
    }

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('home desktop view on a phone in ${mode.name}', (
        tester,
      ) async {
        await pumpAt(
          tester,
          '/web/home',
          size: const Size(980, 1840),
          mode: mode,
        );

        final share = tester.getRect(shareButton);
        final preview = tester.getRect(find.text('Dashboard preview'));
        final budget = tester.getRect(find.byType(WebLectureBudget));
        final footer = tester.getRect(find.text('Privacy'));
        final planner = tester.getRect(find.byType(WebSamplePlanner));

        expect(planner.left, greaterThan(share.right));
        expect(preview.top - share.bottom, inInclusiveRange(52, 100));
        expect(footer.top - budget.bottom, inInclusiveRange(36, 70));
        expect(tester.takeException(), isNull);
      });

      for (final size in const [Size(1440, 1000), Size(768, 900), Size(320, 700)]) {
        final tag = '${mode.name}_${size.width.toInt()}';

        testWidgets('home $tag', (tester) async {
          await pumpAt(tester, '/web/home', size: size, mode: mode);
          expect(find.byType(WebHomePage), findsOneWidget);
          expect(find.text('Know which lectures you can miss'), findsOneWidget);
          // Sections build as they near the screen; on the smallest phone this
          // one is still below it.
          if (size.width > 320) {
            expect(find.text('Sample timetable'), findsOneWidget);
          }
          expect(shareButton, findsOneWidget);
          expect(find.text('Share on WhatsApp'), findsOneWidget);
          expect(headerLogo, findsOneWidget);

          final share = tester.getRect(shareButton);
          final importButton = tester.getRect(find.text('Import attendance PDF'));
          final dashboard = find.text('Dashboard preview');
          expect(share.top, greaterThan(importButton.bottom));
          final scrollable = find.byType(Scrollable).first;
          final scroll = tester.state<ScrollableState>(scrollable).position;
          if (dashboard.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              dashboard,
              150,
              scrollable: scrollable,
            );
          }
          expect(
            share.bottom,
            lessThan(tester.getRect(dashboard).top + scroll.pixels),
          );

          final forecast = tester.getRect(
            find.byKey(const ValueKey('home-forecast-preview')),
          );
          final grid = tester.getRect(
            find.byKey(const ValueKey('home-attendance-grid-preview')),
          );
          final heatmap = find.byKey(const ValueKey('term-attendance-grid'));
          final paintedGrid = tester.getRect(heatmap);
          final inset = size.width < 768 ? 15.0 : 20.0;
          final givenWidth = (grid.width - inset * 2).clamp(0.0, 533.0);
          expect(paintedGrid.width, closeTo(givenWidth, 8));
          expect(paintedGrid.center.dx, closeTo(grid.center.dx, 0.5));
          final cellWidth = (paintedGrid.width - 32 - 7 * 3) / 8;
          final cellHeight = (paintedGrid.height - 18 - 4 * 3) / 5;
          expect(cellWidth, closeTo(cellHeight, 0.01));
          if (size.width == 1440) {
            expect(forecast.top, grid.top);
            expect(forecast.bottom, grid.bottom);
            final chart = tester.getRect(find.byType(WebProjectionChart));
            expect(forecast.bottom - chart.bottom, closeTo(20, 1));
            expect(chart.height, greaterThan(206));
            expect(grid.left, greaterThan(forecast.right));
            expect(grid.bottom - paintedGrid.bottom, lessThan(40));
          } else {
            expect(grid.top, greaterThan(forecast.bottom));
          }
          if (size.width == 320 && mode == ThemeMode.light) {
            Scrollable.ensureVisible(tester.element(heatmap), alignment: 0.5);
            await tester.pumpAndSettle();
            await tester.tapAt(tester.getTopLeft(heatmap) + const Offset(44, 31));
            await tester.pumpAndSettle();
            expect(find.text('Monday 2 Feb'), findsOneWidget);
            expect(find.text('Attended 3 of 3 lectures'), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
        });

        testWidgets('workspace and help pages $tag', (tester) async {
          await WebReportStore.instance.save(sampleReport());
          await pumpAt(tester, '/web/dashboard', size: size, mode: mode);
          expect(find.byType(WebDashboardPage), findsOneWidget);
          expect(find.widgetWithText(TextButton, 'Log in'), findsOneWidget);
          expect(shareButton, findsOneWidget);
          if (size.width == 320) {
            expectShareBeside(tester, find.text('Attendance overview'));
          }
          expect(headerLogo, findsOneWidget);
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
          expect(shareButton, findsOneWidget);
          if (size.width == 320) {
            expectShareBeside(
              tester,
              find.descendant(
                of: find.byType(WebProfilePage),
                matching: find.text('Profile'),
              ),
            );
          }
          expect(tester.takeException(), isNull);

          router.go('/web/faq');
          await tester.pumpAndSettle();
          expect(find.byType(WebFaqPage), findsOneWidget);
          expect(headerLogo, findsOneWidget);
          expect(tester.takeException(), isNull);

          router.go('/web/terms');
          await tester.pumpAndSettle();
          expect(find.byType(WebTermsPage), findsOneWidget);
          expect(headerLogo, findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
