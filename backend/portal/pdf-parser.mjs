// Node port of lib/services/local_pdf_parser.dart. The nightly auto-refresh
// parses PDFs on the server, so this must reproduce the Dart parser's output
// exactly — same regexes, same precedence, same tie-breaking — or a student
// would see different numbers after a server refresh than after a manual
// import. Any behaviour change here must be mirrored there and vice versa.
//
// Two pieces were not ported: `compute()` (an isolate detail) and the
// Syncfusion text extractor (replaced by pdf.js). Everything downstream of
// "one long string of collapsed page text" is a direct translation.

import { getDocument } from 'pdfjs-dist/legacy/build/pdf.mjs';

export class ParseError extends Error {
  constructor(message) {
    super(message);
    this.name = 'ParseError';
  }
}

// ── text extraction ───────────────────────────────────────────────────────────

async function extractPdfText(bytes) {
  const task = getDocument({
    data: new Uint8Array(bytes),
    isEvalSupported: false,
    disableFontFace: true,
    verbosity: 0,
  });
  const doc = await task.promise;
  try {
    let out = '';
    for (let p = 1; p <= doc.numPages; p++) {
      const page = await doc.getPage(p);
      const content = await page.getTextContent();
      // The Dart parser collapses all whitespace anyway, so items are simply
      // space-joined; the regexes tolerate cells the extractor glues together.
      out += content.items.map((it) => it.str).join(' ') + ' ';
    }
    return out;
  } finally {
    await task.destroy();
  }
}

// ── patterns (ported verbatim; see the Dart source for the reasoning) ────────

const datePattern =
  '(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\\w*\\.?\\s+\\d{1,2},?\\s+\\d{4}';

const dateTimeStatusRe = new RegExp(
  `(${datePattern})`
  + '\\s+(\\d{1,2}:\\d{2}(?::\\d{2})?\\s*[AP]M)'
  + '\\s*\\d{1,2}:\\d{2}(?::\\d{2})?\\s*[AP]M'
  + '\\s*(Attendance\\s+Granted|Not\\s+Conducted|Cancelled|Present|Absent'
  + '|AG|NU|NC|P|A)(?![A-Za-z])',
  'gi',
);

const rowShapeRe = new RegExp(
  `${datePattern}`
  + '\\s*\\d{1,2}:\\d{2}(?::\\d{2})?\\s*[AP]M'
  + '\\s*\\d{1,2}:\\d{2}(?::\\d{2})?\\s*[AP]M',
  'gi',
);

const srNoCandidateRe = /(?:^|\s)\d{1,4}(?=\s|[A-Za-z])/g;

