// Replays the SVKM SAP portal flow that a student does by hand: log in with a
// mobile User-Agent (the mobile login page has no captcha — verified from a
// full HAR capture, 2026-10-07), open the ZSVKM_STUDENT_ATTENDANCE2 Web
// Dynpro app, pick the academic year and semester, and download the
// attendance PDF bytes. Kept in step with lib/services/portal/portal_scraper.dart.
//
// The portal binds the session with cookies — a load-balancer stickiness
// cookie and, after login, an SSO logon ticket — so every request must carry
// them forward (see makeJar). On top of the cookies, each step's tokens travel
// in the URLs and hidden form fields embedded in the previous response.
// Nothing here may be hardcoded that a page could hand us fresh — only layout
// constants that belong to the app itself (control IDs) are fixed, and those
// are checked against the page before use. Year and semester keys are read
// from the dropdown options the portal lists for the student.
//
// Every failure throws PortalError with a machine-readable `code` so callers
// can tell "student changed their password" (invalid_credentials) apart from
// "SVKM changed the portal" (portal_changed).

import axios from 'axios';

const PORTAL_BASE = 'https://sdc-sppap1.svkm.ac.in:50001';
const WD_BASE = 'https://sdcwdapp.svkm.ac.in';
const APP_PATH = '/sap/bc/webdynpro/sap/ZSVKM_STUDENT_ATTENDANCE2';
const PDF_NAME = 'ZSVKM_STUDENT_ATTENDANCE_COPY.pdf';

// The exact iPhone Safari UA the verified capture used. The captcha-free
// login page is selected by this string, so it must stay a mobile UA.
const MOBILE_UA =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) ' +
  'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1';

const REQUEST_TIMEOUT_MS = 45_000;

// Web Dynpro control IDs inside ZSVKM_STUDENT_ATTENDANCE2, from the verified
// captures. These belong to the app's layout; if SVKM regenerates the app they
// can shift, which is why each is checked against the rendered page before use.
const CONTROLS = {
  yearCombo: 'WD2B', // "Academic Year": keys are the start year, "2024" = 2024-25
  semesterCombo: 'WD34', // "Trimester/Semester": only that year's semesters
  reportTypeCombo: 'WD3A', // "Monthly/Detailed"
  dateFrom: 'WD47',
  dateTo: 'WD4C',
  downloadButton: 'WD52',
};

// "Detail Report" in the report-type combo, used only if its label can't be
// read off the page.
const DETAIL_REPORT_KEY = '02';

export class PortalError extends Error {
  constructor(code, message, cause) {
    super(message, cause ? { cause } : undefined);
    this.name = 'PortalError';
    this.code = code;
  }
}

// ── small helpers ─────────────────────────────────────────────────────────────

function decodeEntities(s) {
  return s
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(parseInt(d, 10)))
    .replace(/&amp;/g, '&')
    .replace(/&quot;/g, '"')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>');
}

// All <input name=... value=...> pairs in an HTML snippet, attribute order
// agnostic. Values are entity-decoded because form actions/hidden values in
// SAP pages are full of &#x2f;-style escapes.
function hiddenInputs(html) {
  const out = {};
  const re = /<input\b[^>]*>/gi;
  for (const tag of html.match(re) ?? []) {
    const name = /name=["']([^"']+)["']/i.exec(tag)?.[1];
    if (!name) continue;
    const value = /value=["']([^"']*)["']/i.exec(tag)?.[1] ?? '';
    out[name] = decodeEntities(value);
  }
  return out;
}

function formActions(html) {
  const out = [];
  const re = /<form\b[^>]*action=["']([^"']+)["'][^>]*>/gi;
  for (const m of html.matchAll(re)) out.push(decodeEntities(m[1]));
  return out;
}

// ── SVKM's semester calendar ─────────────────────────────────────────────────
// An academic year runs June → May: the odd semester June–October, the even
// semester November–March, then the break. The portal files both under the
// year they start in ("Acad .Year 2024-2025" has key 2024: Semester I and II).
// Dates here are plain { y, m, d } in IST — fixed +05:30, no DST.

