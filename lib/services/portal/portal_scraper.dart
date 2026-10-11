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

// Web Dynpro control IDs + the two dependent combo keys, from the verified
// capture. Checked against the rendered page before use.
const _yearCombo = 'WD2B';
const _comboA = 'WD34';
const _comboB = 'WD3A';
const _dateFrom = 'WD47';
const _dateTo = 'WD4C';
const _downloadButton = 'WD52';
const _comboAKey = '020';
const _comboBKey = '02';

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

/// Formats a date as the portal's `dd.mm.yyyy` date fields take it.
String formatPortalDate(DateTime d) {
  String dd(int n) => n.toString().padLeft(2, '0');
  return '${dd(d.day)}.${dd(d.month)}.${d.year}';
}

/// The current term window: term start (1 Jul for a Jul–Dec term, 1 Jan for a
/// Jan–Jun term) → today, in IST.
({DateTime from, DateTime to}) currentTermWindow() {
  final now = _istNow();
  final from = now.month >= 7 ? DateTime(now.year, 7, 1) : DateTime(now.year, 1, 1);
  return (from: from, to: DateTime(now.year, now.month, now.day));
}

({String from, String to}) _defaultWindow() {
  final w = currentTermWindow();
  return (from: formatPortalDate(w.from), to: formatPortalDate(w.to));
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

Future<String> _requestPdfUrl(_Session s, _App app, String from, String to) async {
  // Academic-year combo key: the AY starts in July, so a Jan–Jun term belongs
  // to the year before it (e.g. a term starting Jan 2027 → AY key "2026").
  final fromParts = from.split('.');
  final fromMonth = int.parse(fromParts[1]);
  final fromYear = int.parse(fromParts[2]);
  final year = (fromMonth >= 7 ? fromYear : fromYear - 1).toString();

  // Progressive render: launch → shell, render → year combo, pick year →
  // course/section combos, pick "Detail Report" → date range. Guard each
  // control at the step that first exposes it.
  final render = await _sendEvents(s, app, _renderQueue(app.launchUrl));
  if (render.statusCode != 200) {
    throw PortalException('portal_changed', 'Initial render returned ${render.statusCode}.');
  }
  _checkControls(render.body, [_yearCombo], 'after render');

  final afterYear = await _roundtrip(
      s, app, _comboQueue(app.launchUrl, [(id: _yearCombo, key: year, submit: true)]), 'year');
  _checkControls(afterYear, [_comboA, _comboB], 'after year select');

  final afterTerm = await _roundtrip(
      s,
      app,
      _comboQueue(app.launchUrl, [
        (id: _comboA, key: _comboAKey, submit: false),
        (id: _comboB, key: _comboBKey, submit: true),
      ]),
      'term');
  _checkControls(afterTerm, [_dateFrom, _dateTo, _downloadButton], 'after term select');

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
  return Uri.parse(_wdBase).resolve(link).toString();
}

/// On-device SVKM portal attendance scraper. Mobile only — do not call on web.
class PortalScraper {
  const PortalScraper();

  /// Signs in and returns the attendance PDF bytes. Defaults to the current
  /// term window; pass [window] (dd.mm.yyyy strings) to fetch a specific range,
  /// e.g. a previous semester. Throws [PortalException] with a machine-readable
  /// code on any failure.
  Future<Uint8List> fetchAttendancePdf(String username, String password,
      {({String from, String to})? window}) async {
    final w = window ?? _defaultWindow();
    final client = http.Client();
    try {
      final s = _Session(client, _CookieJar());
      final home = await _portalLogin(s, username, password);
      try {
        return await _navigateLaunchFetch(s, home, w);
      } on PortalException catch (e) {
        // Retry once, on the SAME login, for a transient glitch (partial render
        // or a 500 roundtrip): open a fresh Web Dynpro instance after a short,
        // slightly randomised pause so it reads like a person reopening the
        // page. A rejected password is never retried (lockout risk).
        if (e.code == 'invalid_credentials') rethrow;
        await Future<void>.delayed(Duration(milliseconds: 2000 + Random().nextInt(2500)));
        return await _navigateLaunchFetch(s, home, w);
      }
    } finally {
      client.close();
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

  Future<Uint8List> _navigateLaunchFetch(
      _Session s, String home, ({String from, String to}) window) async {
    final navUrl = _findAttendanceNavUrl(home);
    final navHtml = await _navigateToApp(s, home, navUrl);
    final app = await _launchApp(s, navHtml);
    final pdfUrl = await _requestPdfUrl(s, app, window.from, window.to);
    final res = await s.request('GET', Uri.parse(pdfUrl),
        headers: {'accept': 'application/pdf,text/html', 'referer': app.launchUrl});
    final bytes = res.bodyBytes;
    if (res.statusCode != 200 ||
        bytes.length < 4 ||
        String.fromCharCodes(bytes.sublist(0, 4)) != '%PDF') {
      throw PortalException('no_pdf', 'PDF fetch returned status ${res.statusCode}.');
    }
    return bytes;
  }
}





