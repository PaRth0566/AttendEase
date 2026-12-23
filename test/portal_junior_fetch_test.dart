import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:attend_ease/services/scheduled_fetch_service.dart';
import 'package:attend_ease/database/subject_dao.dart';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/profile/auto_refresh_settings_screen.dart';
import 'package:attend_ease/screens/setup/fetch_sap_screen.dart';
import 'package:attend_ease/services/attendance_report_sync_service.dart';
import 'package:attend_ease/services/auto_refresh_service.dart';
import 'package:attend_ease/services/portal/portal_scraper.dart';
import 'package:attend_ease/theme/app_theme.dart';

typedef _Opt = (String key, String label);

const _wd = 'https://sdcwdapp.svkm.ac.in';
const _app = '/sap/bc/webdynpro/sap/ZSVKM_STUDENT_ATTENDANCE2';

/// The attendance form the way the portal renders it: control ids are numbered
/// in render order, so each year listed pushes everything after it along by
/// one, and the "End Date" label wrongly points at the Start Date field.
class _FakePortal {
  _FakePortal(this.terms, {this.formStatus = 200, this.refusesTicket = false});

  /// Whether the attendance server answers with its own logon page.
  final bool refusesTicket;
  int launches = 0;
  List<int>? reportBytes;

  /// Set-Cookie lines the login answers with, and what the attendance server
  /// was then sent.
  List<String> loginCookies = const [];
  String? cookiesAtLaunch;

  /// What the portal answers the form's events with.
  final int formStatus;

  /// Start year → what "Trimester/Semester" lists for it.
  final Map<int, List<_Opt>> terms;
  int? _year;
  int logins = 0;
  final events = <String>[];

  int get _shift => terms.length - 1;
  String _id(int base) => 'WD${(base + _shift).toRadixString(16).toUpperCase()}';
  String get term => _id(0x32);
  String get type => _id(0x38);
  String get start => _id(0x45);
  String get end => _id(0x4A);
  String get submit => _id(0x50);

  String _enc(String s) => s.replaceAll(' ', '&#x20;').replaceAll('/', '&#x2f;');
  String _label(String id, String target, String text) =>
      '<label ct="L" lsdata=\'{"1":"$target","3":"${_enc(text)}","6":"LIGHT"}\' id="$id" for="$target">'
      '<span id="$id-text">${_enc(text)}</span></label>';
  String _input(String id, String ct) =>
      '<span id="$id-r"><input id="$id" ct="$ct" lsdata=\'{"0":"200px"}\' type="text"></span>';
  String _item(String key, String label) =>
      '<div id="WD9F" ct="LIB_I" data-itemkey="$key" data-itemvalue1="${_enc(label)}" role="option"></div>';

  String _form({required bool dates}) => [
        _label('WD29', 'WD2B', 'Academic Year'),
        _input('WD2B', 'CB'),
        _label('WD30', term, 'Trimester/Semester'),
        _input(term, 'CB'),
        _label('WD36', type, 'Monthly/Detailed'),
        _input(type, 'CB'),
        _label('WD43', start, 'Start Date'),
        if (dates) _input(start, 'I'),
        _label('WD48', start, 'End Date'),
        if (dates) _input(end, 'I'),
        '<div draggable="false" id="$submit" ct="B" lsdata=\'{"0":"SUBMIT","3":"100px"}\'></div>',
        for (final y in terms.keys) _item('$y', 'Acad .Year $y-${y + 1}'),
        if (_year != null)
          for (final (k, l) in terms[_year]!) _item(k, l),
        _item('01', 'Monthly Report'),
        _item('02', 'Detail Report'),
      ].join();