export function istToday() {
  const now = new Date(Date.now() + 5.5 * 3600_000);
  return { y: now.getUTCFullYear(), m: now.getUTCMonth() + 1, d: now.getUTCDate() };
}

export function formatPortalDate({ y, m, d }) {
  const dd = (n) => String(n).padStart(2, '0');
  return `${dd(d)}.${dd(m)}.${y}`;
}

const dateNum = ({ y, m, d }) => y * 10000 + m * 100 + d;

export const academicYearStartFor = (date) => (date.m >= 6 ? date.y : date.y - 1);

export const isOddSemesterSeason = (date) => date.m >= 6 && date.m <= 10;

// Odd semester: 1 Jun – 31 Oct of the start year; even: 1 Nov – 31 Mar of the
// next. The end is capped at today; null when the semester hasn't started.
export function semesterWindow(semester, academicYearStart, today) {
  const y = academicYearStart;
  const odd = semester % 2 === 1;
  const from = odd ? { y, m: 6, d: 1 } : { y, m: 11, d: 1 };
  const end = odd ? { y, m: 10, d: 31 } : { y: y + 1, m: 3, d: 31 };
  if (dateNum(today) < dateNum(from)) return null;
  return { from, to: dateNum(today) < dateNum(end) ? today : end };
}

// Every dropdown option in a Web Dynpro response:
// <div … data-itemkey="016" … data-itemvalue1="Semester&#x20;I">.
export function parseOptions(html) {
  const decoded = decodeEntities(html);
  const out = [];
  for (const [tag] of decoded.matchAll(/<div\b[^>]*\bdata-itemkey="[^"]*"[^>]*>/gi)) {
    const key = /data-itemkey="([^"]*)"/i.exec(tag)[1];
    const label = /data-itemvalue1="([^"]*)"/i.exec(tag)?.[1];
    if (label != null) out.push({ key, label: label.trim() });
  }
  return out;
}

// "Acad .Year 2024-2025" → { key, startYear: 2024 }, oldest first.
export function parseYearOptions(html) {
  const byYear = new Map();
  for (const o of parseOptions(html)) {
    const m = /(\d{4})\s*-\s*\d{4}/.exec(o.label);
    if (m && !byYear.has(+m[1])) byYear.set(+m[1], o.key);
  }
  return [...byYear.keys()].sort((a, b) => a - b).map((y) => ({ key: byYear.get(y), startYear: y }));
}

const ROMAN = { I: 1, II: 2, III: 3, IV: 4, V: 5, VI: 6, VII: 7, VIII: 8, IX: 9, X: 10, XI: 11, XII: 12 };

// "Semester III" → { key, semester: 3 }, page order.
export function parseSemesterOptions(html) {
  const seen = new Set();
  const out = [];
  for (const o of parseOptions(html)) {
    const m = /^semester\s+([ivx]+|\d{1,2})$/i.exec(o.label);
    if (!m) continue;
    const token = m[1].toUpperCase();
    const n = /^\d+$/.test(token) ? +token : ROMAN[token];
    if (!n || seen.has(n)) continue;
    seen.add(n);
    out.push({ key: o.key, semester: n });
  }
  return out;
}

// ── HTTP ──────────────────────────────────────────────────────────────────────

// A tiny cookie jar scoped like a browser's. The flow spans two hosts — the
// portal and the Web Dynpro backend — each setting its own host-only session
// cookies (JSESSIONID, saplb_* stickiness). Those must not leak across hosts,
// or one host's stickiness cookie misroutes the other's requests. Cookies set
// with an explicit Domain=.svkm.ac.in (the SSO logon ticket) are shared to
// every svkm host, which is how the portal and the WD backend ride one
// authenticated session. Host-only vs domain scoping is read from each
// Set-Cookie's Domain attribute, exactly as a browser does — not by name, so
// SAP's non-RFC cookie names (saplb_*) are kept verbatim.
export function makeJar() {
  const cookies = []; // { name, value, host, domain } — host XOR domain set
  const matches = (c, host) =>
    c.host ? c.host === host : (host === c.domain || host.endsWith(`.${c.domain}`));
  return {
    absorb(url, setCookie) {
      if (!setCookie) return;
      const host = new URL(url).hostname;
      for (const line of setCookie) {
        const [pair, ...attrs] = line.split(';');
        const i = pair.indexOf('=');
        if (i < 0) continue;
        const name = pair.slice(0, i).trim();
        const value = pair.slice(i + 1);
        const domain = attrs
          .map((a) => /^\s*domain=(.+)$/i.exec(a)?.[1]?.trim().toLowerCase().replace(/^\./, ''))
          .find(Boolean) ?? null;
        const entry = { name, value, host: domain ? null : host, domain };
        const idx = cookies.findIndex(
          (c) => c.name === name && (domain ? c.domain === domain : c.host === host));
        if (idx >= 0) cookies[idx] = entry; else cookies.push(entry);
      }
    },
    header(url) {
      const host = new URL(url).hostname;
      const seen = new Map();
      for (const c of cookies) if (matches(c, host)) seen.set(c.name, c.value);
      return [...seen].map(([k, v]) => `${k}=${v}`).join('; ');
    },
  };
}

