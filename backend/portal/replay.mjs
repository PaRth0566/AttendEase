// Live end-to-end proof of the portal replay: logs in with the credentials in
// backend/.env, walks to the attendance app, downloads the PDF, parses it with
// the Node port of the app parser, and prints a summary. The PDF is written to
// backend/portal/last-report.pdf (gitignored) for inspection and as a parser
// fixture — the production nightly flow never keeps it.
//
// Usage (from backend/):  node portal/replay.mjs [--semester N]
// Without --semester it fetches the current semester. Dates always follow the
// semester calendar (odd Jun–Oct, even Nov–Mar).

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import dotenv from 'dotenv';
import { fetchSemesterReport, PortalError } from './client.mjs';
import { parseAttendancePdf } from './pdf-parser.mjs';

dotenv.config();

const here = path.dirname(fileURLToPath(import.meta.url));

function argValue(flag) {
  const i = process.argv.indexOf(flag);
  return i > 0 ? process.argv[i + 1] : undefined;
}

const username = process.env.PORTAL_USERNAME;
const password = process.env.PORTAL_PASSWORD;
if (!username || !password) {
  console.error('Set PORTAL_USERNAME and PORTAL_PASSWORD in backend/.env first.');
  process.exit(2);
}

const semesterArg = argValue('--semester');
const semester = semesterArg == null ? null : Number.parseInt(semesterArg, 10);
if (semesterArg != null && !(semester >= 1)) {
  console.error('--semester takes a number, e.g. --semester 1');
  process.exit(2);
}

console.log(`[replay] semester ${semester ?? 'current'}`);
try {
  const t0 = Date.now();
  const report = await fetchSemesterReport(username, password, { semester });
  console.log(`[replay] got Semester ${report.semester} PDF (${report.window.from} → ${report.window.to}): `
    + `${report.bytes.length} bytes in ${((Date.now() - t0) / 1000).toFixed(1)}s`);

  const outPath = path.join(here, 'last-report.pdf');
  fs.writeFileSync(outPath, report.bytes);
  console.log(`[replay] saved ${outPath}`);

  const parsed = await parseAttendancePdf(report.bytes);
  console.log('[replay] parsed:', JSON.stringify({
    name: parsed.name,
    semester: parsed.semester,
    course: parsed.course,
    period: `${parsed.startDate} → ${parsed.endDate}`,
    subjects: parsed.subjects.length,
    records: parsed.attendanceRecords.length,
    skippedRows: parsed.skippedRows,
    stats: Object.fromEntries(
      Object.entries(parsed.subjectStats).map(([k, v]) => [k, `${v.attended}/${v.total}`]),
    ),
  }, null, 2));
  process.exit(0);
} catch (err) {
  if (err instanceof PortalError) {
    console.error(`[replay] FAILED (${err.code}): ${err.message}`);
  } else {
    console.error('[replay] FAILED:', err);
  }
  process.exit(1);
}