const courseNameRe = /^(?:[A-Za-z.]|\d+[A-Za-z])[A-Za-z0-9 .+#&()\-/,'’]*$/;

const headerPhraseRe = new RegExp(
  '\\b(sr\\s*no|course\\s+name|start\\s+time|end\\s+time|lecture\\s+date'
  + '|attendance\\s+report|student\\s+name|academic\\s+session|program\\s+name)\\b',
  'i',
);

const headerWords = new Set([
  'sr', 'no', 'no.', 'course', 'name', 'date', 'start', 'end', 'time',
  'attendance', 'page', 'of', 'status', 'am', 'pm', 'lecture', 'total',
]);

const maxCourseNameLength = 80;

const romanSemesters = {
  I: 1, II: 2, III: 3, IV: 4, V: 5, VI: 6,
  VII: 7, VIII: 8, IX: 9, X: 10, XI: 11, XII: 12,
};

const maxSemester = 12;

const semesterLabelFirstRe = new RegExp(
  '\\bSem(?:ester)?\\b[\\s.:\\-]*(?<!\\d)([IVX]{1,4}|\\d{1,2})(?![\\d.\\-/])',
  'gi',
);

const semesterValueFirstRe = new RegExp(
  '(?<!\\d)([IVX]{1,4}|\\d{1,2})(?![\\d.\\-/])'
  + '(?:st|nd|rd|th)?[\\s.:\\-]*\\bSem(?:ester)?\\b',
  'gi',
);

const fyjcRe =
  /(?:^|[^A-Za-z0-9])(?:F[\s.\-\/]*Y[\s.\-\/]*J[\s.\-\/]*C|f[\s.\-\/]*y[\s.\-\/]*j[\s.\-\/]*c)(?:[\s.\-\/]|(?=[^a-z])|$)/;

const syjcRe =
  /(?:^|[^A-Za-z0-9])(?:S[\s.\-\/]*Y[\s.\-\/]*J[\s.\-\/]*C|s[\s.\-\/]*y[\s.\-\/]*j[\s.\-\/]*c)(?:[\s.\-\/]|(?=[^a-z])|$)/;

const hscRe = /(?:^|[^A-Za-z0-9])H[\s.\-]*S[\s.\-]*C(?:[\s.\-]|(?=[^a-z])|$)/;

const monthMap = {
  jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6,
  jul: 7, aug: 8, sep: 9, sept: 9, oct: 10, nov: 11, dec: 12,
  january: 1, february: 2, march: 3, april: 4, june: 6, july: 7,
  august: 8, september: 9, october: 10, november: 11, december: 12,
};

// ── helpers ───────────────────────────────────────────────────────────────────

function courseNameFrom(between) {
  let best = null;
  for (const m of between.matchAll(srNoCandidateRe)) {
    const name = between.slice(m.index + m[0].length).trim();
    if (name.length < 2 || name.length > maxCourseNameLength) continue;
    if (!courseNameRe.test(name)) continue;
    const lower = name.toLowerCase();
    if (headerWords.has(lower)) continue;
    if (headerPhraseRe.test(name)) continue;
    if (best === null || name.length > best.length) best = name;
  }
  return best;
}

export function semesterTokenValue(raw) {
  const token = raw.replace(/^[^A-Za-z0-9]+|[^A-Za-z0-9]+$/g, '');
  if (!token) return null;
  if (/^\d{1,2}$/.test(token)) {
    const value = parseInt(token, 10);
    return value >= 1 && value <= maxSemester ? value : null;
  }
  return romanSemesters[token.toUpperCase()] ?? null;
}

function eachMatch(text, re) {
  const out = [];
  for (const m of text.matchAll(re)) out.push(m);
  return out;
}

export function extractSemesterNumber(text) {
  for (const re of [semesterLabelFirstRe, semesterValueFirstRe]) {
    re.lastIndex = 0;
    for (const m of eachMatch(text, re)) {
      const value = semesterTokenValue(m[1]);
      if (value != null) return value;
    }
  }
  return null;
}

export function semesterNumberFrom(raw) {
  return extractSemesterNumber(raw) ?? semesterTokenValue(raw);
}

export function extractJuniorCollegeTerm(text) {
  if (fyjcRe.test(text)) return 'FYJC';
  if (syjcRe.test(text)) return 'SYJC';
  return null;
}

export function detectCollegeType(text) {
  if (extractJuniorCollegeTerm(text) != null) return 'junior';
  if (extractSemesterNumber(text) != null) return 'degree';
  if (hscRe.test(text)) return 'junior';
  return null;
}

function toIsoDate(raw) {
  const parts = raw.split(/[\s,]+/);
  if (parts.length >= 3) {
    const month = monthMap[parts[0].toLowerCase().replaceAll('.', '')];
    const day = parseInt(parts[1].replaceAll(',', ''), 10);
    const year = parseInt(parts[parts.length - 1], 10);
    if (month != null && Number.isInteger(day) && Number.isInteger(year)) {
      if (day < 1 || day > 31 || year < 1900 || year > 2200) return null;
      const probe = new Date(Date.UTC(year, month - 1, day));
      if (probe.getUTCFullYear() !== year
        || probe.getUTCMonth() !== month - 1
        || probe.getUTCDate() !== day) return null;
      const p2 = (n) => String(n).padStart(2, '0');
      return `${p2(year).padStart(4, '0')}-${p2(month)}-${p2(day)}`;
    }
  }
  return null;
}

function timeToMinutes(timeStr) {
  try {
    const parts = timeStr.trim().split(/\s+/);
    if (parts.length === 0) return 0;
    const timeParts = parts[0].split(':');
    if (timeParts.length === 0) return 0;
    let hours = parseInt(timeParts[0], 10);
    let minutes = timeParts.length > 1 ? parseInt(timeParts[1], 10) : 0;
    if (parts.length > 1) {
      const ampm = parts[1].toUpperCase();
      if (ampm.includes('PM') && hours < 12) hours += 12;
      if (ampm.includes('AM') && hours === 12) hours = 0;
    }
    return hours * 60 + minutes;
  } catch {
    return 0;
  }
}

// ── core parse (input: the collapsed whole-document text) ────────────────────

export function parseReportText(rawText) {
  const text = rawText.replace(/\s+/g, ' ').trim();

  const records = [];
  const stats = {};
  const subjects = new Set();
  let studentName = '';
  let course = '';
  let year = '';
  let semester = '';
  let semesterNumber = null;
  let startDate = '';
  let endDate = '';
  let collegeType = null;
  let term = null;
  let skippedRows = 0;

  // ── metadata ──
  const nameExact = /Attendance Report\s+(.+?)Student Name/i.exec(text);
  if (nameExact) {
    studentName = nameExact[1].trim();
  } else {
    const nameMatch = /\b([A-Z][A-Z]+(?:\s+[A-Z][A-Z]+)+)\b/.exec(text);
    if (nameMatch) studentName = nameMatch[1].trim();
  }

  const yearMatch = /(\d{4}\s*-\s*\d{4})/.exec(text);
  if (yearMatch) year = yearMatch[1].replaceAll(' ', '');

  const juniorTerm = extractJuniorCollegeTerm(text);
  semesterNumber = extractSemesterNumber(text);

  if (juniorTerm != null) {
    collegeType = 'junior';
    term = juniorTerm;
    semester = '';
    semesterNumber = null;
  } else if (semesterNumber != null) {
    collegeType = 'degree';
    term = null;
    semester = `Semester ${semesterNumber}`;
  } else if (hscRe.test(text)) {
    collegeType = 'junior';
    term = null;
    semester = '';
    semesterNumber = null;
  } else {
    collegeType = null;
    term = null;
    semester = '';
  }

  const beforeProgramLabel = /Academic Session\s+(.+?)Program Name/i
    .exec(text)?.[1].trim().replace(/^\d{4}\s*-\s*\d{4}(?:\s*,\s*|\s+|$)/, '');
  const afterProgramLabel = /Program Name\s+([A-Za-z0-9 .+#&()\-/,’]+?)(?=\s*(?:Attendance Report Duration|From\b|\d{2}[.\-/]\d{2}[.\-/]\d{4}|$))/i
    .exec(text)?.[1].trim();
  function isProgramValue(value) {
    return Boolean(value && /[A-Za-z]/.test(value) &&
      !/^(?:\d{4}\s*-\s*\d{4}|(?:semester|academic|attendance|from|FYJC|SYJC)\b|[IVX]+\s+semester\b)/i.test(value));
  }
  if (isProgramValue(beforeProgramLabel)) {
    course = beforeProgramLabel;
  } else if (isProgramValue(afterProgramLabel)) {
    course = afterProgramLabel;
  } else {
    const progMatch = new RegExp(
      '\\b((?:Bachelor|Master|B\\.?\\s*(?:Sc|Tech|E|A|Com)\\b|M\\.?\\s*(?:Sc|Tech|E|A|Com)\\b'
      + '|H\\.?\\s*S\\.?\\s*C\\.?[^,\\n\\r]*?)'
      + '(?:\\w|\\s)*?(?:\\([^)]+\\))?)',
      'i',
    ).exec(text);
    if (progMatch) course = progMatch[1].trim();
  }

  const dateSpanMatch = new RegExp(
    'From\\s+(\\d{2})[.\\-\\/](\\d{2})[.\\-\\/](\\d{4})\\s+to\\s+'
    + '(\\d{2})[.\\-\\/](\\d{2})[.\\-\\/](\\d{4})',
    'i',
  ).exec(text);
  if (dateSpanMatch) {
    startDate = `${dateSpanMatch[3]}-${dateSpanMatch[2]}-${dateSpanMatch[1]}`;
    endDate = `${dateSpanMatch[6]}-${dateSpanMatch[5]}-${dateSpanMatch[4]}`;
  }

  // ── attendance rows ──
  const allMatches = eachMatch(text, dateTimeStatusRe);
  let lastEnd = 0;
  const seenKeys = new Set();
  const dateCounts = {};
  skippedRows = Math.max(0, eachMatch(text, rowShapeRe).length - allMatches.length);

  for (const m of allMatches) {
    const dateStr = m[1].trim();
    const timeStr = m[2].trim();
    const rawStatus = m[3].toUpperCase().replace(/\s+/g, ' ');
    let status;
    if (rawStatus === 'AG' || rawStatus === 'ATTENDANCE GRANTED' || rawStatus === 'PRESENT') {
      status = 'P';
    } else if (rawStatus === 'ABSENT') {
      status = 'A';
    } else if (rawStatus === 'CANCELLED' || rawStatus === 'NOT CONDUCTED') {
      status = 'NC';
    } else {
      status = rawStatus;
    }
    if (!['P', 'A', 'NU', 'NC'].includes(status)) continue;

    const between = text.slice(lastEnd, m.index).trim();
    lastEnd = m.index + m[0].length;

    const courseName = courseNameFrom(between);
    if (courseName == null) {
      skippedRows++;
      continue;
    }

    const isoDate = toIsoDate(dateStr);
    if (isoDate == null) {
      skippedRows++;
      continue;
    }

    const key = `${courseName}|${isoDate}|${timeStr}`;
    if (seenKeys.has(key)) continue;
    seenKeys.add(key);

    const dateCountKey = `${courseName}|${isoDate}`;
    dateCounts[dateCountKey] = (dateCounts[dateCountKey] ?? 0) + 1;
    const count = dateCounts[dateCountKey];
    const finalDate = count > 1 ? `${isoDate}_${count}` : isoDate;

    subjects.add(courseName);
    records.push({ date: finalDate, subject: courseName, status, time: timeStr });
    if (status === 'P' || status === 'A') {
      stats[courseName] ??= { attended: 0, total: 0 };
      stats[courseName].total += 1;
      if (status === 'P') stats[courseName].attended += 1;
    }
  }

  if (records.length === 0) {
    throw new ParseError(
      'No attendance records found in this PDF. '
      + 'Please make sure you are uploading the correct attendance report from the SAP Portal.',
    );
  }

  const inferredTimetable = inferWeeklyTimetable(records);

  return {
    name: studentName,
    year,
    semester,
    semesterNumber,
    course,
    startDate,
    endDate,
    subjects: [...subjects],
    subjectStats: stats,
    attendanceRecords: records,
    inferredTimetable,
    collegeType,
    term,
    skippedRows,
  };
}

// ── weekly timetable reconstruction (ported 1:1 from the Dart original) ───────

export function inferWeeklyTimetable(records) {
  const out = {};
  for (const [day, slots] of inferWeeklySlots(records)) {
    out[String(day)] = slots.map((s) => s.subject);
  }
  return out;
}

function parseIsoDay(baseDate) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(baseDate);
  if (!m) return null;
  const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  if (Number.isNaN(d.getTime())) return null;
  // Dart DateTime.weekday is Monday=1…Sunday=7.
  return ((d.getUTCDay() + 6) % 7) + 1;
}

export function inferWeeklySlots(records) {
  // weekday -> date -> bucket -> lectures in that period
  const byDay = new Map();
  for (const r of records) {
    if (r.status === 'NC') continue;
    const subject = (r.subject ?? '').trim();
    if (!subject) continue;
    const baseDate = (r.date ?? '').split('_')[0];
    const weekday = parseIsoDay(baseDate);
    if (weekday == null) continue;
    const time = (r.time ?? '').trim();
    const minute = timeToMinutes(time);
    const bucket = Math.floor((minute + 2) / 5) * 5;
    if (!byDay.has(weekday)) byDay.set(weekday, new Map());
    const dates = byDay.get(weekday);
    if (!dates.has(baseDate)) dates.set(baseDate, new Map());
    const buckets = dates.get(baseDate);
    if (!buckets.has(bucket)) buckets.set(bucket, []);
    buckets.get(bucket).push({ subject, time, minute });
  }

  const out = new Map();
  for (const day of [...byDay.keys()].sort((a, b) => a - b)) {
    const dates = byDay.get(day);
    const sorted = [...dates.keys()].sort();
    const recent3 = sorted.slice(sorted.length <= 3 ? 0 : -3);
    const last6 = sorted.slice(sorted.length <= 6 ? 0 : -6);
    const needRecent = recent3.length < 2 ? recent3.length : 2;

    const latest = sorted[sorted.length - 1];

    const subjectsAt = (d, b) =>
      [...(dates.get(d).get(b) ?? [])].map((s) => s.subject).sort();
    const taughtOn = (d, subject) => {
      let n = 0;
      for (const list of dates.get(d).values()) {
        for (const s of list) if (s.subject === subject) n++;
      }
      return n;
    };
    const recurs = (subject) =>
      recent3.filter((d) => taughtOn(d, subject) > 0).length >= 2;
    const usual = (subject) => {
      const tally = new Map();
      for (const d of recent3) {
        const n = taughtOn(d, subject);
        if (n > 0) tally.set(n, (tally.get(n) ?? 0) + 1);
      }
      if (tally.size === 0) return 0;
      let best = null;
      for (const e of tally.entries()) {
        if (best === null
          || e[1] > best[1]
          || (e[1] === best[1] && e[0] > best[0])) best = e;
      }
      return best[0];
    };

    const buckets = new Set();
    for (const d of recent3) for (const b of dates.get(d).keys()) buckets.add(b);

    const slots = [];
    for (const b of buckets) {
      const held = sorted.filter((d) => dates.get(d).has(b));
      const heldRecent = recent3.filter((d) => dates.get(d).has(b)).length;
      const steady = held.length >= 2 && heldRecent >= needRecent;
      const justMoved =
        dates.get(latest).has(b) && subjectsAt(latest, b).every(recurs);
      if (!steady && !justMoved) continue;

      const window = last6.filter((d) => dates.get(d).has(b));
      const movedAway = (subject) =>
        !subjectsAt(latest, b).includes(subject)
        && taughtOn(latest, subject) >= usual(subject)
        && usual(subject) > 0;
      const candidates = new Set();
      for (const d of window) {
        for (const s of subjectsAt(d, b)) if (!movedAway(s)) candidates.add(s);
      }
      if (candidates.size === 0) continue;

      const countTally = new Map();
      for (const d of window) {
        const n = dates.get(d).get(b).length;
        countTally.set(n, (countTally.get(n) ?? 0) + 1);
      }
      let count = dates.get(window[window.length - 1]).get(b).length;
      for (const e of countTally.entries()) {
        if (e[1] > (countTally.get(count) ?? 0)) count = e[0];
      }
      const cap = candidates.size > 8 ? 8 : candidates.size;
      count = count < 1 ? 1 : count > cap ? cap : count;

      let chosen;
      const lastA = subjectsAt(window[window.length - 1], b);
      // A slot held only once in the window has no second week to compare;
      // the Dart original guards this the same way (lastTwo is null there).
      const lastB = window.length >= 2 ? subjectsAt(window[window.length - 2], b) : null;
      const sameLastTwo = lastB !== null
        && lastA.length === lastB.length
        && lastA.every((s, i) => s === lastB[i]);
      if (sameLastTwo && lastA.every((s) => candidates.has(s))) {
        chosen = lastA;
      } else {
        const tally = new Map();
        const lastSeen = new Map();
        window.forEach((d, i) => {
          for (const s of subjectsAt(d, b)) {
            if (!candidates.has(s)) continue;
            tally.set(s, (tally.get(s) ?? 0) + 1);
            lastSeen.set(s, i);
          }
        });
        chosen = [...tally.keys()].sort((x, y) => {
          const c = (tally.get(y) ?? 0) - (tally.get(x) ?? 0);
          return c !== 0 ? c : (lastSeen.get(y) ?? 0) - (lastSeen.get(x) ?? 0);
        }).slice(0, count);
      }

      for (const subject of chosen.slice(0, count)) {
        let latestSeen = null;
        for (const d of [...sorted].reverse()) {
          for (const s of dates.get(d).get(b) ?? []) {
            if (s.subject === subject && latestSeen == null) latestSeen = s;
          }
          if (latestSeen != null) break;
        }
        slots.push({
          subject,
          time: latestSeen?.time ?? '',
          minute: latestSeen?.minute ?? b,
        });
      }
    }
    if (slots.length === 0) continue;
    slots.sort((a, b) => a.minute - b.minute);
    out.set(day, slots);
  }
  return out;
}

// ── entry point ───────────────────────────────────────────────────────────────

export async function parseAttendancePdf(bytes) {
  const rawText = await extractPdfText(bytes);
  return parseReportText(rawText);
}