async function request(method, url, { data, headers = {}, maxRedirects = 0, jar, responseType } = {}) {
  const cookie = jar ? jar.header(url) : '';
  const base = {
    headers: {
      'User-Agent': MOBILE_UA,
      'Accept-Language': 'en-US,en;q=0.9',
      ...(cookie ? { Cookie: cookie } : {}),
      ...headers,
    },
    timeout: REQUEST_TIMEOUT_MS,
    maxRedirects,
    validateStatus: () => true,
    ...(responseType ? { responseType } : {}),
  };
  let res;
  try {
    res = await axios.request({ ...base, method, url, data });
  } catch (err) {
    // Both portal hosts present a valid public cert (RapidSSL *.svkm.ac.in),
    // so TLS verification stays ON — a cert error is a real failure (a possible
    // MITM on the password POST), never something to silently downgrade.
    throw new PortalError('network', `Request to ${new URL(url).host} failed: ${err.message}`, err);
  }
  if (jar) jar.absorb(url, res.headers['set-cookie']);
  return res;
}

function postForm(url, params, referer, jar) {
  const body = new URLSearchParams(params).toString();
  return request('post', url, {
    jar,
    data: body,
    headers: {
      'Content-Type': 'application/x-www-form-urlencoded',
      Origin: new URL(url).origin,
      ...(referer ? { Referer: referer } : {}),
    },
  });
}

// ── the flow ──────────────────────────────────────────────────────────────────

async function getLoginPage(jar) {
  const res = await request('get', `${PORTAL_BASE}/irj/portal`, {
    jar,
    headers: { Accept: 'text/html,application/xhtml+xml' },
  });
  if (res.status !== 200 || !/<input/i.test(String(res.data))) {
    throw new PortalError('portal_changed',
      `Login page unexpected (status ${res.status}).`);
  }
  return String(res.data);
}

