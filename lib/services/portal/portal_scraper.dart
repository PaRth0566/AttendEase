// On-device SVKM SAP portal attendance scraper — a Dart port of the proven Node
// replay (backend/portal/client.mjs). Mobile only (never invoke on web: the
// browser can't cross-origin the portal). It signs in with the student's own
// credentials, walks the Web Dynpro attendance app, and returns the attendance
// PDF bytes — which the caller hands to the existing on-device parser/import.
// The password never leaves the device.
//
// This mirrors client.mjs step for step; any change to the portal flow must be
// kept in sync with it. See memory `portal-scraper-gotchas` for the non-obvious
// bits (mobile UA → no captcha, cookies required, progressive render, etc.).

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:http/http.dart' as http;

const _portalBase = 'https://sdc-sppap1.svkm.ac.in:50001';
const _wdBase = 'https://sdcwdapp.svkm.ac.in';
const _appPath = '/sap/bc/webdynpro/sap/ZSVKM_STUDENT_ATTENDANCE2';
const _pdfName = 'ZSVKM_STUDENT_ATTENDANCE_COPY.pdf';

// The captcha-free mobile login page is selected by this UA; keep it a phone UA.
const _mobileUa =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1';

const _timeout = Duration(seconds: 45);

// Web Dynpro control IDs, from the verified captures. Checked against the
// rendered page before use.
const _yearCombo = 'WD2B'; // "Academic Year": keys are the start year, "2024" = 2024-25
const _semesterCombo = 'WD34'; // "Trimester/Semester": lists only that year's semesters
const _reportTypeCombo = 'WD3A'; // "Monthly/Detailed"
const _dateFrom = 'WD47';
const _dateTo = 'WD4C';
const _downloadButton = 'WD52';
// "Detail Report" in the report-type combo, used only if its label can't be
// read off the page. The year and semester keys are never hardcoded: they
// are read from the options the portal lists for this student.
const _detailReportKey = '02';

/// Every failure carries a machine-readable [code] so callers can tell a
/// rejected password (`invalid_credentials`) from "SVKM changed the portal"
/// (`portal_changed`) from a network blip (`network`) or an empty window
/// (`no_pdf`).
class PortalException implements Exception {
  PortalException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'PortalException($code): $message';
}

// A cookie jar scoped like a browser's. The flow spans two hosts (portal +
// Web Dynpro); host-only cookies stay with their host, and cookies set with an
// explicit Domain=.svkm.ac.in (the SSO ticket) ride to every svkm host. We
// parse raw Set-Cookie ourselves so SAP's non-RFC `saplb_*` name survives.
class _CookieJar {
  final List<_C> _cookies = [];

  bool _matches(_C c, String host) =>
      c.domain == null ? c.host == host : (host == c.domain || host.endsWith('.${c.domain}'));

  void absorb(Uri url, List<String> setCookies) {
    final host = url.host;
    for (final line in setCookies) {
      final parts = line.split(';');
      final pair = parts.first;
      final i = pair.indexOf('=');
      if (i < 0) continue;
      final name = pair.substring(0, i).trim();
      final value = pair.substring(i + 1);
      String? domain;
      for (final attr in parts.skip(1)) {
        final m = RegExp(r'^\s*domain=(.+)$', caseSensitive: false).firstMatch(attr);
        if (m != null) {
          domain = m.group(1)!.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
          break;
        }
      }
      final entry = _C(name, value, domain == null ? host : null, domain);
      final idx = _cookies.indexWhere(
          (c) => c.name == name && (domain != null ? c.domain == domain : c.host == host));
      if (idx >= 0) {
        _cookies[idx] = entry;
      } else {
        _cookies.add(entry);
      }
    }
  }

  String header(Uri url) {
    final host = url.host;
    final seen = <String, String>{};
    for (final c in _cookies) {
      if (_matches(c, host)) seen[c.name] = c.value;
    }
    return seen.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }
}

class _C {
  _C(this.name, this.value, this.host, this.domain);
  final String name;
  final String value;
  final String? host; // host-only cookie
  final String? domain; // domain-scoped cookie (host null)
}

// One authenticated session: a shared http.Client + the cookie jar, with
// redirects handled by hand so Set-Cookie on each hop is captured.
class _Session {
  _Session(this._client, this._jar);
  final http.Client _client;
  final _CookieJar _jar;

