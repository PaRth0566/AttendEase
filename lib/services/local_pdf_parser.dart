import 'package:flutter/foundation.dart';
import 'pdf_text_reader.dart'
    if (dart.library.js_interop) 'pdf_text_reader_web.dart' as pdf;
import 'timetable_learner.dart';

/// Locally parses an attendance PDF and returns structured data.
///
/// Strategy: instead of trying to match entire rows left-to-right,
/// we anchor from the highly-specific DATE+TIME+TIME+STATUS pattern
/// (which is unique to attendance rows), then look BACKWARDS in the
/// text to find the Sr No. and Course Name.
class LocalPdfParser {
  /// Matches the same course across rows and repeated imports.
  static String subjectNameKey(String name) => subjectKey(name);

  static Future<Map<String, dynamic>> extractAttendanceFromPdf(
    Uint8List bytes,
  ) async {
    return compute(_parse, bytes);
  }

  // ── Pattern: matches the RIGHT side of each attendance row ────────────
  //
  //   <Month Day, Year>  <H:MM:SS AM/PM>  <H:MM:SS AM/PM>  <P|A|AG|NU>
  //
  // Groups: (1) = full date string, (2) = start time, (3) = status
  //
  // The text extractor sometimes drops the space between adjacent cells
  // ("11:00:00 AMP", "P2 Operating Systems"), so the gaps after the start time
  // are optional and the status only has to end at a non-letter. Longer
  // spellings come first so "Absent" is never read as "A".
  static final _dateTimeStatusRe = RegExp(
    '($_datePattern)'
    r'\s+(\d{1,2}:\d{2}(?::\d{2})?\s*[AP]M)' // Capture start time
    r'\s*\d{1,2}:\d{2}(?::\d{2})?\s*[AP]M'
    r'\s*(Attendance\s+Granted|Not\s+Conducted|Cancelled|Present|Absent'
    r'|AG|NU|NC|P|A)(?![A-Za-z])',
    caseSensitive: false,
  );

  static const _datePattern =
      r'(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\w*\.?\s+\d{1,2},?\s+\d{4}';

  /// Anything shaped like a lecture row — a date followed by a start and an
  /// end time — whether or not the full row could be read. The gap between
  /// this count and the rows actually read is what the parser had to skip.
  static final _rowShapeRe = RegExp(
    '$_datePattern'
    r'\s*\d{1,2}:\d{2}(?::\d{2})?\s*[AP]M'
    r'\s*\d{1,2}:\d{2}(?::\d{2})?\s*[AP]M',
    caseSensitive: false,
  );

  // ── Course-name resolution ────────────────────────────────────────────
  //
  // A row's text chunk ends with "<Sr No> <Course Name>". The name is recovered
  // by splitting on Sr No candidates and keeping the longest tail that reads as
  // a clean name — see [_courseNameFrom].

  /// A candidate Sr No: a short digit run bounded by whitespace.
  ///
  /// The trailing lookahead is what makes a time column ineligible — the parts
  /// of "9:20:00 AM" are bounded by ':', never by whitespace or a letter — so a
  /// clock can never be mistaken for a serial number. A letter is allowed
  /// because the extractor can glue the Sr No to the name ("12Data
  /// Structures"); the digit inside a name like "3D Animation" also qualifies,
  /// but the longest-clean rule below then prefers the whole name.
  static final _srNoCandidateRe = RegExp(r'(?:^|\s)\d{1,4}(?=\s|[A-Za-z])');

  static bool _isProgramValue(String? value) =>
      value != null &&
      RegExp(r'[A-Za-z]').hasMatch(value) &&
      !RegExp(
        r'^(?:\d{4}\s*-\s*\d{4}|(?:semester|academic|attendance|from|FYJC|SYJC)\b|[IVX]+\s+semester\b)',
        caseSensitive: false,
      ).hasMatch(value);

  /// A whole course name.
  ///
  /// The leading '.' admits ".NET". Digits and '-' admit "Applied
  /// Mathematics-IV" and "Engineering Physics 1", which the previous
  /// letters-only class silently truncated — and, for two variants of one stem
  /// ("…-III" and "…-IV"), collapsed into a single merged subject with pooled
  /// attendance. ':' is deliberately absent so a stray time cannot validate.
  ///
  /// A name may open with digits only when they run straight into a letter
  /// ("3D Animation"); a bare leading number is a Sr No, not part of a name.
  static final _courseNameRe = RegExp(
    r"^(?:[A-Za-z.]|\d+[A-Za-z])[A-Za-z0-9 .+#&()\-/,'’]*$",
  );

