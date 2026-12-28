import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../utils/calculation_utils.dart' show meetsTarget;
import '../utils/calculation_utils.dart' as calc;
import 'pdf_words.dart';

/// One subject's line in the exported attendance report.
class ReportSubjectRow {
  const ReportSubjectRow({
    required this.name,
    required this.attended,
    required this.total,
    required this.requiredPercent,
  });

  final String name;

  /// Lectures marked present.
  final int attended;

  /// Conducted lectures counted over the report's period (present + absent).
  /// Zero means the period holds no conducted lecture for this subject at all.
  final int total;

  final double requiredPercent;

  double get percent => total == 0 ? 0 : (attended / total) * 100;

  /// Same test the on-screen report applies, so the PDF and the screen can never
  /// disagree about which subjects count as met.
  bool get isOnTrack => meetsTarget(percent, requiredPercent);

  /// Lectures that can still be missed while staying at or above
  /// [requiredPercent] — the mirror of [lecturesToAttend].
  int get lecturesToSpare =>
      calc.lecturesToSpare(attended, total, requiredPercent);

  /// Lectures that must be attended consecutively to climb back to
  /// [requiredPercent].
  int get lecturesToAttend =>
      calc.lecturesToAttend(attended, total, requiredPercent);
}

/// One calendar month of the report's period.
class ReportMonth {
  const ReportMonth({
    required this.month,
    required this.attended,
    required this.total,
  });

  /// Any day in it.
  final DateTime month;
  final int attended;
  final int total;

  double get percent => calc.calculatePercentage(attended, total);
}

/// Everything the exported PDF needs beyond the subject rows.
class ReportMeta {
  const ReportMeta({
    required this.periodKind,
    required this.periodLabel,
    required this.semester,
    this.collegeType = 'degree',
    this.term,
    this.overallRequiredPercent,
    this.studentName = '',
    this.course = '',
    this.year = '',
    this.generatedAt,
  });

  /// What kind of period the figures cover — "Semester", "Term", or "Date range".
  final String periodKind;

  /// The period itself: "Semester 5", "FYJC", or "12 Jan – 3 Mar 2026".
  final String periodLabel;

  /// Whether the figures stop short of today, as a picked range's do. What can
  /// still be missed follows from the whole term, never from a slice of it, so
  /// such a report says how much was missed instead.
  bool get isSlice => periodKind == 'Date range';

  final int semester;
  final String collegeType;
  final String? term;
  final double? overallRequiredPercent;
  final String studentName;
  final String course;
  final String year;

  /// Injectable so a test can assert on a fixed stamp.
  final DateTime? generatedAt;
}

/// The report's palette.
///
/// Deliberately narrow: one brand blue for structure, one green and one red that
/// carry pass/fail meaning and nothing else, and a grey ramp for the rest.
/// Decorative colour is most of what made the previous layout read as a web page
/// pasted into a document.
class _Ink {
  static final brand = PdfColor.fromInt(0xFF2563EB);

  static final good = PdfColor.fromInt(0xFF15803D);
  static final goodWash = PdfColor.fromInt(0xFFDCFCE7);
  static final bad = PdfColor.fromInt(0xFFB91C1C);
  static final badWash = PdfColor.fromInt(0xFFFEE2E2);

  static final ink = PdfColor.fromInt(0xFF0F172A);
  static final body = PdfColor.fromInt(0xFF334155);
  static final muted = PdfColor.fromInt(0xFF64748B);
  static final faint = PdfColor.fromInt(0xFF94A3B8);
  static final rule = PdfColor.fromInt(0xFFE2E8F0);
  static final ruleSoft = PdfColor.fromInt(0xFFF1F5F9);
  static final wash = PdfColor.fromInt(0xFFF8FAFC);
}

/// The color for Junior College subject progress bars.
///
/// For Junior College, subject percentages are informational only.
/// All subject progress bars reflect ONLY the overall Junior attendance status:
/// - GREEN if overall attendance >= 75%
/// - RED if overall attendance < 75%
PdfColor juniorSubjectBarColor({
  required double overallPercent,
  double requiredPercent = 75.0,
}) {
  final isSafe = overallPercent >= (requiredPercent - 1e-9);
  return isSafe ? _Ink.good : _Ink.bad;
}

@visibleForTesting
PdfColor get reportColorGood => _Ink.good;

@visibleForTesting
PdfColor get reportColorBad => _Ink.bad;

@visibleForTesting
PdfColor get reportColorBrand => _Ink.brand;

class _ReportFonts {
  const _ReportFonts(this.regular, this.bold, this.letters, this.logo);

  final pw.Font regular;
  final pw.Font bold;