  String _origin(Uri u) {
    final isDefault = (u.scheme == 'https' && u.port == 443) || (u.scheme == 'http' && u.port == 80);
    return isDefault ? '${u.scheme}://${u.host}' : '${u.scheme}://${u.host}:${u.port}';
  }

  Future<http.Response> request(String method, Uri url,
      {List<int>? body, Map<String, String>? headers}) async {
    final req = http.Request(method, url)
      ..followRedirects = false
      ..headers['user-agent'] = _mobileUa
      ..headers['accept-language'] = 'en-US,en;q=0.9';
    final cookie = _jar.header(url);
    if (cookie.isNotEmpty) req.headers['cookie'] = cookie;
    if (headers != null) req.headers.addAll(headers);
    if (body != null) req.bodyBytes = body;

    final http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req)).timeout(_timeout);
    } catch (e) {
      throw PortalException('network', 'Request to ${url.host} failed: $e');
    }
    final sc = res.headersSplitValues['set-cookie'] ?? const [];
    if (sc.isNotEmpty) _jar.absorb(url, sc);
    return res;
  }

  Future<http.Response> postForm(Uri url, Map<String, String> params, {String? referer}) {
    final body = params.entries
        .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    return request('POST', url, body: utf8.encode(body), headers: {
      'content-type': 'application/x-www-form-urlencoded',
      'origin': _origin(url),
      'referer': ?referer,
    });
  }
}

String _decodeEntities(String s) => s
    .replaceAllMapped(RegExp(r'&#x([0-9a-f]+);', caseSensitive: false),
        (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
    .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)))
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');

String _decodeHexEscapes(String s) => s.replaceAllMapped(
    RegExp(r'\\x([0-9a-fA-F]{2})'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)));

Map<String, String> _hiddenInputs(String html) {
  final out = <String, String>{};
  for (final tag in RegExp(r'<input\b[^>]*>', caseSensitive: false).allMatches(html)) {
    final t = tag.group(0)!;
    final name = RegExp("name=[\"']([^\"']+)[\"']", caseSensitive: false).firstMatch(t)?.group(1);
    if (name == null) continue;
    final value = RegExp("value=[\"']([^\"']*)[\"']", caseSensitive: false).firstMatch(t)?.group(1) ?? '';
    out[name] = _decodeEntities(value);
  }
  return out;
}

List<String> _formActions(String html) => [
      for (final m in RegExp("<form\\b[^>]*action=[\"']([^\"']+)[\"'][^>]*>", caseSensitive: false)
          .allMatches(html))
        _decodeEntities(m.group(1)!)
    ];

// IST wall-clock now (India has no DST, so a fixed +05:30 is exact).
DateTime _istNow() => DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

/// Today's calendar date in IST.
DateTime istToday() {
  final now = _istNow();
  return DateTime(now.year, now.month, now.day);
}

/// Formats a date as the portal's `dd.mm.yyyy` date fields take it.
String formatPortalDate(DateTime d) {
  String dd(int n) => n.toString().padLeft(2, '0');
  return '${dd(d.day)}.${dd(d.month)}.${d.year}';
}

// ── SVKM's semester calendar ─────────────────────────────────────────────────
// An academic year runs June → May: the odd semester June–October, the even
// semester November–March, then the summer break. The portal files both under
// the year they start in ("Acad .Year 2024-2025" has key 2024 and lists
// Semester I and II).

/// Start year of the academic year [date] falls in: June onwards belongs to
/// the year starting that June, January–May to the one that started the June
/// before.
int academicYearStartFor(DateTime date) => date.month >= 6 ? date.year : date.year - 1;

/// Whether [date] is in the odd-semester season (June–October). November–May
/// is the even semester and the break after it.
bool isOddSemesterSeason(DateTime date) => date.month >= 6 && date.month <= 10;

