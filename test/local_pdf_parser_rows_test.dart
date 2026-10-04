// End-to-end row parsing: real PDFs in, every lecture row out.
//
// Each case is a way the parser used to drop or misread rows without saying
// so, leaving a student's numbers short of the portal's:
//
//   * a subject whose name opens with a digit ("3D Animation") lost every row;
//   * a bare "NC", "Present" or "Absent" status was not recognised;
//   * cells the text extractor glued together ("…AMP", "12Data Structures")
//     dropped the row, or worse, filed it under a fragment like "Lab";
//   * nothing counted the rows that were skipped.

import 'package:attend_ease/services/local_pdf_parser.dart';
import 'package:attend_ease/services/web_report_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const _subjects = [
  'Data Structures',
  'Operating Systems',
  'Database Management Systems and Applications Laboratory',
  'Applied Mathematics-IV',
  'Engineering Physics 1 Lab',
];
const _statuses = ['P', 'A', 'P', 'NU', 'P', 'P', 'A', 'Attendance Granted'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _clock(int h) => '${h > 12 ? h - 12 : h}:20:00 ${h < 12 ? 'AM' : 'PM'}';

/// Sr No, course, date, start, end, status — five lectures a day.
List<List<String>> _rows(int n) => [
  for (var i = 0; i < n; i++)
    [
      '${i + 1}',
      _subjects[i % 5],
      () {
        final d = DateTime(2026, 8, 3).add(Duration(days: i ~/ 5));
        return '${_months[d.month - 1]} ${d.day}, ${d.year}';
      }(),
      _clock(9 + i % 5),
      _clock(10 + i % 5),
      _statuses[i % _statuses.length],
    ],
];

Future<Map<String, dynamic>> _parse(pw.Document doc) async =>
    LocalPdfParser.extractAttendanceFromPdf(await doc.save());

pw.Document _lines(List<String> lines) => pw.Document()
  ..addPage(
    pw.Page(
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('Attendance Report NEEL DOLIA Student Name'),
          for (final l in lines) pw.Text(l),
        ],
      ),
    ),
  );

List<Map<String, dynamic>> _records(Map<String, dynamic> data) => [
  for (final r in data['attendanceRecords'] as List)
    Map<String, dynamic>.from(r as Map),
];

void main() {
  test('a multi-page table with repeated headers reads every row', () async {
    const n = 120;
    final doc = pw.Document()
      ..addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          header: (c) => pw.Text('Page ${c.pageNumber} of ${c.pagesCount}'),
          build: (_) => [
            pw.Row(children: [pw.Text('NEEL DOLIA'), pw.Text('Student Name')]),
            pw.Row(
              children: [
                pw.Text('2026-2027, Semester V'),
                pw.Text('Academic Year & Academic Session'),
              ],
            ),
            pw.Row(
              children: [
                pw.Text('Bachelor of Science (Computer Science)'),
                pw.Text('Program Name'),
              ],
            ),
            pw.Text('From 01.08.2026 to 30.09.2026'),
            pw.TableHelper.fromTextArray(
              headers: [
                'Sr No.', 'Course Name', 'Lecture Date',
                'Start Time', 'End Time', 'Attendance Status',
              ],
              data: _rows(n),
              // Narrow enough that the long names wrap onto two lines.
              columnWidths: {
                0: const pw.FixedColumnWidth(30),
                1: const pw.FixedColumnWidth(150),
              },
            ),
          ],
        ),
      );
    final data = await _parse(doc);
    final recs = _records(data);

    expect(recs, hasLength(n));
    expect(data['skippedRows'], 0);
    expect(data['subjects'], _subjects);
    expect(data['course'], 'Bachelor of Science (Computer Science)');
    expect(data['semesterNumber'], 5);
    // "Attendance Granted" is present; NU stays NU.
    final expected = {'P': 0, 'A': 0, 'NU': 0};
    for (final r in _rows(n)) {
      final s = r[5] == 'Attendance Granted' ? 'P' : r[5];
      expected[s] = expected[s]! + 1;
    }
    for (final e in expected.entries) {
      expect(recs.where((r) => r['status'] == e.key), hasLength(e.value));
    }
  });

  test('cells glued together still read, under the right subject', () async {
    final rows = _rows(20);
    final data = await _parse(
      _lines([
        // Sr No into name, name into date, end time into status.
        for (final r in rows) '${r[0]}${r[1]}${r[2]} ${r[3]} ${r[4]}${r[5]}',
      ]),
    );
    expect(_records(data), hasLength(20));
    expect(data['subjects'], _subjects);
    expect(data['skippedRows'], 0);
  });

  test('a status glued to the next Sr No ends at the digit', () async {
    final rows = _rows(10);
    final data = await _parse(
      _lines([
        rows.map((r) => '${r[0]} ${r[1]} ${r[2]} ${r[3]} ${r[4]} ${r[5]}').join(''),
      ]),
    );
    expect(_records(data), hasLength(10));
  });

  test('a name that opens with a digit, and every status spelling', () async {
    final data = await _parse(
      _lines([
        '1 3D Animation Aug 3, 2026 9:20:00 AM 10:20:00 AM P',
        '2 3D Animation Aug 4, 2026 9:20:00 AM 10:20:00 AM NC',
        '3 Data Structures Aug 4, 2026 11:20:00 AM 12:20:00 PM Not Conducted',
        '4 Data Structures Aug 5, 2026 11:20:00 AM 12:20:00 PM Present',
        '5 Data Structures Aug 6, 2026 11:20:00 AM 12:20:00 PM Absent',
        '6 Intro to 2D Design Aug 6, 2026 2:00:00 PM 3:00:00 PM A',
        '7 Intro to 2D Design Aug 7, 2026 2:00:00 PM 3:00:00 PM AG',
      ]),
    );
    final recs = _records(data);
    expect(data['subjects'], ['3D Animation', 'Data Structures', 'Intro to 2D Design']);
    expect(recs.map((r) => r['status']), ['P', 'NC', 'NC', 'P', 'A', 'A', 'P']);
    expect(data['skippedRows'], 0);
  });

  test('a row that cannot be read is counted, a footer date is not', () async {
    final data = await _parse(
      _lines([
        '1 Data Structures Aug 3, 2026 9:20:00 AM 10:20:00 AM P',
        '2 Data Structures Aug 4, 2026 9:20:00 AM 10:20:00 AM XYZ',
        '3 Data Structures Aug 5, 2026 9:20:00 AM 10:20:00 AM A',
        'Generated on Sep 30, 2026 10:15:00 AM',
      ]),
    );
    expect(_records(data), hasLength(2));
    expect(data['skippedRows'], 1);
  });

  test('without a program label the fallback does not read "Name" as M.E', () async {
    final data = await _parse(
      _lines(['1 Data Structures Aug 3, 2026 9:20:00 AM 10:20:00 AM P']),
    );
    expect(data['course'], isNot('me'));
  });

  test('the web report keeps the skipped count through storage', () {
    final r = WebReport.fromJson({
      'subjects': const [],
      'lectures': const [],
      'skipped': 3,
    });
    expect(r.skippedRows, 3);
    expect(WebReport.fromJson(r.toJson()).skippedRows, 3);
    expect(r.copyWith(termEnd: '2026-12-01').skippedRows, 3);
    expect(WebReport.fromJson({'subjects': const [], 'lectures': const []}).skippedRows, 0);
  });
}