  Future<http.Response> _handle(http.Request r) async {
    http.Response ok(String b) => http.Response.bytes(utf8.encode(b), 200, request: r);
    if (r.url.path == '/irj/portal') {
      if (r.method == 'GET') return ok('<input name="j_salt" value="x">');
      logins++;
      return http.Response(
        'NavNode("navurl://ab12", "Student Attendance") '
        '/irj/servlet/prt/portal/prteventname/Navigate/prtroot/pcd!3ax/innerpage ',
        200,
        headers: {if (loginCookies.isNotEmpty) 'set-cookie': loginCookies.join(',')},
        request: r,
      );
    }
    if (r.url.path.endsWith('innerpage')) return ok('<form action="$_wd$_app"></form>');
    if (r.url.path.endsWith('.pdf')) {
      return http.Response.bytes(reportBytes ?? utf8.encode('%PDF-1.4'), 200, request: r);
    }
    final q = Uri.splitQueryString(r.body)['SAPEVENTQUEUE'];
    if (q == null) {
      _year = null;
      launches++;
      cookiesAtLaunch = r.headers['cookie'];
      if (refusesTicket) {
        return ok('<html><title>Logon</title><form action="$_app"></form></html>');
      }
      return ok('<form action="$_app;sap-contextid=1"></form>'
          '<input name="sap-wd-secure-id" value="s">');
    }
    if (formStatus != 200) return http.Response('', formStatus, request: r);
    final sent = [
      for (final m in RegExp(
              r'(ComboBox_Select|InputField_Change|Button_Press)~E002Id~E004(\w+?)(?:~E005(?:Key|Value)~E004([\w.]+?))?(?=~E00)')
          .allMatches(q))
        '${m[2]}${m[3] == null ? '' : '=${m[3]}'}',
    ];
    events.addAll(sent);
    if (q.contains('Button_Press')) {
      return ok('<a href="$_app/~wd_key1/ZSVKM_STUDENT_ATTENDANCE_COPY.pdf">');
    }
    final year = sent.where((e) => e.startsWith('WD2B='));
    if (year.isNotEmpty) _year = int.parse(year.first.substring(5));
    return ok(_form(dates: sent.contains('$type=02')));
  }

  Future<T> run<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => MockClient(_handle));

  Future<PortalReport> fetch({int? semester}) => run(
      () => const PortalScraper().fetchSemesterReport('test', 'example', semester: semester));
}