/// The report window for [semester] in the academic year starting
/// [academicYearStart]: 1 Jun – 31 Oct for an odd semester, 1 Nov – 31 Mar
/// (of the next calendar year) for an even one. The end is capped at [today];
/// null when the semester has not started yet.
({DateTime from, DateTime to})? semesterWindow({
  required int semester,
  required int academicYearStart,
  required DateTime today,
}) {
  final y = academicYearStart;
  final from = semester.isOdd ? DateTime(y, 6, 1) : DateTime(y, 11, 1);
  final end = semester.isOdd ? DateTime(y, 10, 31) : DateTime(y + 1, 3, 31);
  if (today.isBefore(from)) return null;
  return (from: from, to: today.isBefore(end) ? today : end);
}

/// One option of a Web Dynpro dropdown, as the page lists it.
typedef PortalOption = ({String key, String label});

/// Every dropdown option in a Web Dynpro response, in page order. Each listbox
/// item is rendered as `<div … data-itemkey="016" … data-itemvalue1="Semester&#x20;I">`;
/// all of the form's dropdowns come back in one response, so callers pick
/// theirs out by label.
@visibleForTesting
List<PortalOption> parsePortalOptions(String html) {
  final decoded = _decodeEntities(html);
  final out = <PortalOption>[];
  for (final m in RegExp(r'<div\b[^>]*\bdata-itemkey="[^"]*"[^>]*>', caseSensitive: false)
      .allMatches(decoded)) {
    final tag = m.group(0)!;
    final key = RegExp(r'data-itemkey="([^"]*)"', caseSensitive: false).firstMatch(tag)!.group(1)!;
    final label =
        RegExp(r'data-itemvalue1="([^"]*)"', caseSensitive: false).firstMatch(tag)?.group(1);
    if (label == null) continue;
    out.add((key: key, label: label.trim()));
  }
  return out;
}

/// Academic-year options ("Acad .Year 2024-2025" → start year 2024), oldest
/// first, deduplicated.
@visibleForTesting
List<({String key, int startYear})> parseYearOptions(String html) {
  final byYear = <int, String>{};
  for (final o in parsePortalOptions(html)) {
    final m = RegExp(r'(\d{4})\s*-\s*\d{4}').firstMatch(o.label);
    if (m == null) continue;
    byYear.putIfAbsent(int.parse(m.group(1)!), () => o.key);
  }
  final years = byYear.keys.toList()..sort();
  return [for (final y in years) (key: byYear[y]!, startYear: y)];
}

const _romanNumerals = {
  'I': 1, 'II': 2, 'III': 3, 'IV': 4, 'V': 5, 'VI': 6,
  'VII': 7, 'VIII': 8, 'IX': 9, 'X': 10, 'XI': 11, 'XII': 12,
};

/// Semester options ("Semester III" → 3), deduplicated, in page order.
@visibleForTesting
List<({String key, int semester})> parseSemesterOptions(String html) {
  final seen = <int>{};
  final out = <({String key, int semester})>[];
  for (final o in parsePortalOptions(html)) {
    final m = RegExp(r'^semester\s+([ivx]+|\d{1,2})$', caseSensitive: false).firstMatch(o.label);
    if (m == null) continue;
    final token = m.group(1)!.toUpperCase();
    final n = int.tryParse(token) ?? _romanNumerals[token];
    if (n == null || !seen.add(n)) continue;
    out.add((key: o.key, semester: n));
  }
  return out;
}

Future<String> _getLoginPage(_Session s) async {
  final res = await s.request('GET', Uri.parse('$_portalBase/irj/portal'),
      headers: {'accept': 'text/html,application/xhtml+xml'});
  if (res.statusCode != 200 || !RegExp('<input', caseSensitive: false).hasMatch(res.body)) {
    throw PortalException('portal_changed', 'Login page unexpected (status ${res.statusCode}).');
  }
  return res.body;
}

