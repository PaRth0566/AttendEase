// Parser port self-check: synthetic report text shaped like SVKM PDF output,
// asserting the behaviours the Dart original is relied on for. Run with:
//   node --test portal/

import test from 'node:test';
import assert from 'node:assert/strict';
import { parseReportText } from './pdf-parser.mjs';

// Canonical flattened header, the same string the app's own Dart tests use
// (test/local_pdf_parser_test.dart) — an actual report as the text extractor
// flattens it.
const header = (
  'Attendance Report Student Name HARDIK RATHOD '
  + 'Student Number 40721240035 Roll No. C089 '
  + 'Academic Year & Academic Session 2026-2027, Semester V '
  + 'Program Name Bachelor of Science (Computer Science) '
  + 'Attendance Report Duration : From 01.07.2026 to 07.10.2026 '
);

function row(sr, name, date, start, end, status) {
  return `${sr} ${name} ${date} ${start} ${end} ${status} `;
}

test('parses rows, stats and metadata', () => {
  const text = header
    + row(1, 'DBMS', 'Sep 15, 2025', '9:20:00 AM', '10:20:00 AM', 'P')
    + row(2, 'DBMS', 'Sep 16, 2025', '9:20:00 AM', '10:20:00 AM', 'A')
    + row(3, 'Operating Systems', 'Sep 16, 2025', '11:00:00 AM', '12:00:00 PM', 'P')
    + row(4, 'DBMS', 'Sep 17, 2025', '9:20:00 AM', '10:20:00 AM', 'NU')
    + row(5, 'DBMS', 'Sep 18, 2025', '9:20:00 AM', '10:20:00 AM', 'Cancelled');

  const r = parseReportText(text);
  assert.equal(r.name, 'HARDIK RATHOD');
  assert.equal(r.semester, 'Semester 5');
  assert.equal(r.semesterNumber, 5);
  // On this label-first header shape the "between Academic Session and
  // Program Name" rule captures the session tail — the Dart parser's exact
  // behaviour on the same input, which is what this port promises.
  assert.equal(r.course, '2026-2027, Semester V');
  assert.equal(r.startDate, '2026-07-01');
  assert.equal(r.endDate, '2026-10-07');
  assert.equal(r.year, '2026-2027');
  assert.deepEqual(r.subjectStats['DBMS'], { attended: 1, total: 2 });
  assert.equal(r.attendanceRecords.length, 5);
  assert.equal(r.skippedRows, 0);
  // NU and Cancelled stay as records but never enter the stats.
  const statuses = r.attendanceRecords.filter((x) => x.subject === 'DBMS')
    .map((x) => x.status).sort();
  assert.deepEqual(statuses, ['A', 'NC', 'NU', 'P']);
});

test('suffixes a second same-day lecture and drops exact duplicates', () => {
  const text = header
    + row(1, 'DBMS', 'Sep 15, 2025', '9:20:00 AM', '10:20:00 AM', 'P')
    + row(2, 'DBMS', 'Sep 15, 2025', '11:00:00 AM', '12:00:00 PM', 'A')
    + row(1, 'DBMS', 'Sep 15, 2025', '9:20:00 AM', '10:20:00 AM', 'P');

  const r = parseReportText(text);
  const dates = r.attendanceRecords.map((x) => x.date);
  assert.deepEqual(dates, ['2025-09-15', '2025-09-15_2']);
  assert.deepEqual(r.subjectStats['DBMS'], { attended: 1, total: 2 });
});

test('junior college FYJC routing', () => {
  const text = (
    'Attendance Report JANE SMITH Student Name F.Y.J.C Academic Session 2026-2027 '
    + 'H.S.C (Science) Program Name Attendance Report Duration : From 01.06.2026 to 07.10.2026 '
    + row(1, 'Physics', 'Sep 15, 2025', '8:00:00 AM', '9:00:00 AM', 'P')
  );
  const r = parseReportText(text);
  assert.equal(r.collegeType, 'junior');
  assert.equal(r.term, 'FYJC');
  assert.equal(r.semester, '');
  assert.equal(r.semesterNumber, null);
});

test('dates inside the header cannot become the semester', () => {
  const r = parseReportText(
    'Attendance Report From 01.06.2026 to 06.08.2026 '
    + row(1, 'Physics', 'Sep 15, 2025', '8:00:00 AM', '9:00:00 AM', 'P'),
  );
  // No "Semester" label anywhere: nothing may be inferred from the date span.
  assert.equal(r.semesterNumber, null);
});

test('inferWeeklyTimetable reconstructs a stable week', () => {
  const days = [
    ['2026-09-14', '2026-09-21', '2026-09-28'], // Mondays
    ['2026-09-16', '2026-09-23', '2026-09-30'], // Wednesdays
  ];
  const records = [];
  let sr = 1;
  const fmt = (iso) => {
    const [y, m, d] = iso.split('-');
    return `${['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][+m - 1]} ${+d}, ${y}`;
  };
  for (const date of days[0]) {
    records.push(row(sr++, 'DBMS', fmt(date), '9:20:00 AM', '10:20:00 AM', 'P'));
    records.push(row(sr++, 'Operating Systems', fmt(date), '11:00:00 AM', '12:00:00 PM', 'P'));
  }
  for (const date of days[1]) {
    records.push(row(sr++, 'DBMS', fmt(date), '9:20:00 AM', '10:20:00 AM', 'A'));
  }

  const r = parseReportText(header + records.join(''));
  assert.deepEqual(r.inferredTimetable['1'], ['DBMS', 'Operating Systems']);
  assert.deepEqual(r.inferredTimetable['3'], ['DBMS']);
  assert.equal(r.inferredTimetable['2'], undefined);
});