  /// Column-header and metadata-label phrases. Matched as whole-word phrases,
  /// not loose words: "Time" and "Name" are legitimate parts of subject names
  /// ("Real Time Systems"), so blacklisting them individually would drop real
  /// rows. Word-bounded rather than substring, so "Front**end Time** Series"
  /// does not trip the "end time" phrase.
  static final _headerPhraseRe = RegExp(
    r'\b(sr\s*no|course\s+name|start\s+time|end\s+time|lecture\s+date'
    r'|attendance\s+report|student\s+name|academic\s+session|program\s+name)\b',
    caseSensitive: false,
  );

  /// Tails that are a bare header cell rather than a subject.
  static const _headerWords = <String>{
    'sr', 'no', 'no.', 'course', 'name', 'date', 'start', 'end', 'time',
    'attendance', 'page', 'of', 'status', 'am', 'pm', 'lecture', 'total',
  };

  /// The longest a subject name is allowed to be. Real names run well under
  /// this; a run-on past it means the tail has swallowed surrounding banner
  /// text rather than isolating a name.
  static const _maxCourseNameLength = 80;

  /// Extracts the course name from the text chunk preceding a row's
  /// DATE·TIME·TIME·STATUS anchor.
  ///
  /// The chunk ends with `<Sr No> <Course Name>`, so every Sr No candidate
  /// splits it into a possible name. This takes the **longest** tail that still
  /// reads as a clean name.
  ///
  /// Longest-clean rather than rightmost is what handles both failure modes at
  /// once. A page-break banner ("… Page 3 of 12 Sr No. Course Name 45 DBMS")
  /// yields longer tails, but each trips a header phrase or the length ceiling,
  /// leaving "DBMS". A name with an interior digit ("Engineering Physics 1 Lab")
  /// yields a short rightmost tail ("Lab") and a longer clean one, and the
  /// longer wins — a rightmost rule would silently truncate it.
  ///
  /// Returns null when no candidate yields a plausible name, so the caller skips
  /// the row rather than inventing a subject.
  static String? _courseNameFrom(String between) {
    String? best;
    for (final srNo in _srNoCandidateRe.allMatches(between)) {
      final name = between.substring(srNo.end).trim();
      // "C#" and "AI" are real subjects, so the floor is 2. A single stray
      // letter left by a column split is not.
      if (name.length < 2 || name.length > _maxCourseNameLength) continue;
      if (!_courseNameRe.hasMatch(name)) continue;
      final lower = name.toLowerCase();
      if (_headerWords.contains(lower)) continue;
      if (_headerPhraseRe.hasMatch(name)) continue;
      if (best == null || name.length > best.length) best = name;
    }
    return best;
  }

  // ── Semester resolution ───────────────────────────────────────────────
  //
  // In a real SVKM report the semester is not a field of its own — it is the
  // tail of the Academic Session value, written label-first:
  //
  //     Academic Year & Academic Session    2026-2027, Semester V
  //     Program Name                        Bachelor of Science (Computer Science)
  //     Attendance Report Duration :        From 01.06.2026 to 06.08.2026
  //
  // So the reading that matters is "Semester" followed by its value. Both
  // orders are still accepted, because the value-first spelling ("V Semester")
  // does occur, but label-first is tried first since that is what the reports
  // in hand actually use.
  //
  // The one thing that must never happen is taking a digit out of the *middle*
  // of a longer number: "From 01.06.2026" is what previously produced
  // Semester 1. Both patterns below therefore require the captured value to be
  // bounded by a non-digit that is also not a date separator, so no part of
  // "01.06.2026" or "2026-2027" can be read as a semester.

  /// Canonical semester Roman numerals. An explicit table rather than a general
  /// Roman parser, so a token like "MIX" or "CD" cannot become a semester.
  static const _romanSemesters = <String, int>{
    'I': 1, 'II': 2, 'III': 3, 'IV': 4, 'V': 5, 'VI': 6,
    'VII': 7, 'VIII': 8, 'IX': 9, 'X': 10, 'XI': 11, 'XII': 12,
  };

  /// The highest semester treated as real, so a stray number cannot become one.
  static const _maxSemester = 12;