Future<String> _portalLogin(_Session s, String username, String password) async {
  final loginHtml = await _getLoginPage(s);
  final fields = _hiddenInputs(loginHtml);
  final button =
      RegExp("name=[\"']uidPasswordLogon[\"'][^>]*value=[\"']([^\"']*)[\"']", caseSensitive: false)
              .firstMatch(loginHtml)
              ?.group(1) ??
          RegExp("value=[\"']([^\"']*)[\"'][^>]*name=[\"']uidPasswordLogon[\"']", caseSensitive: false)
              .firstMatch(loginHtml)
              ?.group(1);
  final body = <String, String>{
    ...fields,
    'login_submit': fields['login_submit'] ?? 'on',
    'login_do_redirect': fields['login_do_redirect'] ?? '1',
    'no_cert_storing': fields['no_cert_storing'] ?? 'on',
    'j_username': username,
    'j_password': password,
    'uidPasswordLogon': ?button,
  };
  final portal = Uri.parse('$_portalBase/irj/portal');
  final res = await s.postForm(portal, body, referer: '$_portalBase/irj/portal');
  if (res.statusCode >= 400) throw PortalException('network', 'Login POST returned ${res.statusCode}.');

  // Follow the 302 chain to the landed page. A rejected login re-renders the
  // login form; j_salt only exists there, so its presence is the rejection.
  var location = res.headers['location'];
  var html = res.body;
  var hops = 0;
  while (location != null && hops++ < 5) {
    final next = await s.request('GET', portal.resolve(location),
        headers: {'accept': 'text/html,application/xhtml+xml'});
    html = next.body;
    location = next.headers['location'];
  }
  if (RegExp("name=[\"']j_salt[\"']", caseSensitive: false).hasMatch(html) ||
      RegExp(r'log\s*on\s*failed', caseSensitive: false).hasMatch(html)) {
    throw PortalException('invalid_credentials', 'Portal rejected the SVKM ID or password.');
  }
  return html;
}

String _findAttendanceNavUrl(String homeHtml) {
  final decoded = _decodeHexEscapes(homeHtml);
  final bad = RegExp(r're-?exam|registration|address|result|hall', caseSensitive: false);
  for (final m in RegExp("NavNode\\(\\s*[\"'](navurl://[0-9a-f]+)[\"']\\s*,\\s*[\"']([^\"']*)[\"']",
          caseSensitive: false)
      .allMatches(decoded)) {
    final title = m.group(2)!;
    if (RegExp('attendance', caseSensitive: false).hasMatch(title) && !bad.hasMatch(title)) {
      return m.group(1)!;
    }
  }
  throw PortalException('portal_changed', 'Attendance tab not found on portal home.');
}

Future<String> _navigateToApp(_Session s, String homeHtml, String navUrl) async {
  final decoded = _decodeHexEscapes(homeHtml);
  final navPath = RegExp(
          '/irj/servlet/prt/portal/prteventname/Navigate/prtroot/pcd!3a[^\\s"\'<>\\\\]*innerpage',
          caseSensitive: false)
      .firstMatch(decoded)
      ?.group(0);
  if (navPath == null) {
    throw PortalException('portal_changed', 'Portal Navigate path not found on home page.');
  }
  final url = Uri.parse('$_portalBase$navPath'
      '?InitialNodeFirstLevel=true&sapDocumentRenderingMode=Edge'
      '&windowId=WID${DateTime.now().millisecondsSinceEpoch}&NavMode=0');
  final res = await s.postForm(url, {
    'NavigationTarget': navUrl,
    'RelativeNavBase': '',
    'PrevNavTarget': '',
    'Command': 'SUSPEND',
    'SerPropString': '',
    'SerKeyString': '',
    'SerAttrKeyString': '',
    'SerWinIdString': '',
    'DebugSet': '',
    'Embedded': 'true',
    'SessionKeysAvailable': 'true',
  }, referer: '$_portalBase/irj/portal');
  if (res.statusCode != 200) throw PortalException('portal_changed', 'Navigate returned ${res.statusCode}.');
  return res.body;
}

class _App {
  _App(this.roundtripUrl, this.secureId, this.launchUrl);
  final String roundtripUrl;
  final String secureId;
  final String launchUrl;
}

Future<_App> _launchApp(_Session s, String navHtml) async {
  final action = _formActions(navHtml).firstWhere(
      (a) => a.contains(_appPath) || RegExp('webdynpro', caseSensitive: false).hasMatch(a),
      orElse: () => '');
  if (action.isEmpty) throw PortalException('portal_changed', 'Web Dynpro launch form not found.');

  final res = await s.postForm(Uri.parse(_wdBase).resolve(action), _hiddenInputs(navHtml));
  if (res.statusCode != 200) throw PortalException('portal_changed', 'App launch returned ${res.statusCode}.');
  final appHtml = res.body;

  final candidates = <String>[
    ..._formActions(appHtml),
    for (final m in RegExp('${RegExp.escape(_appPath)}[^"\'<>\\s]*').allMatches(appHtml))
      _decodeEntities(m.group(0)!),
  ];
  final roundtripUrl = candidates.firstWhere((u) => u.contains('sap-contextid'), orElse: () => '');
  final secureId = _hiddenInputs(appHtml)['sap-wd-secure-id'];
  if (roundtripUrl.isEmpty || secureId == null) {
    throw PortalException('portal_changed', 'App page did not expose roundtrip URL or sap-wd-secure-id.');
  }
  final launchUrl = Uri.parse(_wdBase).resolve(action).toString();
  return _App(Uri.parse(_wdBase).resolve(roundtripUrl).toString(), secureId, launchUrl);
}