  /// The bold face's file, for [PdfWordBook].
  final ByteData letters;
  final pw.ImageProvider logo;
}

/// The bundled Inter faces, loaded once per process.
///
/// Helvetica — the pdf package's default — is a large part of why an exported
/// document looks like a fax. Inter is already bundled for the app itself, so
/// matching the on-screen report costs only this load.
_ReportFonts? _cachedFonts;

Future<_ReportFonts> _loadFonts() async {
  final cached = _cachedFonts;
  if (cached != null) return cached;

  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Inter-Regular.ttf'),
  );
  // SemiBold rather than Bold as the bold face: at 9pt body sizes Inter Bold
  // reads as shouting next to Regular, and every emphasised run in this document
  // is short (a name, a percentage, a caption).
  final letters = await rootBundle.load('assets/fonts/Inter-SemiBold.ttf');
  final logo = await rootBundle.load('assets/icon/app_icon_small.png');
  return _cachedFonts = _ReportFonts(
    regular,
    pw.Font.ttf(letters),
    letters,
    pw.MemoryImage(logo.buffer.asUint8List()),
  );
}

/// The target percentage most subjects share, for the one headline comparison.
///
/// Every per-subject verdict still uses that subject's own target; this only
/// backs the sentence that summarises the whole report.
double dominantTarget(List<ReportSubjectRow> rows) {
  if (rows.isEmpty) return 75;
  final counts = <double, int>{};
  for (final r in rows) {
    counts[r.requiredPercent] = (counts[r.requiredPercent] ?? 0) + 1;
  }
  var best = rows.first.requiredPercent;
  var bestCount = 0;
  counts.forEach((value, count) {
    // Ties break upward: the stricter target is the safer thing to print.
    if (count > bestCount || (count == bestCount && value > best)) {
      best = value;
      bestCount = count;
    }
  });
  return best;
}

const double _pageMargin = 38;

/// A small uppercase, letter-spaced label over a hairline.
///
/// Sections are separated by type and space rather than by boxes — a bordered
/// card inside a bordered page inside a bordered table is what made the old
/// layout feel cramped.
pw.Widget _sectionLabel(String text) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Text(
        text.toUpperCase(),
        style: pw.TextStyle(
          fontSize: 8,
          color: _Ink.muted,
          letterSpacing: 1.4,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
      pw.SizedBox(height: 5),
      pw.Container(height: 0.8, color: _Ink.rule),
    ],
  );
}

/// A caption above its value, for the identity strip under the title.
pw.Widget _metaPair(String label, PdfWords value, PdfWordBook words) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        label.toUpperCase(),
        style: pw.TextStyle(
          fontSize: 7,
          color: _Ink.faint,
          letterSpacing: 1.1,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
      pw.SizedBox(height: 3),
      pw.ConstrainedBox(
        constraints: pw.BoxConstraints(maxWidth: value.width),
        child: words.show(value),
      ),
    ],
  );
}

/// How the student's own words are set where they appear. The document asks for
/// each twice, once to have it drawn and once to place it.
PdfWords _metaWords(String text) =>
    (text: text, size: 9.5, color: _Ink.ink, width: 235);
PdfWords _subjectWords(String text, {bool isJunior = false}) =>
    (text: text, size: 9.5, color: _Ink.ink, width: isJunior ? 250 : 210);
PdfWords _behindWords(String text) =>
    (text: text, size: 8.5, color: _Ink.ink, width: 240);

/// A thin horizontal meter with a tick at the required percentage.
///
/// The tick is the point of it: a bare percentage says nothing about whether it
/// clears the bar, and this puts the bar literally on the page. Painted directly
/// rather than composed, because the pdf package has no fractional-width box and
/// the fill width is only known once the row's column width is resolved.
@visibleForTesting
class ReportMeter extends pw.Widget {
  ReportMeter({
    required this.value,
    this.target,
    required this.color,
    this.height = 5,
  });

  /// Fraction of 1.
  final double value;

  /// Fraction of 1. Drawn only when non-null and strictly inside the track.
  final double? target;

  final PdfColor color;
  final double height;

  @override
  void layout(
    pw.Context context,
    pw.BoxConstraints constraints, {
    bool parentUsesSize = false,
  }) {
    box = PdfRect.fromPoints(
      PdfPoint.zero,
      PdfPoint(constraints.maxWidth.isFinite ? constraints.maxWidth : 0, height),
    );
  }