const _fy = ('090', 'F.Y.J.C');
const _sy = ('091', 'S.Y.J.C');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final year = academicYearStartFor(istToday());
  final today = formatPortalDate(istToday());

  group('junior college terms', () {
    test('run 1 June to 31 May, capped at today', () {
      final now = juniorTermWindow(academicYearStart: 2026, today: DateTime(2026, 12, 3))!;
      expect([now.from, now.to], [DateTime(2026, 6, 1), DateTime(2026, 12, 3)]);
      final past = juniorTermWindow(academicYearStart: 2025, today: DateTime(2026, 12, 3))!;
      expect([past.from, past.to], [DateTime(2025, 6, 1), DateTime(2026, 5, 31)]);
      expect(juniorTermWindow(academicYearStart: 2027, today: DateTime(2026, 12, 3)), isNull);
    });

    test('are read by name, with the known keys filling any gap', () {
      String item(String k, String l) => '<div data-itemkey="$k" data-itemvalue1="$l">';
      List<(String, int)> read(String html) =>
          [for (final o in parseJuniorTermOptions(html)) (o.key, o.semester)];
      expect(read(item('090', 'F.Y.J.C') + item('091', 'S.Y.J.C')), [('090', 11), ('091', 12)]);
      // A different key: the name decides, and the portal's own key is sent.
      expect(read(item('500', 'S.Y.J.C') + item('501', 'F Y J C')), [('501', 11), ('500', 12)]);
      // No key: the known one is sent.
      expect(read(item('', 'S.Y.J.C')), [('091', 12)]);
      expect(read('<div data-itemvalue1="F.Y.J.C">'), [('090', 11)]);
      // No usable name: the key decides.
      expect(read(item('091', 'Std')), [('091', 12)]);
      expect(read('<div data-itemkey="091">'), [('091', 12)]);
      // The name beats the key when they disagree.
      expect(read(item('091', 'Other') + item('500', 'S.Y.J.C')), [('500', 12)]);
      expect(read(item('090', 'S.Y.J.C')), [('090', 12)]);
      expect(read(item('020', 'Semester&#x20;V') + item('02', 'Detail&#x20;Report')), isEmpty);
    });

    test('are named for the student', () {
      expect([for (final s in [4, 11, 12]) periodName(s)], ['Semester 4', 'FYJC', 'SYJC']);
    });
  });

  group('fetching from the portal', () {
    test('an FYJC student gets this year to date', () async {
      final portal = _FakePortal({year: [_fy]});
      final report = await portal.fetch();
      expect(report.semester, fyjcSemester);
      expect(portal.logins, 1);
      // The ids in the capture of a real FYJC student.
      expect(portal.events, [
        'WD2B=$year',
        'WD32=090',
        'WD38=02',
        'WD45=01.06.$year',
        'WD4A=$today',
        'WD50',
      ]);
    });

    test('an SYJC student gets SYJC, wherever the fields have moved to', () async {
      final portal = _FakePortal({year - 1: [_fy], year: [_sy]});
      final report = await portal.fetch();
      expect(report.semester, syjcSemester);
      expect(portal.events, [
        'WD2B=$year',
        'WD33=091',
        'WD39=02',
        'WD46=01.06.$year',
        'WD4B=$today',
        'WD51',
      ]);
    });

    test('SYJC under a different key is chosen by name', () async {
      final portal = _FakePortal({year: [('123', 'S.Y.J.C')]});
      expect((await portal.fetch()).semester, syjcSemester);
      expect(portal.events, contains('WD32=123'));
    });

    test('an SYJC student can fetch their finished FYJC year', () async {
      final portal = _FakePortal({year - 1: [_fy], year: [_sy]});
      final report = await portal.fetch(semester: fyjcSemester);
      expect(report.semester, fyjcSemester);
      expect(report.from, DateTime(year - 1, 6, 1));
      expect(report.to, DateTime(year, 5, 31));
    });

    test('a term the portal does not list is reported as such', () async {
      final portal = _FakePortal({year: [_sy]});
      await expectLater(portal.fetch(semester: fyjcSemester),
          throwsA(isA<PortalException>().having((e) => e.code, 'code', 'semester_unavailable')));
      expect(portal.logins, 1);
    });

    test('a degree login is recognised without being told', () async {
      final portal = _FakePortal({
        year: [('016', 'Semester I'), ('017', 'Semester II')],
      });
      final report = await portal.fetch();
      final semester = isOddSemesterSeason(istToday()) ? 1 : 2;
      expect(report.semester, semester);
      expect(report.from, DateTime(year, semester == 1 ? 6 : 11, 1));
      expect(portal.logins, 1);
      // One year select, so finding out costs nothing extra.
      expect(portal.events.where((e) => e.startsWith('WD2B')), hasLength(1));
    });

    test('a student who moved from SYJC to degree is fetched as degree', () async {
      final portal = _FakePortal({
        year - 1: [_sy],
        year: [('016', 'Semester I'), ('017', 'Semester II')],
      });
      expect(isJuniorTerm((await portal.fetch()).semester), isFalse);
      expect((await portal.fetch(semester: syjcSemester)).semester, syjcSemester);
    });

    test('the logon ticket reaches the attendance server whole', () async {
      const ticket = 'AjExMDAgAA9wb3J0YWw6VEVTVIgAE2Jhc2lj+/!%2B%3D==';
      final portal = _FakePortal({year: [_fy]})
        ..loginCookies = const [
          'JSESSIONID=abc; Path=/irj; HttpOnly',
          'MYSAPSSO2=$ticket; Domain=.svkm.ac.in; Path=/; Expires=Sat, 04 Dec 2099 13:38:36 GMT',
        ];
      await portal.fetch();
      expect(portal.cookiesAtLaunch, 'MYSAPSSO2=$ticket');
    });

    test('a cookie the portal deletes is dropped, not sent as a placeholder', () async {
      for (final gone in const ['Max-Age=0', 'Expires=Thu, 01-Jan-1970 00:00:10 GMT']) {
        final portal = _FakePortal({year: [_fy]})
          ..loginCookies = [
            'MYSAPSSO2=old; Domain=.svkm.ac.in; Path=/',
            'MYSAPSSO2=deleted; Domain=.svkm.ac.in; Path=/; $gone',
          ];
        await portal.fetch();
        expect(portal.cookiesAtLaunch, isNull, reason: gone);
      }
    });

    test('a refused attendance login is named, and not sent again', () async {
      final portal = _FakePortal({year: [_fy]}, refusesTicket: true);
      await expectLater(portal.fetch(),
          throwsA(isA<PortalException>().having((e) => e.code, 'code', 'login_not_accepted')));
      expect((portal.logins, portal.launches), (1, 1));
    });

    test('a server error is told apart from a changed page', () async {
      Future<String> codeFor(int status) async {
        try {
          await _FakePortal({year: [_fy]}, formStatus: status).fetch();
          return 'ok';
        } on PortalException catch (e) {
          return e.code;
        }
      }

      expect(await codeFor(503), 'portal_error');
      expect(await codeFor(404), 'portal_changed');
    });

    // The portal numbers the fields after the listed years, so a first-year's
    // form has different ids from a third-year's.
    const degreeIds = {
      1: ['WD32', 'WD38', 'WD45', 'WD4A', 'WD50'],
      2: ['WD33', 'WD39', 'WD46', 'WD4B', 'WD51'],
      3: ['WD34', 'WD3A', 'WD47', 'WD4C', 'WD52'],
    };
    for (final MapEntry(key: years, value: ids) in degreeIds.entries) {
      test('a degree student with $years listed year${years == 1 ? '' : 's'} can fetch', () async {
        const roman = ['I', 'II', 'III', 'IV', 'V', 'VI'];
        final first = year - years + 1;
        final portal = _FakePortal({
          for (var i = 0; i < years; i++)
            first + i: [
              for (final s in [i * 2, i * 2 + 1]) ('0${16 + s}', 'Semester ${roman[s]}'),
            ],
        });
        // The newest year's odd semester: it has started whatever today is.
        final semester = years * 2 - 1;
        final report = await portal.fetch(semester: semester);
        expect(report.semester, semester);
        expect(portal.events, [
          'WD2B=$year',
          '${ids[0]}=0${15 + semester}',
          '${ids[1]}=02',
          '${ids[2]}=01.06.$year',
          '${ids[3]}=${formatPortalDate(report.to)}',
          ids[4],
        ]);
      });
    }

    test('the degree flow is unchanged', () async {
      final portal = _FakePortal({
        year - 2: [('016', 'Semester I'), ('017', 'Semester II')],
        year - 1: [('018', 'Semester III'), ('019', 'Semester IV')],
        year: [('020', 'Semester V'), ('021', 'Semester VI')],
      });
      final report = await portal.fetch(semester: 1);
      expect(report.semester, 1);
      expect(portal.events, [
        'WD2B=${year - 2}',
        'WD34=016',
        'WD3A=02',
        'WD47=01.06.${year - 2}',
        'WD4C=31.10.${year - 2}',
        'WD52',
      ]);
    });
  });

  group('a year with no terms', () {
    String code(DateTime today, {int startYear = 2027}) =>
        noTermsError(startYear: startYear, today: today).code;

    test('is simply not ready yet in the first months of the new year', () {
      expect(code(DateTime(2027, 6, 10)), 'term_not_listed');
      expect(code(DateTime(2027, 8, 31)), 'term_not_listed');
    });

    test('means the page changed at any other time', () {
      expect(code(DateTime(2027, 12, 3)), 'portal_changed');
      expect(code(DateTime(2027, 6, 10), startYear: 2026), 'portal_changed');
    });

  });

  test('only a network failure blames the connection', () {
    for (final code in const [
      'invalid_credentials', 'login_not_accepted', 'portal_error', 'portal_changed', 'no_pdf', 'term_not_listed', //
    ]) {
      expect(PortalException(code, 'detail').userMessage, isNot(contains('connection')));
      expect(PortalException(code, 'detail').userMessage, isNot(contains('detail')));
    }
    expect(PortalException('network', 'detail').userMessage, contains('connection'));
  });

  test('a saved login is junior by what the portal last listed, then the profile', () async {
    Future<bool> juniorWith(Map<String, Object> prefs) {
      SharedPreferences.setMockInitialValues(prefs);
      return const AutoRefreshService().isJuniorLogin();
    }

    expect(await juniorWith({}), isFalse);
    expect(await juniorWith({'college_type': 'junior'}), isTrue);
    expect(await juniorWith({'portal_current_semester': 12}), isTrue);
    // A degree login whose owner opened a junior student's PDF.
    expect(await juniorWith({'college_type': 'junior', 'portal_current_semester': 6}), isFalse);
  });

  test('an unchanged SYJC refresh moves the term along with the semester', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'portal_junior_fetch_test.db';
    await DBHelper.resetForTest();
    await databaseFactory
        .deleteDatabase('${await getDatabasesPath()}/${DBHelper.databaseFileName}');
    SharedPreferences.setMockInitialValues({'college_type': 'junior', 'term': 'SYJC', 'semester': 12});
    final report = <String, dynamic>{
      'name': 'TEST STUDENT',
      'year': '2026-2027',
      'course': 'H.S.C.- Commerce',
      'semester': '',
      'semesterNumber': null,
      'collegeType': 'junior',
      'term': 'SYJC',
      'startDate': '2026-06-01',
      'endDate': '2026-12-03',
      'subjects': ['Economics'],
      'attendanceRecords': [
        {'date': '2026-07-08', 'subject': 'Economics', 'status': 'P'},
      ],
      'inferredTimetable': <String, dynamic>{},
    };
    const sync = AttendanceReportSyncService();
    await sync.applyDataForTesting(report, null, 12);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('semester', 11);
    await prefs.setString('term', 'FYJC');
    final again = await sync.applyDataForTesting(report, null, 12, true, true);

    expect(again!.unchanged, isTrue);
    expect(prefs.getInt('semester'), 12);
    expect(prefs.getString('term'), 'SYJC');
  });

  for (final allowed in [true, false]) {
    test('daytime signup imports first report, schedules nightly and respects notification permission $allowed', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await DBHelper.resetForTest();
      DBHelper.databaseFileName = 'deferred_portal_test.db';
      await databaseFactory.deleteDatabase('${await getDatabasesPath()}/${DBHelper.databaseFileName}');
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const alarm = MethodChannel('com.parthm.attendease/nightly');
      const notifications = MethodChannel('dexterous.com/flutter/local_notifications');
      final alarms = <int>[];
      final posted = <Map>[];
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      messenger.setMockMethodCallHandler(alarm, (call) async {
        alarms.add(call.arguments['at'] as int);
        return true;
      });
      messenger.setMockMethodCallHandler(notifications, (call) async {
        if (call.method == 'show') posted.add(call.arguments as Map);
        if (call.method == 'areNotificationsEnabled') return allowed;
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(alarm, null);
        messenger.setMockMethodCallHandler(notifications, null);
      });
      final doc = pw.Document()..addPage(pw.Page(build: (_) => pw.Column(children: [
        pw.Text('Attendance Report TEST STUDENT Student Name'),
        pw.Text('1 Economics Aug 3, 2026 9:20:00 AM 10:20:00 AM P'),
      ])));
      final portal = _FakePortal({year: [_sy]})..reportBytes = await doc.save();
      final signup = DateTime.utc(2099, 12, 11, 8);
      await portal.run(() => const AutoRefreshService().enroll('test', 'example'));
      await ScheduledFetchService.queueFirstFetch(signup, const TimeOfDay(hour: 18, minute: 3));
      expect(portal.launches, 0);
      final prefs = await SharedPreferences.getInstance();
      final due = ScheduledFetchService.nextAttempt(prefs)!;
      expect(due.toUtc().hour, 12);
      expect(due.toUtc().minute, 33);
      final nightly = await ScheduledFetchService.load();
      expect(nightly.enabled, isTrue);
      // Drawn at random from the evening hours; see randomTime.
      expect(nightly.time.hour, inInclusiveRange(18, 21));
      await ScheduledFetchService.ensureScheduled();
      expect(alarms.last, due.millisecondsSinceEpoch);
      await portal.run(() => ScheduledFetchService.runScheduled(at: due));
      expect(prefs.getBool('is_setup_complete'), isTrue);
      expect(ScheduledFetchService.firstPending(prefs), isFalse);
      expect(prefs.getInt('semester'), syjcSemester);
      expect((await SubjectDao().getSubjectsBySemester(syjcSemester)).single.name, 'Economics');
      expect(alarms.last, greaterThan(due.millisecondsSinceEpoch));
      final next = DateTime.fromMillisecondsSinceEpoch(alarms.last, isUtc: true)
          .add(const Duration(hours: 5, minutes: 30));
      expect([next.hour, next.minute], [nightly.time.hour, nightly.time.minute]);
      expect(posted.map((n) => n['id']), allowed ? [1002, 1001] : isEmpty);
      if (allowed) {
        expect(posted.last['body'], contains('1/1'));
        expect(posted.every((n) => n['payload'] == 'dashboard'), isTrue);
      }
    });
  }

  group('screens', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    Future<void> open(WidgetTester tester, Widget screen, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: screen));
      await tester.pumpAndSettle();
    }

    testWidgets('neither SAP sign-in asks for the college', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await open(tester, const FetchSapScreen(), const Size(360, 800));
      expect(find.text('SVKM ID'), findsOneWidget);
      expect(find.text('College Section'), findsNothing);

      await open(tester, const AutoRefreshSettingsScreen(), const Size(800, 1200));
      expect(find.text('SVKM ID'), findsOneWidget);
      expect(find.text('College Section'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