  // Both patterns bound the captured value the same way:
  //
  //   (?<!\d)          not continuing a longer number, so the "26" of
  //                    "2026-2027" cannot be picked up
  //   (?![\d.\-/])     not the head of a date or range, so the "01" of
  //                    "01.06.2026" cannot become Semester 1
  //
  // The date guard belongs only after the value — putting it before would reject
  // the separator the label pattern has just consumed, breaking "Sem-IV".

  /// "Semester V", "Semester: 5", "Sem-IV", "Semester 05".
  ///
  /// `\b` after the label is what keeps a subject called "Seminar" out — there
  /// is no word boundary inside "Seminar".
  static final _semesterLabelFirstRe = RegExp(
    r'\bSem(?:ester)?\b[\s.:\-]*(?<!\d)([IVX]{1,4}|\d{1,2})(?![\d.\-/])',
    caseSensitive: false,
  );

  /// "V Semester", "5th Sem" — the value ahead of the label.
  static final _semesterValueFirstRe = RegExp(
    r'(?<!\d)([IVX]{1,4}|\d{1,2})(?![\d.\-/])'
    r'(?:st|nd|rd|th)?[\s.:\-]*\bSem(?:ester)?\b',
    caseSensitive: false,
  );

  /// Reads the semester number out of a report's header text.
  ///
  /// Returns null when the report names no semester, so the caller can say so
  /// instead of silently importing one term's report on top of another.
  static int? extractSemesterNumber(String text) {
    for (final re in [_semesterLabelFirstRe, _semesterValueFirstRe]) {
      for (final match in re.allMatches(text)) {
        final value = semesterTokenValue(match.group(1)!);
        if (value != null) return value;
      }
    }
    return null;
  }

  /// The semester a single token denotes: "V" → 5, "05" → 5, "5," → 5.
  ///
  /// Null unless the *whole* token is a semester, which is what rejects a date,
  /// an academic session ("2026-2027") and a roll number.
  static int? semesterTokenValue(String raw) {
    final token = raw.replaceAll(
      RegExp(r'^[^A-Za-z0-9]+|[^A-Za-z0-9]+$'),
      '',
    );
    if (token.isEmpty) return null;
    if (RegExp(r'^\d{1,2}$').hasMatch(token)) {
      // Parsed whole, so a zero-padded "05" resolves to 5 instead of falling
      // through to a default the way the old `\b[1-8]\b` search did.
      final value = int.parse(token);
      return value >= 1 && value <= _maxSemester ? value : null;
    }
    return _romanSemesters[token.toUpperCase()];
  }

  /// Reads a semester out of a short label string such as "Semester V", "Sem 5"
  /// or a bare "5". For full header text use [extractSemesterNumber].
  static int? semesterNumberFrom(String raw) =>
      extractSemesterNumber(raw) ?? semesterTokenValue(raw);

  // ── Junior College & College Type resolution ─────────────────────────

  /// Matches Junior College term tokens: "F.Y.J.C", "FYJC", "F Y J C", etc.
  ///
  /// The trailing boundary is deliberately absent. Real PDFs from SVKM's
  /// Syncfusion extractor concatenate tokens without whitespace — e.g.
  /// `F.Y.J.CAcademic` — so requiring a non-alphanumeric after C rejects
  /// valid matches. The leading boundary + unique F-Y-J-C sequence is
  /// specific enough to prevent false positives.
  static final _fyjcRe = RegExp(
    r'(?:^|[^A-Za-z0-9])(?:F[\s.\-/]*Y[\s.\-/]*J[\s.\-/]*C|f[\s.\-/]*y[\s.\-/]*j[\s.\-/]*c)(?:[\s.\-/]|(?=[^a-z])|$)',
  );

  /// Matches Junior College term tokens: "S.Y.J.C", "SYJC", "S Y J C", etc.
  static final _syjcRe = RegExp(
    r'(?:^|[^A-Za-z0-9])(?:S[\s.\-/]*Y[\s.\-/]*J[\s.\-/]*C|s[\s.\-/]*y[\s.\-/]*j[\s.\-/]*c)(?:[\s.\-/]|(?=[^a-z])|$)',
  );

  /// Matches H.S.C (Higher Secondary Certificate) — a strong indicator of
  /// Junior College when FYJC/SYJC tokens are not found.
  static final _hscRe = RegExp(
    r'(?:^|[^A-Za-z0-9])H[\s.\-]*S[\s.\-]*C(?:[\s.\-]|(?=[^a-z])|$)',
  );