  @override
  void paint(pw.Context context) {
    super.paint(context);

    final b = box!;
    final r = b.height / 2;
    final v = value.clamp(0.0, 1.0);

    context.canvas
      ..drawRRect(b.left, b.bottom, b.width, b.height, r, r)
      ..setFillColor(_Ink.ruleSoft)
      ..fillPath();

    // A rounded fill narrower than its own corner radius paints as a lens rather
    // than a bar, so anything under one full cap is squared off instead.
    final fill = b.width * v;
    if (fill > 0.1) {
      if (fill >= b.height) {
        context.canvas.drawRRect(b.left, b.bottom, fill, b.height, r, r);
      } else {
        context.canvas.drawRect(b.left, b.bottom, fill, b.height);
      }
      context.canvas
        ..setFillColor(color)
        ..fillPath();
    }

    if (target != null) {
      final t = target!.clamp(0.0, 1.0);
      if (t > 0 && t < 1) {
        const w = 1.2;
        context.canvas
          ..drawRect(
            b.left + b.width * t - w / 2,
            b.bottom - 1.5,
            w,
            b.height + 3,
          )
          ..setFillColor(_Ink.ink)
          ..fillPath();
      }
    }
  }
}

typedef _Meter = ReportMeter;

/// Renders the attendance report PDF.
///
/// [rows] is drawn in the order given. The report screen hands them over worst
/// percentage first, which is the order that makes the document useful read
/// top-down — the subjects that need action are on the first screenful.
Future<Uint8List> buildAttendanceReportPdf({
  required ReportMeta meta,
  required List<ReportSubjectRow> rows,
  List<ReportMonth> months = const [],
}) async {
  final fonts = await _loadFonts();
  final generatedAt = meta.generatedAt ?? DateTime.now();

  var attended = 0;
  var conducted = 0;
  for (final r in rows) {
    attended += r.attended;
    conducted += r.total;
  }
  final overall = conducted == 0 ? 0.0 : (attended / conducted) * 100;
  final isJunior = meta.collegeType == 'junior';
  // The overall target the app itself uses, so that the two never disagree. It
  // is not the one for each subject: 71% can be enough for every subject and
  // still too little overall.
  final target =
      meta.overallRequiredPercent ?? (isJunior ? 75.0 : dominantTarget(rows));
  final counted = rows.where((r) => r.total > 0).toList();
  final behind = counted.where((r) => !r.isOnTrack).toList();
  // Subjects without a lecture have nothing to say, so they come last.
  rows = [...counted, ...rows.where((r) => r.total == 0)];
  final words = await PdfWordBook.of([
    for (final text in [meta.studentName, meta.course, meta.year])
      _metaWords(text.trim()),
    for (final r in rows) _subjectWords(r.name, isJunior: isJunior),
    for (final r in behind) _behindWords(r.name),
  ], fonts.letters);

  final doc = pw.Document(
    title: 'Attendance Report — ${meta.periodLabel}',
    author: meta.studentName.isEmpty ? 'AttendEase' : meta.studentName,
    creator: 'AttendEase',
    subject: 'Attendance summary for ${meta.periodLabel}',
    theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold)
        .copyWith(
          defaultTextStyle: pw.TextStyle(
            font: fonts.regular,
            fontNormal: fonts.regular,
            fontBold: fonts.bold,
            fontSize: 9.5,
            color: _Ink.body,
            lineSpacing: 1.5,
          ),
        ),
  );

  final identity = _identityStrip(meta, words);

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(_pageMargin),
      // The masthead belongs to page 1 only — repeating a title block on every
      // page is what makes a two-page export feel like two documents. Page 2+
      // gets the slim running head instead.
      header: (ctx) => ctx.pageNumber == 1
          ? pw.SizedBox.shrink()
          : _runningHead(meta),
      footer: (ctx) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 14),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Generated by AttendEase from records on this device.',
              style: pw.TextStyle(fontSize: 7, color: _Ink.faint),
            ),
            pw.Text(
              'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
              style: pw.TextStyle(fontSize: 7, color: _Ink.faint),
            ),
          ],
        ),
      ),
      build: (context) => [
        _masthead(meta, generatedAt, fonts.logo),
        if (identity != null) ...[
          pw.SizedBox(height: 12),
          identity,
        ],
        pw.SizedBox(height: 18),
        _headline(
          overall: overall,
          target: target,
          attended: attended,
          conducted: conducted,
          subjectCount: counted.length,
          behindCount: behind.length,
          isJunior: isJunior,
          isSlice: meta.isSlice,
        ),
        if (!isJunior && behind.isNotEmpty) ...[
          pw.SizedBox(height: 10),
          _actionNote(behind, words, isSlice: meta.isSlice),
        ],
        pw.SizedBox(height: 18),
        _sectionLabel('Subject breakdown'),
        pw.SizedBox(height: 9),
        if (rows.isEmpty)
          pw.Text(
            'No subjects are recorded for this period.',
            style: pw.TextStyle(fontSize: 9, color: _Ink.muted),
          )
        else
          isJunior
              ? _buildJuniorTable(
                  rows,
                  barColor: juniorSubjectBarColor(
                    overallPercent: overall,
                    requiredPercent: target,
                  ),
                  words: words,
                )
              : _buildDegreeTable(rows, words: words, isSlice: meta.isSlice),
        if (months.where((m) => m.total > 0).length > 1) ...[
          pw.SizedBox(height: 18),
          // On the next page whole, rather than its heading here and its bars
          // there.
          pw.Inseparable(child: _monthByMonth(months, target)),
        ],
        pw.SizedBox(height: 16),
        pw.Inseparable(child: _notes()),
      ],
    ),
  );

  return doc.save();
}