Future<http.Response> _sendEvents(_Session s, _App app, String queue) => s.postForm(
      Uri.parse(app.roundtripUrl),
      {
        'sap-charset': 'utf-8',
        'sap-wd-secure-id': app.secureId,
        'fesrAppName': 'ZSVKM_STUDENT_ATTENDANCE2',
        'fesrUseBeacon': 'true',
        'SAPEVENTQUEUE': queue,
      },
      referer: app.launchUrl,
    );

// ~-escape a plain URL for embedding in a queue value (only these chars occur).
String _escVal(String s) =>
    s.replaceAll(':', '~003A').replaceAll('/', '~002F').replaceAll(';', '~003B').replaceAll('=', '~003D');

const _formRequest = '~E001Form_Request~E002Id~E004sap.client.SsrClient.form~E005Async~E004false'
    '~E005FocusInfo~E004~E005Hash~E004~E005DomChanged~E004false~E005IsDirty~E004false'
    '~E003~E002ResponseData~E004delta~E003~E002~E003';

String _renderQueue(String launchUrl) =>
    'ClientInspector_Notify~E002Id~E004WD01~E005Data~E004'
    'ClientWidth~003A390px~003BClientHeight~003A844px~003BScreenWidth~003A390px~003BScreenHeight~003A844px'
    '~003BScreenOrientation~003Aportrait~003BThemedTableRowHeight~003A33px~003BThemedFormLayoutRowHeight~003A32px'
    '~003BDeviceType~003APHONE~003BDocumentDomain~003Asvkm.ac.in~003BClientURL~003A${_escVal(launchUrl)}'
    '~E003~E002ResponseData~E004delta~E005EnqueueCardinality~E004single~E003~E002~E003'
    '~E001ClientInspector_Notify~E002Id~E004WD02~E005Data~E004ThemedTableRowHeight~003A25px'
    '~E003~E002ResponseData~E004delta~E005EnqueueCardinality~E004single~E003~E002~E003'
    '~E001LoadingPlaceHolder_Load~E002Id~E004_loadingPlaceholder_~E003~E002ResponseData~E004delta'
    '~E005ClientAction~E004submit~E003~E002~E003$_formRequest';

String _clientUrl(String launchUrl) =>
    'ClientInspector_Notify~E002Id~E004WD01~E005Data~E004ClientURL~003A${_escVal(launchUrl)}'
    '~E003~E002ResponseData~E004delta~E005EnqueueCardinality~E004single~E003~E002~E003';

String _comboQueue(String launchUrl, List<({String id, String key, bool submit})> selects) {
  var q = _clientUrl(launchUrl);
  for (final sel in selects) {
    q += '~E001ComboBox_Select~E002Id~E004${sel.id}~E005Key~E004${sel.key}~E005ByEnter~E004false'
        '~E003~E002ResponseData~E004delta'
        '${sel.submit ? '~E005ClientAction~E004submit' : '~E005EnqueueCardinality~E004single'}'
        '~E003~E002~E003';
  }
  return q + _formRequest;
}

String _dateDownloadQueue(String launchUrl, String from, String to) {
  String input(String id, String v) =>
      '~E001InputField_Change~E002Id~E004$id~E005Value~E004$v'
      '~E003~E002ResponseData~E004delta~E005EnqueueCardinality~E004single~E005Delay~E004full~E003~E002~E003';
  return '${_clientUrl(launchUrl)}${input(_dateFrom, from)}${input(_dateTo, to)}'
      '~E001Button_Press~E002Id~E004$_downloadButton~E003~E002ResponseData~E004delta'
      '~E005ClientAction~E004submit~E003~E002~E003$_formRequest';
}