  /// Reads the Junior College term ('FYJC' or 'SYJC') out of header text.
  /// Returns null if neither term is matched.
  static String? extractJuniorCollegeTerm(String text) {
    if (_fyjcRe.hasMatch(text)) return 'FYJC';
    if (_syjcRe.hasMatch(text)) return 'SYJC';
    return null;
  }

  /// Determines the college section from header text.
  /// Returns 'junior' if Junior College markers (FYJC/SYJC or H.S.C.) are
  /// found, 'degree' if Degree College markers (semester) are found,
  /// or null if neither can be identified with confidence.
  static String? detectCollegeType(String text) {
    if (extractJuniorCollegeTerm(text) != null) return 'junior';
    if (extractSemesterNumber(text) != null) return 'degree';
    // Fallback: H.S.C. in the course/header strongly implies Junior College
    if (_hscRe.hasMatch(text)) return 'junior';
    return null;
  }

  // ── Core parsing ──────────────────────────────────────────────────────

  static Future<Map<String, dynamic>> _parse(Uint8List bytes) async {
    final records = <Map<String, String>>[];
    final stats = <String, Map<String, int>>{};
    final subjects = <String>{};
    String studentName = '';
    String course = '';
    String year = '';
    String semester = '';
    int? semesterNumber;
    String startDate = '';
    String endDate = '';
    String? collegeType;
    String? term;
    var skippedRows = 0;

    var text = '';

    final rawText = await pdf.readPdfText(bytes);

    // Collapse all whitespace to single spaces
    text = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
    debugPrint('[Parser] Collapsed text length: ${text.length}');

    // ══════════════════════════════════════════════════════════════════
    // Step 2: Extract metadata using VALUE patterns (not label-based)
    // ══════════════════════════════════════════════════════════════════

    // Student name: Match between "Attendance Report" and "Student Name"
    final nameExact = RegExp(
      r'Attendance Report\s+(.+?)Student Name',
      caseSensitive: false,
    ).firstMatch(text);
    if (nameExact != null) {
      studentName = nameExact.group(1)!.trim();
    } else {
      // Fallback: consecutive UPPERCASE words
      final nameMatch = RegExp(
        r'\b([A-Z][A-Z]+(?:\s+[A-Z][A-Z]+)+)\b',
      ).firstMatch(text);
      if (nameMatch != null) studentName = nameMatch.group(1)!.trim();
    }

    // Academic year: YYYY-YYYY
    final yearMatch = RegExp(r'(\d{4}\s*-\s*\d{4})').firstMatch(text);
    if (yearMatch != null) year = yearMatch.group(1)!.replaceAll(' ', '');

    final juniorTerm = extractJuniorCollegeTerm(text);
    semesterNumber = extractSemesterNumber(text);

    if (juniorTerm != null) {
      collegeType = 'junior';
      term = juniorTerm;
      semester = '';
      semesterNumber = null;
    } else if (semesterNumber != null) {
      collegeType = 'degree';
      term = null;
      semester = 'Semester $semesterNumber';
    } else if (_hscRe.hasMatch(text)) {
      collegeType = 'junior';
      term = null;
      semester = '';
      semesterNumber = null;
    } else {
      collegeType = null;
      term = null;
      semester = '';
    }

    // SAP PDFs can extract the program before or after its label.
    final beforeProgramLabel =
        RegExp(r'Academic Session\s+(.+?)Program Name', caseSensitive: false)
            .firstMatch(text)
            ?.group(1)
            ?.trim()
            .replaceFirst(RegExp(r'^\d{4}\s*-\s*\d{4}(?:\s*,\s*|\s+|$)'), '');
    final afterProgramLabel = RegExp(
      r'Program Name\s+([A-Za-z0-9 .+#&()\-/,’]+?)(?=\s*(?:Attendance Report Duration|From\b|\d{2}[.\-/]\d{2}[.\-/]\d{4}|$))',
      caseSensitive: false,
    ).firstMatch(text)?.group(1)?.trim();
    if (_isProgramValue(beforeProgramLabel)) {
      course = beforeProgramLabel!;
    } else if (_isProgramValue(afterProgramLabel)) {
      course = afterProgramLabel!;
    } else {
      final progMatch = RegExp(
        r'\b((?:Bachelor|Master|B\.?\s*(?:Sc|Tech|E|A|Com)\b|M\.?\s*(?:Sc|Tech|E|A|Com)\b|H\.?\s*S\.?\s*C\.?[^,\n\r]*?)'
        r'(?:\w|\s)*?(?:\([^)]+\))?)',
        caseSensitive: false,
      ).firstMatch(text);
      if (progMatch != null) {
        course = progMatch.group(1)!.trim();
      }
    }

    // Start / End Date Extract: "From 01.11.2025 to 25.02.2026"
    final dateSpanMatch = RegExp(
      r'From\s+(\d{2})[\.\-\/](\d{2})[\.\-\/](\d{4})\s+to\s+(\d{2})[\.\-\/](\d{2})[\.\-\/](\d{4})',
      caseSensitive: false,
    ).firstMatch(text);
    if (dateSpanMatch != null) {
      // Convert to ISO 8601 (yyyy-mm-dd)
      startDate =
          '${dateSpanMatch.group(3)}-${dateSpanMatch.group(2)}-${dateSpanMatch.group(1)}';
      endDate =
          '${dateSpanMatch.group(6)}-${dateSpanMatch.group(5)}-${dateSpanMatch.group(4)}';
    }

    if (semesterNumber == null) {
      debugPrint(
        '[Parser] No semester in header — the import will keep the '
        'semester the user already has open.',
      );
    }

    // ══════════════════════════════════════════════════════════════════
    // Step 3: Extract attendance records
    // Strategy: find each DATE+TIMES+STATUS pattern, then look at the
    // text BETWEEN the previous match's end and this match's start
    // to find the Sr No. + Course Name.
    // ══════════════════════════════════════════════════════════════════

    final allMatches = _dateTimeStatusRe.allMatches(text).toList();
    debugPrint(
      '[Parser] Found ${allMatches.length} date+time+status matches',
    );

    int lastEnd = 0;
    final seenKeys = <String>{};
    final dateCounts = <String, int>{};
    final courseNames = <String, String>{};
    // Rows whose status matched but whose subject or date could not be
    // read, plus rows whose status never matched at all.
    skippedRows =
        (_rowShapeRe.allMatches(text).length - allMatches.length).clamp(
          0,
          1 << 30,
        );

    for (final m in allMatches) {
      final dateStr = m.group(1)!.trim();
      final timeStr = m.group(2)!.trim();
      final rawStatus = m.group(3)!.toUpperCase().replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      final status = switch (rawStatus) {
        'AG' || 'ATTENDANCE GRANTED' || 'PRESENT' => 'P',
        'ABSENT' => 'A',
        'CANCELLED' || 'NOT CONDUCTED' => 'NC',
        _ => rawStatus,
      };
      if (!const {'P', 'A', 'NU', 'NC'}.contains(status)) continue;

      // Text between previous match end and current match start
      final between = text.substring(lastEnd, m.start).trim();
      lastEnd = m.end;

      // The name is the tail after the row's Sr No. Resolved right-to-left so
      // a page-break banner before the row cannot be absorbed into it.
      final rawCourseName = _courseNameFrom(between);
      if (rawCourseName == null) {
        skippedRows++;
        continue;
      }

      final isoDate = _toIsoDate(dateStr);
      if (isoDate == null) {
        skippedRows++;
        continue;
      }

      // Use one subject identity before deduplicating or assigning date suffixes.
      // Keep the first spelling for display.
      final courseKey = subjectNameKey(rawCourseName);
      final courseName = courseNames.putIfAbsent(
        courseKey,
        () => rawCourseName,
      );
      if (!seenKeys.add('$courseKey|$isoDate|$timeStr')) continue;

      // Track how many lectures for this subject on this date have been seen.
      // If > 1, append an index (e.g., "2025-11-05_2").
      // This stops SQLite from overwriting the first lecture on the same day.
      final dateCountKey = '$courseKey|$isoDate';
      dateCounts[dateCountKey] = (dateCounts[dateCountKey] ?? 0) + 1;
      final count = dateCounts[dateCountKey]!;
      final finalDate = count > 1 ? '${isoDate}_$count' : isoDate;

      subjects.add(courseName);
      records.add({
        'date': finalDate,
        'subject': courseName,
        'status': status,
        'time': timeStr,
      });
      // Pending and not-conducted records don't count toward P/A stats.
      if (status == 'P' || status == 'A') {
        stats.putIfAbsent(courseName, () => {'attended': 0, 'total': 0});
        stats[courseName]!['total'] = stats[courseName]!['total']! + 1;
        if (status == 'P') {
          stats[courseName]!['attended'] =
              stats[courseName]!['attended']! + 1;
        }
      }
    }

    debugPrint(
      '[Parser] Parsed ${records.length} records, ${subjects.length} '
      'subjects, $skippedRows row(s) skipped',
    );
    final inferredTimetable = inferWeeklyTimetable(records);

    if (records.isEmpty) {
      throw const FormatException(
        'No attendance records found in this PDF. '
        'Please make sure you are uploading the correct attendance report from the SAP Portal.',
      );
    }

    final result = {
      'name': studentName,
      'year': year,
      'semester': semester,
      // The resolved number alongside the display string. Every consumer needs
      // the number, and each re-deriving it from "Semester V" is how the roman
      // form came to be handled three different ways.
      'semesterNumber': semesterNumber,
      'course': course,
      'startDate': startDate,
      'endDate': endDate,
      'subjects': subjects.toList(),
      'subjectStats': stats,
      'attendanceRecords': records,
      'inferredTimetable': inferredTimetable,
      'collegeType': collegeType,
      'term': term,
      // Lecture rows seen in the PDF but not read. Non-zero means the counts
      // above are short, and the user should be told.
      'skippedRows': skippedRows,
    };
    return result;
  }