/// A pill carrying a verdict. [ok] null means "no data to judge" — a subject the
/// period holds no conducted lecture for is not failing, and colouring it red
/// (which a bare 0% comparison would) is simply wrong.
pw.Widget _chip(String text, {required bool? ok, double fontSize = 7.5}) {
  final PdfColor fg = ok == null ? _Ink.muted : (ok ? _Ink.good : _Ink.bad);
  final PdfColor bg = ok == null
      ? _Ink.ruleSoft
      : (ok ? _Ink.goodWash : _Ink.badWash);

  return pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 2.5),
    decoration: pw.BoxDecoration(
      color: bg,
      borderRadius: pw.BorderRadius.circular(3),
    ),
    child: pw.Text(
      text.toUpperCase(),
      style: pw.TextStyle(
        fontSize: fontSize,
        letterSpacing: 0.5,
        fontWeight: pw.FontWeight.bold,
        color: fg,
      ),
    ),
  );
}


/// One figure in the at-a-glance strip: number over caption.
///
/// Both sizes are deliberately restrained. At 17pt the widest value here
/// ("157 / 206") overran its quarter of the strip and wrapped into its own
/// caption; captions are kept to one word for the same reason.
pw.Widget _statItem(String value, String caption, {PdfColor? color}) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        value,
        maxLines: 1,
        style: pw.TextStyle(
          fontSize: 14,
          fontWeight: pw.FontWeight.bold,
          color: color ?? _Ink.ink,
        ),
      ),
      pw.SizedBox(height: 3),
      pw.Text(
        caption.toUpperCase(),
        maxLines: 1,
        style: pw.TextStyle(
          fontSize: 6.6,
          letterSpacing: 0.8,
          color: _Ink.muted,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
    ],
  );
}

/// Splits [items] with hairline vertical rules instead of boxing each one.
pw.Widget _statStrip(List<pw.Widget> items) {
  final children = <pw.Widget>[];
  for (var i = 0; i < items.length; i++) {
    if (i > 0) {
      children.add(
        pw.Container(
          width: 0.8,
          height: 26,
          color: _Ink.rule,
          margin: const pw.EdgeInsets.symmetric(horizontal: 10),
        ),
      );
    }
    children.add(pw.Expanded(child: items[i]));
  }
  return pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: children,
  );
}

/// The masthead: wordmark left, period right, one rule under both.
///
/// A full-bleed blue slab was the loudest thing on the old page and carried no
/// information; a rule does the same job of saying "this is the top" without
/// spending a quarter of the sheet on it.
pw.Widget _masthead(
  ReportMeta meta,
  DateTime generatedAt,
  pw.ImageProvider logo,
) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Image(logo, height: 30),
              pw.SizedBox(width: 9),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Attendance Report',
                    style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      color: _Ink.ink,
                      letterSpacing: -0.2,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'AttendEase',
                    style: pw.TextStyle(
                      fontSize: 8.5,
                      color: _Ink.brand,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                meta.periodLabel,
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                  color: _Ink.ink,
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                '${meta.periodKind}  ·  generated '
                '${DateFormat('d MMM yyyy').format(generatedAt)}',
                style: pw.TextStyle(fontSize: 8, color: _Ink.faint),
              ),
            ],
          ),
        ],
      ),
      pw.SizedBox(height: 10),
      pw.Container(height: 1.4, color: _Ink.ink),
    ],
  );
}