Future<String> _roundtrip(_Session s, _App app, String queue, String label) async {
  final res = await _sendEvents(s, app, queue);
  if (res.statusCode != 200) {
    throw PortalException('portal_changed', 'Event roundtrip ($label) returned ${res.statusCode}.');
  }
  return res.body;
}

void _checkControls(String html, List<String> ids, String when) {
  for (final id in ids) {
    if (!html.contains('"$id"')) {
      throw PortalException('portal_changed', 'Control $id missing $when; layout changed.');
    }
  }
}

/// A semester picked in the portal's own dropdowns.
class _PickedSemester {
  _PickedSemester(this.semester, this.semesterKey, this.academicYearStart);
  final int semester;
  final String semesterKey;
  final int academicYearStart;
}

Future<String> _selectYear(_Session s, _App app, String yearKey) async {
  final html = await _roundtrip(
      s, app, _comboQueue(app.launchUrl, [(id: _yearCombo, key: yearKey, submit: true)]), 'year');
  _checkControls(html, [_semesterCombo, _reportTypeCombo], 'after year select');
  return html;
}

/// Picks the academic year and semester. With [wanted] null that is the
/// current semester: today's academic year, and its odd semester in
/// June–October or its even one otherwise. With a number it is that semester,
/// found in whichever year lists it. Each year select is one roundtrip, the
/// same as a person choosing from the dropdown.
Future<_PickedSemester> _pickSemester(
    _Session s, _App app, List<({String key, int startYear})> years, int? wanted, DateTime today) async {
  if (wanted == null) {
    final currentYear = academicYearStartFor(today);
    // Normally today's academic year is listed. Early in June the portal may
    // not have added it yet; then the latest listed year's last semester is the
    // newest report there is.
    final listed = years.where((y) => y.startYear == currentYear);
    final year = listed.isNotEmpty ? listed.first : years.last;
    final sems = parseSemesterOptions(await _selectYear(s, app, year.key));
    debugPrint('[Portal] ${year.startYear} lists semesters '
        '${sems.map((o) => '${o.semester}=${o.key}').join(', ')}');
    if (sems.isEmpty) {
      throw PortalException('portal_changed', 'No semesters listed for ${year.startYear}.');
    }
    final wantOdd = isOddSemesterSeason(today);
    final bySeason = sems.where((o) => o.semester.isOdd == wantOdd);
    final pick = listed.isNotEmpty && bySeason.isNotEmpty
        ? bySeason.first
        : sems.reduce((a, b) => b.semester > a.semester ? b : a);
    return _PickedSemester(pick.semester, pick.key, year.startYear);
  }

  // Semesters I–II are usually in the first listed year, III–IV the second,
  // and so on; try that year first, then the rest newest first (a repeated or
  // skipped year shifts the pattern). Each year's semester labels decide it.
  final guess = (wanted + 1) ~/ 2 - 1;
  final order = [
    if (guess >= 0 && guess < years.length) years[guess],
    for (final y in years.reversed)
      if (guess < 0 || guess >= years.length || y != years[guess]) y,
  ];
  for (final year in order) {
    final sems = parseSemesterOptions(await _selectYear(s, app, year.key));
    debugPrint('[Portal] ${year.startYear} lists semesters '
        '${sems.map((o) => '${o.semester}=${o.key}').join(', ')}');
    for (final o in sems) {
      if (o.semester == wanted) return _PickedSemester(wanted, o.key, year.startYear);
    }
  }
  throw PortalException(
      'semester_unavailable', 'Semester $wanted is not listed on the portal for this student.');
}