  // ── Weekly timetable reconstruction ─────────────────────────────────────
  //
  // See [TimetableLearner], which the app also runs with everything it has on
  // record. These two read one report on its own, and list only what
  // repetition has proven.
  //
  // `records` items use the same shape produced by the parser:
  //   {'date': 'yyyy-MM-dd' (optionally with a '_n' suffix), 'subject': ...,
  //    'time': '9:20:01 AM', 'status': 'P'|'A'|'NU'|'NC'}

  /// Weekday (`'1'` = Monday) → subjects in the order they are taught.
  static Map<String, List<String>> inferWeeklyTimetable(
    List<Map<String, String>> records,
  ) => {
    for (final e in inferWeeklySlots(records).entries)
      '${e.key}': [for (final s in e.value) s.subject],
  };

  /// Weekday (`DateTime.monday`…) → the slots it holds, in time order, each
  /// with the start time as the report last wrote it.
  static Map<int, List<InferredSlot>> inferWeeklySlots(
    List<Map<String, String>> records,
  ) => TimetableLearner.settledSlots(records);

  // ── Date normalisation ────────────────────────────────────────────────

  static const _monthMap = <String, int>{
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'sept': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
    'january': 1,
    'february': 2,
    'march': 3,
    'april': 4,
    'june': 6,
    'july': 7,
    'august': 8,
    'september': 9,
    'october': 10,
    'november': 11,
    'december': 12,
  };