// Logs in and returns the portal home HTML. Throws invalid_credentials on a
// rejected password so the caller can ask the student to re-enter it.
export async function portalLogin(username, password, jar = makeJar()) {
  const loginHtml = await getLoginPage(jar);
  const fields = hiddenInputs(loginHtml);
  const button = /name=["']uidPasswordLogon["'][^>]*value=["']([^"']*)["']/i
    .exec(loginHtml)?.[1]
    ?? /value=["']([^"']*)["'][^>]*name=["']uidPasswordLogon["']/i.exec(loginHtml)?.[1];

  const body = {
    ...fields,
    login_submit: fields.login_submit ?? 'on',
    login_do_redirect: fields.login_do_redirect ?? '1',
    no_cert_storing: fields.no_cert_storing ?? 'on',
    j_username: username,
    j_password: password,
    ...(button !== undefined ? { uidPasswordLogon: button } : {}),
  };

  const res = await postForm(`${PORTAL_BASE}/irj/portal`, body, `${PORTAL_BASE}/irj/portal`, jar);
  if (res.status >= 400) {
    throw new PortalError('network', `Login POST returned ${res.status}.`);
  }

  // The POST 302s to the portal home; a rejected login re-renders the login
  // form instead. j_salt only exists on the login page, so its presence in
  // the landed page is the rejection signal.
  let location = res.headers.location;
  let html = String(res.data ?? '');
  let hops = 0;
  while (location && hops++ < 5) {
    const next = await request('get', new URL(location, PORTAL_BASE).toString(), {
      jar,
      headers: { Accept: 'text/html,application/xhtml+xml' },
    });
    html = String(next.data ?? '');
    location = next.headers.location;
  }
  if (/name=["']j_salt["']/i.test(html) || /log\s*on\s*failed/i.test(html)) {
    throw new PortalError('invalid_credentials',
      'Portal rejected the SVKM ID or password.');
  }
  return html;
}

// The home page carries the nav tree as JavaScript `NavNode(url, title, …)`
// calls, with the navurls written as `\xNN`-escaped string literals. Decode
// those, then pick the first node titled "…Attendance…" that is not a re-exam,
// registration or address entry — that is the attendance workset the portal
// launches the Web Dynpro app from (verified against a captured session).
function findAttendanceNavUrl(homeHtml) {
  const decoded = homeHtml.replace(/\\x([0-9a-fA-F]{2})/g, (_, h) => String.fromCharCode(parseInt(h, 16)));
  const nodes = [...decoded.matchAll(/NavNode\(\s*"(navurl:\/\/[0-9a-f]+)"\s*,\s*"([^"]*)"/gi)]
    .map((m) => ({ url: m[1], title: m[2] }));
  const bad = /re-?exam|registration|address|result|hall/i;
  const hit = nodes.find((n) => /attendance/i.test(n.title) && !bad.test(n.title));
  if (!hit) {
    throw new PortalError('portal_changed',
      `Attendance tab not found on portal home (${nodes.length} nav nodes seen).`);
  }
  return hit.url;
}

// Posts the portal Navigate event for the attendance workset. The Navigate URL
// is the innerpage framework component, read off the home page; the session is
// carried entirely by cookies, so no GUSID/session key is needed in the body
// (verified: SessionKeysAvailable with empty SerKeyString works). The response
// embeds the Web Dynpro launch form — action on sdcwdapp with this session's
// sap-ext-sid and the sap-ep-* hidden fields.
async function navigateToApp(homeHtml, navUrl, jar) {
  const decoded = homeHtml.replace(/\\x([0-9a-fA-F]{2})/g, (_, h) => String.fromCharCode(parseInt(h, 16)));
  const navPath = decoded.match(
    /\/irj\/servlet\/prt\/portal\/prteventname\/Navigate\/prtroot\/pcd!3a[^"'\s<>\\]*innerpage/i)?.[0];
  if (!navPath) {
    throw new PortalError('portal_changed', 'Portal Navigate path not found on home page.');
  }
  const url = `${PORTAL_BASE}${navPath}`
    + `?InitialNodeFirstLevel=true&sapDocumentRenderingMode=Edge&windowId=WID${Date.now()}&NavMode=0`;
  const res = await postForm(url, {
    NavigationTarget: navUrl,
    RelativeNavBase: '', PrevNavTarget: '', Command: 'SUSPEND',
    SerPropString: '', SerKeyString: '', SerAttrKeyString: '', SerWinIdString: '', DebugSet: '',
    Embedded: 'true', SessionKeysAvailable: 'true',
  }, `${PORTAL_BASE}/irj/portal`, jar);
  if (res.status !== 200) {
    throw new PortalError('portal_changed', `Navigate returned ${res.status}.`);
  }
  return String(res.data);
}

// Submits the embedded launch form, landing on the attendance app page.
async function launchApp(navHtml, jar) {
  const action = formActions(navHtml).find((a) => a.includes(APP_PATH) || /webdynpro/i.test(a));
  if (!action) {
    throw new PortalError('portal_changed', 'Web Dynpro launch form not found.');
  }
  const fields = hiddenInputs(navHtml);
  const res = await postForm(new URL(action, WD_BASE).toString(), fields, undefined, jar);
  if (res.status !== 200) {
    throw new PortalError('portal_changed', `App launch returned ${res.status}.`);
  }
  const appHtml = String(res.data);

  // Everything later needs three things off this page: the roundtrip form
  // action (carries sap-ext-sid in the path and sap-contextid in the query),
  // the CSRF-ish secure id, and the launch URL itself for Referer.
  const roundtripUrl = [
    ...formActions(appHtml),
    ...[...appHtml.matchAll(new RegExp(`${APP_PATH.replaceAll('/', '\\/')}[^"'<>\\s]*`, 'gi'))]
      .map((m) => decodeEntities(m[0])),
  ].find((u) => u.includes('sap-contextid'));
  const secureId = hiddenInputs(appHtml)['sap-wd-secure-id'];
  if (!roundtripUrl || !secureId) {
    throw new PortalError('portal_changed',
      'App page did not expose roundtrip URL or sap-wd-secure-id.');
  }
  const launchUrl = new URL(action, WD_BASE).toString();
  return {
    roundtripUrl: new URL(roundtripUrl, WD_BASE).toString(),
    secureId,
    launchUrl,
    html: appHtml,
    jar,
  };
}

// One Web Dynpro event roundtrip. The queue format: events joined by ~E001, a
// section opened by ~E002 and closed by ~E003, name~E004value, params split by
// ~E005; chars inside values are escaped as ~003A (:) ~002F (/) ~003B (;) etc.
// The shapes below are replayed from a captured session; only the year, dates
// and the client URL vary.
function sendEvents(app, queue) {
  return postForm(app.roundtripUrl, {
    'sap-charset': 'utf-8',
    'sap-wd-secure-id': app.secureId,
    fesrAppName: 'ZSVKM_STUDENT_ATTENDANCE2',
    fesrUseBeacon: 'true',
    SAPEVENTQUEUE: queue,
  }, app.launchUrl, app.jar);
}

// ~-escape a plain URL for embedding in a queue value (only these chars occur).
const escVal = (s) => s.replace(/:/g, '~003A').replace(/\//g, '~002F')
  .replace(/;/g, '~003B').replace(/=/g, '~003D');

const formRequest =
  '~E001Form_Request~E002Id~E004sap.client.SsrClient.form~E005Async~E004false'
  + '~E005FocusInfo~E004~E005Hash~E004~E005DomChanged~E004false~E005IsDirty~E004false'
  + '~E003~E002ResponseData~E004delta~E003~E002~E003';

// First roundtrip after launch: report the viewport and trigger the deferred
// render, so the year/term/date controls come into being.
function renderQueue(launchUrl) {
  return 'ClientInspector_Notify~E002Id~E004WD01~E005Data~E004'
    + 'ClientWidth~003A390px~003BClientHeight~003A844px~003BScreenWidth~003A390px~003BScreenHeight~003A844px'
    + '~003BScreenOrientation~003Aportrait~003BThemedTableRowHeight~003A33px~003BThemedFormLayoutRowHeight~003A32px'
    + '~003BDeviceType~003APHONE~003BDocumentDomain~003Asvkm.ac.in~003BClientURL~003A' + escVal(launchUrl)
    + '~E003~E002ResponseData~E004delta~E005EnqueueCardinality~E004single~E003~E002~E003'
    + '~E001ClientInspector_Notify~E002Id~E004WD02~E005Data~E004ThemedTableRowHeight~003A25px'
    + '~E003~E002ResponseData~E004delta~E005EnqueueCardinality~E004single~E003~E002~E003'
    + '~E001LoadingPlaceHolder_Load~E002Id~E004_loadingPlaceholder_~E003~E002ResponseData~E004delta'
    + '~E005ClientAction~E004submit~E003~E002~E003'
    + formRequest;
}

// The client re-states its URL at the head of each later roundtrip.
function clientUrl(launchUrl) {
  return 'ClientInspector_Notify~E002Id~E004WD01~E005Data~E004ClientURL~003A' + escVal(launchUrl)
    + '~E003~E002ResponseData~E004delta~E005EnqueueCardinality~E004single~E003~E002~E003';
}

// A sequence of combo-box selects; the last one submits, the rest enqueue.
function comboQueue(launchUrl, selects) {
  let q = clientUrl(launchUrl);
  for (const { id, key, submit } of selects) {
    q += `~E001ComboBox_Select~E002Id~E004${id}~E005Key~E004${key}~E005ByEnter~E004false`
      + '~E003~E002ResponseData~E004delta'
      + (submit ? '~E005ClientAction~E004submit' : '~E005EnqueueCardinality~E004single')
      + '~E003~E002~E003';
  }
  return q + formRequest;
}

// The two dates, then the download button.
function dateDownloadQueue(launchUrl, from, to, ids) {
  const input = (id, v) => `~E001InputField_Change~E002Id~E004${id}~E005Value~E004${v}`
    + '~E003~E002ResponseData~E004delta~E005EnqueueCardinality~E004single~E005Delay~E004full~E003~E002~E003';
  return clientUrl(launchUrl)
    + input(ids.dateFrom, from) + input(ids.dateTo, to)
    + `~E001Button_Press~E002Id~E004${ids.downloadButton}~E003~E002ResponseData~E004delta`
    + '~E005ClientAction~E004submit~E003~E002~E003'
    + formRequest;
}

async function roundtrip(app, queue, label) {
  const res = await sendEvents(app, queue);
  if (res.status !== 200) {
    throw new PortalError('portal_changed', `Event roundtrip (${label}) returned ${res.status}.`);
  }
  return String(res.data ?? '');
}

function checkControls(html, ids, when) {
  for (const id of ids) {
    if (!html.includes(`"${id}"`)) {
      throw new PortalError('portal_changed',
        `Control ${id} missing ${when}; ZSVKM_STUDENT_ATTENDANCE2 layout changed.`);
    }
  }
}

async function selectYear(app, yearKey) {
  const html = await roundtrip(app, comboQueue(app.launchUrl, [
    { id: CONTROLS.yearCombo, key: yearKey, submit: true },
  ]), 'year');
  checkControls(html, [CONTROLS.semesterCombo, CONTROLS.reportTypeCombo], 'after year select');
  return html;
}

// Picks the academic year and semester. `wanted` null = the current semester:
// today's academic year, odd semester in June–October, even otherwise. A
// number = that semester, in whichever year lists it.
async function pickSemester(app, years, wanted, today) {
  if (wanted == null) {
    const currentYear = academicYearStartFor(today);
    // Early in June the portal may not list the new year yet; then the latest
    // listed year's last semester is the newest report there is.
    const listed = years.find((y) => y.startYear === currentYear);
    const year = listed ?? years[years.length - 1];
    const sems = parseSemesterOptions(await selectYear(app, year.key));
    if (sems.length === 0) {
      throw new PortalError('portal_changed', `No semesters listed for ${year.startYear}.`);
    }
    const wantOdd = isOddSemesterSeason(today);
    const bySeason = sems.find((o) => (o.semester % 2 === 1) === wantOdd);
    const pick = listed && bySeason
      ? bySeason
      : sems.reduce((a, b) => (b.semester > a.semester ? b : a));
    return { semester: pick.semester, semesterKey: pick.key, academicYearStart: year.startYear };
  }

  // Semesters I–II are usually in the first listed year, III–IV the second, and
  // so on; try that year first, then the rest newest first.
  const guess = Math.floor((wanted + 1) / 2) - 1;
  const first = years[guess];
  const order = [...(first ? [first] : []), ...[...years].reverse().filter((y) => y !== first)];
  for (const year of order) {
    const sems = parseSemesterOptions(await selectYear(app, year.key));
    const hit = sems.find((o) => o.semester === wanted);
    if (hit) return { semester: wanted, semesterKey: hit.key, academicYearStart: year.startYear };
  }
  throw new PortalError('semester_unavailable',
    `Semester ${wanted} is not listed on the portal for this student.`);
}

// Renders the form, picks year + semester + "Detail Report", fills the
// semester's window, presses download; the response hands back a one-time
// ~wd_key link to the PDF.
async function requestPdf(app, wanted, today) {
  // The form renders progressively: launch → shell, render → year combo,
  // pick year → semester + report-type combos appear, pick "Detail Report" →
  // the date range appears. So guard each control against the step that first
  // exposes it, not all of them up front.
  const render = await sendEvents(app, renderQueue(app.launchUrl));
  if (render.status !== 200) {
    throw new PortalError('portal_changed', `Initial render returned ${render.status}.`);
  }
  const renderHtml = String(render.data ?? '');
  checkControls(renderHtml, [CONTROLS.yearCombo], 'after render');
  const years = parseYearOptions(renderHtml);
  if (years.length === 0) {
    throw new PortalError('portal_changed', 'No academic years listed after render.');
  }
  const detailKey = parseOptions(renderHtml).find((o) => /detail/i.test(o.label))?.key
    ?? DETAIL_REPORT_KEY;

  const picked = await pickSemester(app, years, wanted, today);
  const window = semesterWindow(picked.semester, picked.academicYearStart, today);
  if (!window) {
    throw new PortalError('not_started', `Semester ${picked.semester} has not started yet.`);
  }

  const afterTerm = await roundtrip(app, comboQueue(app.launchUrl, [
    { id: CONTROLS.semesterCombo, key: picked.semesterKey, submit: false },
    { id: CONTROLS.reportTypeCombo, key: detailKey, submit: true },
  ]), 'term');
  checkControls(afterTerm, [CONTROLS.dateFrom, CONTROLS.dateTo, CONTROLS.downloadButton],
    'after term select');

  const from = formatPortalDate(window.from);
  const to = formatPortalDate(window.to);
  const last = await roundtrip(app, dateDownloadQueue(app.launchUrl, from, to, CONTROLS), 'download');

  // The link lives in the delta with HTML-entity-escaped slashes and &amp;
  // query separators, so decode before matching the literal app path.
  const xml = decodeEntities(last);
  const link = xml.match(new RegExp(
    `${APP_PATH.replaceAll('/', '\\/')}[^"'<>\\s]*~wd_key[^"'<>\\s]*${PDF_NAME}[^"'<>\\s]*`, 'i'))?.[0];
  if (!link) {
    throw new PortalError('no_pdf',
      'Download produced no PDF link (window with no lectures, or flow changed).');
  }
  return {
    pdfUrl: new URL(link, WD_BASE).toString(),
    semester: picked.semester,
    window: { from, to },
  };
}

// One attempt from an authenticated session: open a fresh Web Dynpro app
// instance, drive it, download the PDF. Kept separate so a transient glitch
// can be retried on a new app instance without logging in again.
async function navigateLaunchFetch(home, jar, wanted, today) {
  const navUrl = findAttendanceNavUrl(home);
  const navHtml = await navigateToApp(home, navUrl, jar);
  const app = await launchApp(navHtml, jar);
  const { pdfUrl, semester, window } = await requestPdf(app, wanted, today);
  const res = await request('get', pdfUrl, {
    jar,
    headers: { Accept: 'application/pdf,text/html', Referer: app.launchUrl },
    responseType: 'arraybuffer',
  });
  const bytes = Buffer.from(res.data);
  if (res.status !== 200 || bytes.subarray(0, 4).toString('latin1') !== '%PDF') {
    throw new PortalError('no_pdf', `PDF fetch returned status ${res.status}.`);
  }
  return { bytes, semester, window, pdfUrl };
}

// Downloads one semester's report: the current one when `semester` is null,
// else that semester. Dates follow the semester calendar (semesterWindow).
export async function fetchSemesterReport(username, password, { semester = null } = {}) {
  const today = istToday();
  const jar = makeJar();
  const home = await portalLogin(username, password, jar);
  try {
    return await navigateLaunchFetch(home, jar, semester, today);
  } catch (err) {
    // Retry at most ONCE, and only on a transient portal glitch (a partial
    // render / a 500 on an event roundtrip). The retry reuses the SAME login —
    // no second sign-in — and just opens a fresh Web Dynpro app instance, after
    // a short, slightly randomised pause so it reads like a person reopening
    // the page rather than a script hammering. A rejected password is NEVER
    // retried (that would risk locking the student's account), nor is an
    // answer the portal gave on purpose.
    const final = ['invalid_credentials', 'semester_unavailable', 'not_started'];
    if (!(err instanceof PortalError) || final.includes(err.code)) throw err;
    await new Promise((r) => setTimeout(r, 2000 + Math.floor(Math.random() * 2500)));
    return navigateLaunchFetch(home, jar, semester, today);
  }
}