/// Drives the attendance form to a PDF link. Returns the link with the
/// semester and date window the portal was asked for.
Future<({String url, int semester, DateTime from, DateTime to})> _requestPdfUrl(
    _Session s, _App app, int? wanted, DateTime today) async {
  // Progressive render: launch → shell, render → year combo, pick year →
  // semester + report-type combos, pick "Detail Report" → date range. Guard
  // each control at the step that first exposes it.
  final render = await _sendEvents(s, app, _renderQueue(app.launchUrl));
  if (render.statusCode != 200) {
    throw PortalException('portal_changed', 'Initial render returned ${render.statusCode}.');
  }
  _checkControls(render.body, [_yearCombo], 'after render');
  final years = parseYearOptions(render.body);
  if (years.isEmpty) {
    throw PortalException('portal_changed', 'No academic years listed after render.');
  }
  final detailKey = parsePortalOptions(render.body)
          .where((o) => RegExp('detail', caseSensitive: false).hasMatch(o.label))
          .map((o) => o.key)
          .firstOrNull ??
      _detailReportKey;

  debugPrint('[Portal] years listed: ${years.map((y) => y.startYear).join(', ')}; '
      'detail key $detailKey');
  final picked = await _pickSemester(s, app, years, wanted, today);
  final window = semesterWindow(
      semester: picked.semester, academicYearStart: picked.academicYearStart, today: today);
  debugPrint('[Portal] picked Semester ${picked.semester} (key ${picked.semesterKey}, '
      'AY ${picked.academicYearStart}), window '
      '${window == null ? 'not started' : '${formatPortalDate(window.from)} → ${formatPortalDate(window.to)}'}');
  if (window == null) {
    throw PortalException('not_started', 'Semester ${picked.semester} has not started yet.');
  }

  final afterTerm = await _roundtrip(
      s,
      app,
      _comboQueue(app.launchUrl, [
        (id: _semesterCombo, key: picked.semesterKey, submit: false),
        (id: _reportTypeCombo, key: detailKey, submit: true),
      ]),
      'term');
  _checkControls(afterTerm, [_dateFrom, _dateTo, _downloadButton], 'after term select');

  final from = formatPortalDate(window.from);
  final to = formatPortalDate(window.to);
  final last = await _roundtrip(s, app, _dateDownloadQueue(app.launchUrl, from, to), 'download');

  final xml = _decodeEntities(last);
  final link = RegExp(
          '${RegExp.escape(_appPath)}[^"\'<>\\s]*~wd_key[^"\'<>\\s]*${RegExp.escape(_pdfName)}[^"\'<>\\s]*',
          caseSensitive: false)
      .firstMatch(xml)
      ?.group(0);
  if (link == null) {
    throw PortalException('no_pdf', 'Download produced no PDF link (empty window, or flow changed).');
  }
  return (
    url: Uri.parse(_wdBase).resolve(link).toString(),
    semester: picked.semester,
    from: window.from,
    to: window.to,
  );
}

/// An attendance report downloaded from the portal.
class PortalReport {
  const PortalReport({
    required this.bytes,
    required this.semester,
    required this.from,
    required this.to,
  });

  final Uint8List bytes;

  /// The semester the portal's own dropdown named for this report.
  final int semester;

  /// The date window the report was requested for.
  final DateTime from;
  final DateTime to;
}

/// One semester's outcome in [PortalScraper.fetchSemesterReports]: the report,
/// or why the portal didn't give one.
typedef SemesterFetch = ({int semester, PortalReport? report, PortalException? error});

/// One signed-in portal session: sign in once, then download as many
/// semesters as needed. Each download still opens its own fresh attendance-app
/// instance (exactly what a single fetch drives, so nothing new is asked of the
/// portal); only the login and its redirect chain are shared.
///
/// Always [close] it when done.
class PortalSession {
  PortalSession._(this._client, this._s, this._home, this._today);

  final http.Client _client;
  final _Session _s;
  final String _home;
  final DateTime _today;
  final Stopwatch _clock = Stopwatch()..start();
  int _downloads = 0;

  /// Signs in. Throws [PortalException] (`invalid_credentials` on a bad
  /// password).
  static Future<PortalSession> signIn(String username, String password) async {
    final client = http.Client();
    try {
      final s = _Session(client, _CookieJar());
      final clock = Stopwatch()..start();
      final home = await _portalLogin(s, username, password);
      debugPrint('[Portal] signed in in ${clock.elapsedMilliseconds} ms');
      return PortalSession._(client, s, home, istToday());
    } catch (_) {
      client.close();
      rethrow;
    }
  }