  static String? _toIsoDate(String raw) {
    final parts = raw.split(RegExp(r'[\s,]+'));
    if (parts.length >= 3) {
      // The row anchor admits a dotted abbreviation ("Sep. 15, 2025"), so the
      // trailing '.' is stripped before lookup — otherwise every row of such a
      // report silently fails to parse and the import reports zero records.
      final monthKey = parts[0].toLowerCase().replaceAll('.', '');
      final month = _monthMap[monthKey];
      final day = int.tryParse(parts[1].replaceAll(',', ''));
      final year = int.tryParse(parts.last);
      if (month != null && day != null && year != null) {
        // Range-check rather than trusting the values: DateTime(2025, 9, 45)
        // silently rolls over into October, which would file a lecture under a
        // date that never appeared in the report.
        if (day < 1 || day > 31 || year < 1900 || year > 2200) return null;
        final probe = DateTime(year, month, day);
        if (probe.year != year || probe.month != month || probe.day != day) {
          return null; // e.g. Feb 30
        }
        return '${year.toString().padLeft(4, '0')}-'
            '${month.toString().padLeft(2, '0')}-'
            '${day.toString().padLeft(2, '0')}';
      }
    }
    final dt = DateTime.tryParse(raw);
    if (dt != null) {
      return '${dt.year.toString().padLeft(4, '0')}-'
          '${dt.month.toString().padLeft(2, '0')}-'
          '${dt.day.toString().padLeft(2, '0')}';
    }
    return null;
  }
}