/// The identity strip. Rendered only for the fields the profile actually holds —
/// printing "Course: —" three times is worse than printing nothing.
pw.Widget? _identityStrip(ReportMeta meta, PdfWordBook words) {
  final isJunior = meta.collegeType == 'junior';
  final effectiveTerm = meta.term?.isNotEmpty == true
      ? meta.term!
      : (meta.semester == 2 ? 'SYJC' : 'FYJC');

  final pairs = <pw.Widget>[
    if (meta.studentName.trim().isNotEmpty)
      _metaPair('Student', _metaWords(meta.studentName.trim()), words),
    if (meta.course.trim().isNotEmpty)
      _metaPair('Course', _metaWords(meta.course.trim()), words),
    if (meta.year.trim().isNotEmpty)
      _metaPair('Year', _metaWords(meta.year.trim()), words),
    // Otherwise the heading has said it already.
    if (meta.isSlice)
      isJunior
          ? _metaPair('Term', _metaWords(effectiveTerm), words)
          : _metaPair('Semester', _metaWords('${meta.semester}'), words),
  ];
  if (pairs.isEmpty) return null;

  // Onto a second line where a long name or course needs it, instead of off the
  // edge of the paper.
  return pw.Wrap(spacing: 26, runSpacing: 9, children: pairs);
}

/// The headline: overall percentage, the meter it sits on, and the four figures
/// that qualify it.
pw.Widget _headline({
  required double overall,
  required double target,
  required int attended,
  required int conducted,
  required int subjectCount,
  required int behindCount,
  bool isJunior = false,
  bool isSlice = false,
}) {
  final ok = meetsTarget(overall, target);
  final accent = ok ? _Ink.good : _Ink.bad;
  final gap = overall - target;

  // Square corners, and the accent as a genuine left border rather than a
  // stretched child bar: the pdf package rejects a non-uniform border once a
  // radius is involved, and a stretch-aligned Row has no finite height to
  // stretch to inside a MultiPage. A flat-edged wash panel with a rule down its
  // left side is also the more editorial of the two looks.
  return pw.Container(
    padding: const pw.EdgeInsets.fromLTRB(14, 14, 16, 15),
    decoration: pw.BoxDecoration(
      color: _Ink.wash,
      border: pw.Border(left: pw.BorderSide(color: accent, width: 2.5)),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'OVERALL ATTENDANCE',
                  style: pw.TextStyle(
                    fontSize: 7,
                    letterSpacing: 1.2,
                    color: _Ink.muted,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      conducted == 0 ? '—' : overall.toStringAsFixed(1),
                      style: pw.TextStyle(
                        fontSize: 34,
                        fontWeight: pw.FontWeight.bold,
                        color: conducted == 0 ? _Ink.faint : accent,
                        lineSpacing: 0,
                      ),
                    ),
                    if (conducted > 0)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(bottom: 4, left: 1),
                        child: pw.Text(
                          '%',
                          style: pw.TextStyle(
                            fontSize: 14,
                            fontWeight: pw.FontWeight.bold,
                            color: accent,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(width: 20),
            pw.Expanded(
              child: pw.Padding(
                padding: const pw.EdgeInsets.only(top: 6),
                child: isJunior
                    ? _statStrip([
                        _statItem('$attended / $conducted', 'attended'),
                        _statItem('${conducted - attended}', 'missed'),
                        _statItem('${calc.targetLabel(target)}%', 'required'),
                        _statItem(
                          ok ? 'MET' : 'BELOW',
                          'status',
                          color: ok ? _Ink.good : _Ink.bad,
                        ),
                      ])
                    : _statStrip([
                        _statItem('$attended / $conducted', 'attended'),
                        _statItem('${conducted - attended}', 'missed'),
                        _statItem('${calc.targetLabel(target)}%', 'target'),
                        _statItem(
                          '${subjectCount - behindCount} / $subjectCount',
                          'subjects met',
                          color: behindCount > 0 ? _Ink.bad : _Ink.good,
                        ),
                      ]),
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 13),
        _Meter(
          value: conducted == 0 ? 0 : overall / 100,
          target: target / 100,
          color: accent,
          height: 6,
        ),
        pw.SizedBox(height: 6),
        pw.Text(
          _standing(
            attended: attended,
            conducted: conducted,
            target: target,
            gap: gap,
            goal: isJunior ? 'overall requirement' : 'overall target',
            isSlice: isSlice,
          ),
          style: pw.TextStyle(fontSize: 8.5, color: _Ink.body),
        ),
      ],
    ),
  );
}

/// The headline in a sentence: how far from the target, and what follows.
String _standing({
  required int attended,
  required int conducted,
  required double target,
  required double gap,
  required String goal,
  required bool isSlice,
}) {
  if (conducted == 0) {
    return 'No lectures were conducted in this period, so there is nothing to '
        'measure yet.';
  }
  final ok = gap >= -1e-9;
  final points = gap.abs().toStringAsFixed(1);
  final where = '${calc.targetLabel(target)}% $goal';
  final standing = points == '0.0'
      ? '${ok ? 'Right on' : 'Just short of'} the $where.'
      : ok
      ? '$points points above the $where.'
      : '$points points short of the $where.';
  if (isSlice) return '$standing This report covers the chosen dates only.';

  String lectures(int n) => n == 1 ? 'lecture' : '$n lectures';
  final spare = calc.lecturesToSpare(attended, conducted, target);
  final need = calc.lecturesToAttend(attended, conducted, target);
  if (!ok) {
    return need == 0
        ? standing
        : '$standing Attending the next ${lectures(need)} in a row reaches it.';
  }
  return spare == 0
      ? '$standing The next lecture cannot be missed.'
      : '$standing The next ${lectures(spare)} can be missed without falling '
            'below it.';
}

/// Attendance in each month, against the overall target.
///
/// One percentage for a whole term hides which way it is going, and that is the
/// first thing a parent or a mentor asks.
pw.Widget _monthByMonth(List<ReportMonth> months, double target) {
  const double height = 58;
  // Further back than a year there is no room, and little to learn.
  final shown = months.length > 12
      ? months.sublist(months.length - 12)
      : months;
  final format = DateFormat(
    shown.first.month.year == shown.last.month.year ? 'MMM' : "MMM ''yy",
  );
  pw.Widget bar(ReportMonth m) {
    final held = m.total > 0;
    final color = !held
        ? _Ink.rule
        : meetsTarget(m.percent, target)
        ? _Ink.good
        : _Ink.bad;
    return pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.SizedBox(
          height: height + 12,
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.end,
            children: [
              pw.Text(
                held ? '${m.percent.round()}%' : '—',
                style: pw.TextStyle(
                  fontSize: 8,
                  color: held ? color : _Ink.faint,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Container(
                width: 26,
                height: held ? (height * m.percent / 100).clamp(1.5, height) : 1.5,
                decoration: pw.BoxDecoration(
                  color: color,
                  borderRadius: const pw.BorderRadius.vertical(
                    top: pw.Radius.circular(3),
                  ),
                ),
              ),
            ],
          ),
        ),
        pw.Container(height: 0.8, color: _Ink.rule),
        pw.SizedBox(height: 4),
        pw.Text(
          format.format(m.month),
          style: pw.TextStyle(
            fontSize: 7.5,
            color: _Ink.body,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 1),
        pw.Text(
          held ? '${m.attended} / ${m.total}' : 'none held',
          style: pw.TextStyle(fontSize: 7, color: _Ink.faint),
        ),
      ],
    );
  }

  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      _sectionLabel('Month by month'),
      pw.SizedBox(height: 10),
      pw.Row(
        // A few months stay together on the left; a whole year fills the page.
        children: [
          for (final m in shown)
            shown.length > 6
                ? pw.Expanded(child: bar(m))
                : pw.SizedBox(width: 72, child: bar(m)),
        ],
      ),
      pw.SizedBox(height: 7),
      pw.Text(
        'Green months met the ${calc.targetLabel(target)}% overall target and red '
        'ones did not.',
        style: pw.TextStyle(fontSize: 7.5, color: _Ink.muted),
      ),
    ],
  );
}