  /// Downloads one semester's report: the current one when [semester] is null
  /// (see [_pickSemester]), else that semester, found in whichever academic
  /// year the portal lists it under. Dates follow [semesterWindow].
  ///
  /// Retried once for a transient glitch (partial render or a 500 roundtrip):
  /// a fresh Web Dynpro instance after a short, slightly randomised pause, so
  /// it reads like a person reopening the page. A rejected password is never
  /// retried (lockout risk), nor is an answer the portal gave on purpose
  /// (`semester_unavailable`, `not_started`).
  Future<PortalReport> fetch({int? semester}) async {
    // A short, slightly randomised gap between downloads on one session, like
    // a person picking the next semester from the dropdown.
    if (_downloads > 0) {
      await Future<void>.delayed(Duration(milliseconds: 700 + Random().nextInt(800)));
    }
    _downloads++;
    PortalReport report;
    try {
      report = await _navigateLaunchFetch(_s, _home, semester, _today);
    } on PortalException catch (e) {
      debugPrint('[Portal] attempt failed: $e');
      if (const {'invalid_credentials', 'semester_unavailable', 'not_started'}.contains(e.code)) {
        rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 2000 + Random().nextInt(2500)));
      report = await _navigateLaunchFetch(_s, _home, semester, _today);
    }
    debugPrint('[Portal] Semester ${report.semester} downloaded at ${_clock.elapsedMilliseconds} ms');
    return report;
  }

  void close() => _client.close();
}

/// On-device SVKM portal attendance scraper. Mobile only — do not call on web.
class PortalScraper {
  const PortalScraper();

  /// Signs in for several downloads on one login; see [PortalSession].
  Future<PortalSession> signIn(String username, String password) =>
      PortalSession.signIn(username, password);

  /// Signs in and downloads one semester's attendance report — the current
  /// one when [semester] is null. See [PortalSession.fetch].
  ///
  /// Throws [PortalException] with a machine-readable code on any failure,
  /// including `semester_unavailable` (the portal does not list it) and
  /// `not_started`.
  Future<PortalReport> fetchSemesterReport(String username, String password,
      {int? semester}) async {
    final session = await PortalSession.signIn(username, password);
    try {
      return await session.fetch(semester: semester);
    } finally {
      session.close();
    }
  }

  /// Downloads several semesters on ONE sign-in.
  ///
  /// A failure on one semester is recorded and the rest carry on; only a
  /// rejected password (thrown from the sign-in) stops the whole run.
  /// [onProgress] fires before each semester with its position in the list.
  Future<List<SemesterFetch>> fetchSemesterReports(
    String username,
    String password,
    List<int> semesters, {
    void Function(int index, int semester)? onProgress,
  }) async {
    final session = await PortalSession.signIn(username, password);
    try {
      final out = <SemesterFetch>[];
      for (var i = 0; i < semesters.length; i++) {
        onProgress?.call(i, semesters[i]);
        try {
          final report = await session.fetch(semester: semesters[i]);
          out.add((semester: semesters[i], report: report, error: null));
        } on PortalException catch (e) {
          out.add((semester: semesters[i], report: null, error: e));
        }
      }
      return out;
    } finally {
      session.close();
    }
  }

  /// Verifies the credentials with a login only (no report download), so it
  /// works regardless of the portal's report time-window. Throws
  /// [PortalException] (invalid_credentials on a bad password).
  Future<void> verifyLogin(String username, String password) async {
    final client = http.Client();
    try {
      await _portalLogin(_Session(client, _CookieJar()), username, password);
    } finally {
      client.close();
    }
  }
}

Future<PortalReport> _navigateLaunchFetch(
    _Session s, String home, int? semester, DateTime today) async {
  final navUrl = _findAttendanceNavUrl(home);
  final navHtml = await _navigateToApp(s, home, navUrl);
  final app = await _launchApp(s, navHtml);
  final pdf = await _requestPdfUrl(s, app, semester, today);
  final res = await s.request('GET', Uri.parse(pdf.url),
      headers: {'accept': 'application/pdf,text/html', 'referer': app.launchUrl});
  final bytes = res.bodyBytes;
  if (res.statusCode != 200 ||
      bytes.length < 4 ||
      String.fromCharCodes(bytes.sublist(0, 4)) != '%PDF') {
    throw PortalException('no_pdf', 'PDF fetch returned status ${res.statusCode}.');
  }
  return PortalReport(bytes: bytes, semester: pdf.semester, from: pdf.from, to: pdf.to);
}