/// What the figures leave out, and what they are not.
pw.Widget _notes() => pw.Text(
  'Counts lectures marked present or absent. Lectures not updated on SAP yet, and '
  'ones that were not conducted, are left out. This is the student’s own record, '
  'not an official document: check it against the college’s.',
  style: pw.TextStyle(fontSize: 7.5, color: _Ink.muted, lineSpacing: 1.5),
);

final _juniorBreakdownColumns = <int, pw.TableColumnWidth>{
  0: const pw.FlexColumnWidth(3.8), // subject + meter
  1: const pw.FlexColumnWidth(1.2), // attended
  2: const pw.FlexColumnWidth(1.2), // conducted
  3: const pw.FlexColumnWidth(1.4), // attendance
};

@visibleForTesting
pw.Widget buildJuniorTable(
  List<ReportSubjectRow> rows, {
  required PdfColor barColor,
}) => _buildJuniorTable(rows, barColor: barColor, words: PdfWordBook.plain);

@visibleForTesting
pw.Widget buildDegreeTable(
  List<ReportSubjectRow> rows, {
  bool isSlice = false,
}) => _buildDegreeTable(rows, words: PdfWordBook.plain, isSlice: isSlice);

pw.Widget _buildJuniorTable(
  List<ReportSubjectRow> rows, {
  required PdfColor barColor,
  required PdfWordBook words,
}) {
  return pw.Table(
    columnWidths: _juniorBreakdownColumns,
    children: [
      pw.TableRow(
        repeat: true,
        decoration: pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: _Ink.ink, width: 0.9),
          ),
        ),
        children: [
          _headCell('Subject'),
          _headCell('Attended', align: pw.TextAlign.center),
          _headCell('Conducted', align: pw.TextAlign.center),
          _headCell('Attendance', align: pw.TextAlign.right),
        ],
      ),
      for (var i = 0; i < rows.length; i++)
        _juniorBreakdownRow(
          rows[i],
          shade: i.isOdd,
          barColor: barColor,
          words: words,
        ),
    ],
  );
}

pw.TableRow _juniorBreakdownRow(
  ReportSubjectRow r, {
  required bool shade,
  required PdfColor barColor,
  required PdfWordBook words,
}) {
  final hasData = r.total > 0;

  pw.Widget cell(pw.Widget child, {bool right = false}) => pw.Padding(
    padding: pw.EdgeInsets.fromLTRB(0, 7, right ? 0 : 8, 7),
    child: child,
  );

  return pw.TableRow(
    decoration: shade ? pw.BoxDecoration(color: _Ink.wash) : null,
    verticalAlignment: pw.TableCellVerticalAlignment.middle,
    children: [
      cell(
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            words.show(_subjectWords(r.name, isJunior: true)),
            pw.SizedBox(height: 4),
            _Meter(
              value: hasData ? r.percent / 100 : 0,
              target: null,
              color: barColor,
              height: 3.5,
            ),
          ],
        ),
      ),
      cell(
        pw.Text(
          hasData ? '${r.attended}' : '—',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            fontSize: 9,
            color: hasData ? _Ink.body : _Ink.faint,
          ),
        ),
      ),
      cell(
        pw.Text(
          hasData ? '${r.total}' : '—',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            fontSize: 9,
            color: hasData ? _Ink.body : _Ink.faint,
          ),
        ),
      ),
      cell(
        right: true,
        pw.Text(
          hasData ? '${r.percent.toStringAsFixed(1)}%' : '—',
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            fontSize: 10,
            color: hasData ? _Ink.ink : _Ink.faint,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ),
    ],
  );
}

pw.Widget _buildDegreeTable(
  List<ReportSubjectRow> rows, {
  required PdfWordBook words,
  required bool isSlice,
}) {
  return pw.Table(
    columnWidths: _breakdownColumns,
    children: [
      pw.TableRow(
        repeat: true,
        decoration: pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: _Ink.ink, width: 0.9),
          ),
        ),
        children: [
          _headCell('Subject'),
          _headCell('Attended', align: pw.TextAlign.center),
          _headCell('Actual', align: pw.TextAlign.center),
          _headCell('Target', align: pw.TextAlign.center),
          _headCell(isSlice ? 'Missed' : 'Next step', align: pw.TextAlign.right),
        ],
      ),
      for (var i = 0; i < rows.length; i++)
        _breakdownRow(rows[i], shade: i.isOdd, words: words, isSlice: isSlice),
    ],
  );
}

/// Column widths for the breakdown table, shared by its header and its rows.
final _breakdownColumns = <int, pw.TableColumnWidth>{
  0: const pw.FlexColumnWidth(3.4), // subject + meter
  1: const pw.FlexColumnWidth(0.95), // attended / conducted
  2: const pw.FlexColumnWidth(0.8), // percentage
  3: const pw.FlexColumnWidth(0.7), // target
  4: const pw.FlexColumnWidth(2.15), // what to do next
};

pw.Widget _headCell(String text, {pw.TextAlign align = pw.TextAlign.left}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.fromLTRB(0, 0, 8, 6),
    child: pw.Text(
      text.toUpperCase(),
      textAlign: align,
      style: pw.TextStyle(
        fontSize: 6.8,
        letterSpacing: 0.9,
        color: _Ink.muted,
        fontWeight: pw.FontWeight.bold,
      ),
    ),
  );
}

/// One subject's row.
///
/// The name carries its own meter, so the eye can rank ten subjects without
/// reading ten numbers — that ranking is the thing the old all-green table could
/// not express at all. The last column says what to *do*, which is the only
/// column a student actually acts on.
pw.TableRow _breakdownRow(
  ReportSubjectRow r, {
  required bool shade,
  required PdfWordBook words,
  required bool isSlice,
}) {
  final hasData = r.total > 0;
  final ok = hasData ? r.isOnTrack : null;
  final accent = !hasData ? _Ink.faint : (r.isOnTrack ? _Ink.good : _Ink.bad);

  pw.Widget cell(pw.Widget child, {bool right = false}) => pw.Padding(
    padding: pw.EdgeInsets.fromLTRB(0, 7, right ? 0 : 8, 7),
    child: child,
  );

  final String action;
  if (!hasData) {
    action = 'No lectures held';
  } else if (isSlice) {
    final missed = r.total - r.attended;
    action = missed == 0 ? 'None' : '$missed missed';
  } else if (r.isOnTrack) {
    final spare = r.lecturesToSpare;
    action = spare == 0 ? 'Miss none' : 'Can miss $spare';
  } else {
    final need = r.lecturesToAttend;
    action = need == 0 ? 'Attend all' : 'Attend $need in a row';
  }

  return pw.TableRow(
    decoration: shade ? pw.BoxDecoration(color: _Ink.wash) : null,
    verticalAlignment: pw.TableCellVerticalAlignment.middle,
    children: [
      cell(
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            words.show(_subjectWords(r.name)),
            pw.SizedBox(height: 4),
            _Meter(
              value: hasData ? r.percent / 100 : 0,
              target: r.requiredPercent / 100,
              color: accent,
              height: 3.5,
            ),
          ],
        ),
      ),
      cell(
        pw.Text(
          hasData ? '${r.attended} / ${r.total}' : '—',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            fontSize: 9,
            color: hasData ? _Ink.body : _Ink.faint,
          ),
        ),
      ),
      cell(
        pw.Text(
          hasData ? '${r.percent.toStringAsFixed(1)}%' : '—',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            fontSize: 10,
            color: accent,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ),
      cell(
        pw.Text(
          '${calc.targetLabel(r.requiredPercent)}%',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 8.5, color: _Ink.muted),
        ),
      ),
      cell(
        right: true,
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.end,
          children: [
            pw.Flexible(
              child: pw.Text(
                action,
                textAlign: pw.TextAlign.right,
                maxLines: 1,
                style: pw.TextStyle(
                  fontSize: 8,
                  color: hasData ? _Ink.body : _Ink.faint,
                ),
              ),
            ),
            pw.SizedBox(width: 6),
            _chip(
              !hasData ? 'n/a' : (r.isOnTrack ? 'on track' : 'at risk'),
              ok: ok,
            ),
          ],
        ),
      ),
    ],
  );
}

/// The running head on continuation pages, so a printed page 2 still says what
/// it belongs to.
pw.Widget _runningHead(ReportMeta meta) {
  return pw.Container(
    margin: const pw.EdgeInsets.only(bottom: 16),
    padding: const pw.EdgeInsets.only(bottom: 6),
    decoration: pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: _Ink.rule, width: 0.8)),
    ),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          'AttendEase  ·  Attendance Report',
          style: pw.TextStyle(
            fontSize: 7.5,
            color: _Ink.muted,
            letterSpacing: 0.6,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.Text(
          meta.periodLabel,
          style: pw.TextStyle(fontSize: 7.5, color: _Ink.faint),
        ),
      ],
    ),
  );
}

/// Named subjects that need action, as a sentence rather than a table to re-read.
///
/// Capped: past a handful of names the line stops informing and starts wrapping,
/// and the table above already holds the full list.
pw.Widget _actionNote(
  List<ReportSubjectRow> behind,
  PdfWordBook words, {
  required bool isSlice,
}) {
  const shown = 4;
  final rest = behind.length - shown;

  return pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.fromLTRB(11, 9, 11, 10),
    decoration: pw.BoxDecoration(
      color: _Ink.badWash,
      borderRadius: pw.BorderRadius.circular(4),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          behind.length == 1
              ? '1 SUBJECT BELOW TARGET'
              : '${behind.length} SUBJECTS BELOW TARGET',
          style: pw.TextStyle(
            fontSize: 7,
            letterSpacing: 1.1,
            color: _Ink.bad,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 5),
        pw.Wrap(
          spacing: 16,
          runSpacing: 4,
          crossAxisAlignment: pw.WrapCrossAlignment.center,
          children: [
            for (final r in behind.take(shown))
              pw.Row(
                mainAxisSize: pw.MainAxisSize.min,
                children: [
                  pw.ConstrainedBox(
                    constraints: const pw.BoxConstraints(maxWidth: 240),
                    child: words.show(_behindWords(r.name)),
                  ),
                  pw.SizedBox(width: 5),
                  pw.Text(
                    '${r.percent.toStringAsFixed(1)}%',
                    style: pw.TextStyle(
                      fontSize: 8.5,
                      color: _Ink.bad,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
            if (rest > 0)
              pw.Text(
                'and $rest more',
                style: pw.TextStyle(fontSize: 8.5, color: _Ink.body),
              ),
          ],
        ),
        if (!isSlice) ...[
          pw.SizedBox(height: 5),
          pw.Text(
            'The “next step” column below says what each one needs.',
            style: pw.TextStyle(fontSize: 8, color: _Ink.body),
          ),
        ],
      ],
    ),
  );
}
