import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, debugPrint, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../database/subject_dao.dart';
import 'cloud_sync_service.dart';
import 'local_pdf_parser.dart';
import 'pdf_attendance_import_service.dart';
import 'portal/portal_scraper.dart' show isJuniorTerm, periodName;
import 'report_owner_check.dart';

/// What `_applyData` did: where the report landed, and whether it was skipped
/// as unchanged.
typedef ReportApplyOutcome = ({
  int semester,
  bool replaced,
  String? term,
  String? collegeType,
  bool unchanged,
});

/// The stage a report sync has reached, so a caller can narrate it.
enum ReportSyncStage { reading, updating, saving }

/// Asks the user whether to throw away everything the app holds and rebuild it
/// from a report that does not belong to the same student or course.
///
/// Returning false — or simply not supplying one of these — cancels the import
/// outright. See [AttendanceReportSyncService.syncFromBytes].
typedef ReportReplaceConfirm =
    Future<bool> Function(ReportOwnerMismatch mismatch);

/// Outcome of a completed sync.
class AttendanceReportSyncResult {
  const AttendanceReportSyncResult({
    required this.semester,
    this.replacedPreviousData = false,
    this.collegeType,
    this.term,
    this.unchanged = false,
  });

  /// The report matched the last one imported for this semester, so nothing
  /// was written (only with `skipIfUnchanged`).
  final bool unchanged;

  /// The semester the report was detected for — the one now active.
  final int semester;

  /// Whether this import began by erasing the data of a different course, so a
  /// caller can say "replaced" rather than "updated".
  final bool replacedPreviousData;

  /// The college section detected ('junior' or 'degree').
  final String? collegeType;

  /// The term detected for Junior College ('FYJC' or 'SYJC').
  final String? term;

  /// Formatted period label for user-facing messages.
  String get periodLabel {
    if (term != null && term!.isNotEmpty) return term!;
    if (semester == 11) return 'FYJC';
    if (semester == 12) return 'SYJC';
    return 'Sem $semester';
  }
}

/// Picks an attendance PDF and folds it into the local database.
///
/// Extracted from `RefreshPdfScreen` so the dashboard's one-tap sync button and
/// the full sync screen run exactly the same import: they used to be one code
/// path only by accident of there being a single caller, and a second copy of
/// "parse, replace the semester, back up" is the kind of thing that silently
/// drifts apart.
class AttendanceReportSyncService {
  const AttendanceReportSyncService();

  /// Opens the file picker, imports the chosen report and backs the result up.
  ///
  /// Returns null when the user dismissed the picker without choosing a file, or
  /// declined the replacement [confirmReplace] offered — a cancel, not a failure,
  /// so callers should simply return to their resting state. Anything genuinely
  /// wrong throws; pass it to [friendlyError].
  ///
  /// [onStage] fires as each phase begins, for callers that show progress text.
  Future<AttendanceReportSyncResult?> pickAndSync({
    void Function(ReportSyncStage stage)? onStage,
    ReportReplaceConfirm? confirmReplace,
    bool backup = true,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;

    final fileBytes = result.files.first.bytes;
    if (fileBytes == null) {
      throw const FormatException('Could not read the selected PDF file.');
    }

    return syncFromBytes(
      fileBytes,
      onStage: onStage,
      confirmReplace: confirmReplace,
      backup: backup,
    );
  }

  /// Imports an already-read report and backs the result up.
  ///
  /// Split out of [pickAndSync] so a PDF that arrives from outside the app —
  /// opened from Android's "Open with" chooser, see `IncomingPdfService` — runs
  /// the *same* import rather than a second copy of "parse, replace the
  /// semester, back up". That duplication is precisely what this class was
  /// extracted to prevent.
  ///
  /// A normal sync folds the report into what is already there. When the report
  /// turns out to belong to a *different student or course* — see
  /// [ReportOwnerCheck] — folding the two together is wrong, so the import stops
  /// before writing anything and puts the choice to [confirmReplace]. Confirming
  /// erases every subject, timetable entry and record the app holds and rebuilds
  /// it from this report alone; declining imports nothing at all.
  ///
  /// Returns null when the replacement was declined. A caller that supplies no
  /// [confirmReplace] declines by default: merging two courses is the bug this
  /// check exists to prevent, so doing nothing is the safe way to be wrong.
  ///
  /// Throws on anything genuinely wrong; pass it to [friendlyError].
  ///
  /// [expectedSemester] is for a report fetched *for* a known semester (the
  /// portal's past-semester fetch): the report lands there, and one whose header
  /// names a different semester is refused before anything is written.
  /// [updateProfile] false keeps the profile's name, course and year as they
  /// are — an old semester's report would otherwise roll the header back a year.
  /// [skipIfUnchanged] skips the database work when the report carries the
  /// same lectures as the last one imported for that semester (portal
  /// refreshes; a manual upload always imports). [backup] false leaves the
  /// cloud backup to the caller, so a run of imports uploads once.
  Future<AttendanceReportSyncResult?> syncFromBytes(
    Uint8List bytes, {
    void Function(ReportSyncStage stage)? onStage,
    ReportReplaceConfirm? confirmReplace,
    int? expectedSemester,
    bool updateProfile = true,
    bool skipIfUnchanged = false,
    bool learnTimetable = false,
    bool backup = true,
  }) async {
    onStage?.call(ReportSyncStage.reading);
    // Bounded so a PDF the parser cannot handle gives the user their screen
    // back instead of an open-ended spinner — same cap the setup upload screen
    // applies. `.timeout` abandons the future; the isolate is left to finish and
    // be collected.
    final Map<String, dynamic> data =
        await LocalPdfParser.extractAttendanceFromPdf(bytes)
            .timeout(parseTimeout);

    // SAP names the term in its selector even when the PDF header omits it.
    if ((expectedSemester != null && isJuniorTerm(expectedSemester)) &&
        data['term'] == null && data['semesterNumber'] == null) {
      data['collegeType'] = 'junior';
      data['term'] = periodName(expectedSemester);
    }

    onStage?.call(ReportSyncStage.updating);
    final applied = await _applyData(
      data,
      confirmReplace,
      expectedSemester: expectedSemester,
      updateProfile: updateProfile,
      skipIfUnchanged: skipIfUnchanged,
      learnTimetable: learnTimetable,
    );
    if (applied == null) return null;

    onStage?.call(ReportSyncStage.saving);
    if (backup && !applied.unchanged) await CloudSyncService().backupDataToCloud();

    return AttendanceReportSyncResult(
      semester: applied.semester,
      replacedPreviousData: applied.replaced,
      collegeType: applied.collegeType,
      term: applied.term,
      unchanged: applied.unchanged,
    );
  }

  /// Imports an already-parsed report — the map shape [LocalPdfParser] emits —
  /// without a PDF in sight.
  ///
  /// The nightly auto-refresh parses on the server and stores the result in
  /// Firestore; this folds it in through exactly the same routing, owner check
  /// and backup as a manual upload, so the two paths cannot drift. Null when
  /// the report describes a different student or course and [confirmReplace]
  /// declined or was not supplied — merging two courses is precisely what must
  /// never happen silently, day or night.
  Future<AttendanceReportSyncResult?> syncFromParsedData(
    Map<String, dynamic> data, {
    ReportReplaceConfirm? confirmReplace,
  }) async {
    final applied = await _applyData(data, confirmReplace);
    if (applied == null) return null;

    await CloudSyncService().backupDataToCloud();

    return AttendanceReportSyncResult(
      semester: applied.semester,
      replacedPreviousData: applied.replaced,
      collegeType: applied.collegeType,
      term: applied.term,
      unchanged: applied.unchanged,
    );
  }

  /// SharedPreferences key prefix: fingerprint of the last report imported
  /// into a semester, for `skipIfUnchanged`.
  static const _fingerprintKeyPrefix = 'report_fingerprint_';

  /// A short fingerprint of what a report says about lectures: the start date,
  /// semester, subjects and every record. The header's end date is left out —
  /// a portal report is requested "up to today", so it moves every day even
  /// when no lecture was added. FNV-1a (32-bit) over the canonical JSON, plus
  /// its length; a collision here would only skip one refresh.
  @visibleForTesting
  static String reportFingerprint(Map<String, dynamic> data) {
    final canonical = jsonEncode([
      data['startDate'],
      data['semesterNumber'],
      data['term'],
      data['subjects'],
      data['attendanceRecords'],
    ]);
    var h = 0x811C9DC5;
    for (final byte in utf8.encode(canonical)) {
      h = ((h ^ byte) * 0x01000193) & 0xFFFFFFFF;
    }
    return '${canonical.length}:${h.toRadixString(16)}';
  }

  /// Cap on the local parse. A well-formed report parses in well under a second.
  static const Duration parseTimeout = Duration(seconds: 25);

  /// SharedPreferences key: epoch ms of the last successful import, any source.
  static const _lastUpdatedKey = 'attendance_last_updated_at';

  /// When attendance was last imported (any source: PDF upload, SAP fetch,
  /// setup), or null if never.
  static Future<DateTime?> lastUpdatedAt() async {
    final prefs = await SharedPreferences.getInstance();
    final ms = prefs.getInt(_lastUpdatedKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Writes the parsed report into the database, and returns the semester it
  /// landed in. The user is switched to that semester, since a report they just
  /// imported is the one they want to be looking at.
  ///
  /// Null when the report describes a different course and the replacement was
  /// declined — in which case nothing at all has been written.
  Future<ReportApplyOutcome?> _applyData(
    Map<String, dynamic> data,
    ReportReplaceConfirm? confirmReplace, {
    int? expectedSemester,
    bool updateProfile = true,
    bool skipIfUnchanged = false,
    bool learnTimetable = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final activeSemester = prefs.getInt('semester') ?? 1;
    final currentCollegeType = prefs.getString('college_type') ?? 'degree';

    final detectedCollegeType = data['collegeType'] as String?;
    final detectedTerm = data['term'] as String?;
    final parsed = data['semesterNumber'];

    final int targetSemester;
    final String? targetTerm;
    final String targetCollegeType;

    if (detectedCollegeType == 'junior' || detectedTerm != null) {
      // ── Junior College report routing ──
      // The uploaded report is authoritative for its term.
      if (detectedTerm == 'FYJC') {
        targetTerm = 'FYJC';
        targetSemester = 11;
      } else if (detectedTerm == 'SYJC') {
        targetTerm = 'SYJC';
        targetSemester = 12;
      } else {
        throw const FormatException(
          'Could not detect Junior College term (FYJC/SYJC) from this report. '
          'Please verify the report or configure manually.',
        );
      }
      targetCollegeType = 'junior';
    } else if (currentCollegeType == 'junior') {
      // Current profile is Junior, but uploaded PDF was not identified as Junior.
      // If a Degree semester was explicitly detected, route to that semester.
      // Otherwise, do NOT guess or fall back to the active Junior term.
      if (parsed is int && parsed >= 1) {
        targetSemester = parsed;
        targetTerm = null;
        targetCollegeType = 'degree';
      } else {
        throw const FormatException(
          'Could not detect academic term from this report. '
          'Please verify the report or configure manually.',
        );
      }
    } else {
      // ── Existing Degree College routing (preserved exactly) ──
      // A report fetched for a known semester falls back to that semester
      // rather than whichever one happens to be open.
      targetSemester = parsed is int && parsed >= 1
          ? parsed
          : expectedSemester ?? activeSemester;
      targetTerm = null;
      targetCollegeType = 'degree';
    }

    if (expectedSemester != null && targetSemester != expectedSemester) {
      throw FormatException(
        'The portal sent a ${periodName(targetSemester)} report instead of '
        '${periodName(expectedSemester)}, so nothing was imported.',
      );
    }

    // Same lectures as the last import into a semester that still holds data:
    // nothing to write. Only the header's end date moves (see
    // [reportFingerprint]), and the semester bounds follow it as an import
    // would. The data check covers a reset, which leaves the old fingerprint
    // behind.
    final fingerprint = learnTimetable
        ? 'schedule-v1:${reportFingerprint(data)}'
        : reportFingerprint(data);
    final fingerprintKey = '$_fingerprintKeyPrefix$targetSemester';
    if (skipIfUnchanged &&
        prefs.getString(fingerprintKey) == fingerprint &&
        (await SubjectDao().getSubjectsBySemester(targetSemester)).isNotEmpty) {
      await PdfAttendanceImportService.updateSemesterBounds(data, targetSemester);
      await prefs.setInt('semester', targetSemester);
      // A junior student may have been looking at their other term.
      if (targetTerm != null) {
        await prefs.setString('college_type', targetCollegeType);
        await prefs.setString('term', targetTerm);
      }
      debugPrint('[Import] Semester $targetSemester unchanged since the last import; skipped.');
      return (
        semester: targetSemester,
        replaced: false,
        term: targetTerm,
        collegeType: targetCollegeType,
        unchanged: true,
      );
    }

    // Before anything is written, and specifically before the profile fields
    // below: the check compares the *stored* name and course against the
    // report's, so refreshing the header first would erase the evidence it needs.
    // Resolving the semester first matters for the same reason — the reset drops
    // the `semester` pref this falls back to.
    final mismatch = await ReportOwnerCheck().detect(
      data: data,
      targetSemester: targetSemester,
    );
    if (mismatch != null) {
      final confirmed = await confirmReplace?.call(mismatch) ?? false;
      if (!confirmed) return null;
    }

    await PdfAttendanceImportService().replaceSemesterFromParsedPdf(
      data: data,
      semester: targetSemester,
      replaceAllAcademicData: mismatch != null,
      learnTimetable: learnTimetable,
    );

    await prefs.setInt('semester', targetSemester);
    if (targetCollegeType == 'junior' && targetTerm != null) {
      await prefs.setString('college_type', 'junior');
      await prefs.setString('term', targetTerm);
    } else if (targetCollegeType == 'degree') {
      await prefs.setString('college_type', 'degree');
    }
    if (updateProfile) await applyProfileFields(data, prefs);

    // Record when attendance was last imported (any source), for the dashboard
    // "Updated …" line, and what was imported, for the next unchanged check.
    await prefs.setInt(_lastUpdatedKey, DateTime.now().millisecondsSinceEpoch);
    await prefs.setString(fingerprintKey, fingerprint);
    return (
      semester: targetSemester,
      replaced: mismatch != null,
      term: targetTerm,
      collegeType: targetCollegeType,
      unchanged: false,
    );
  }

  @visibleForTesting
  Future<ReportApplyOutcome?> applyDataForTesting(
    Map<String, dynamic> data, [
    ReportReplaceConfirm? confirmReplace,
    int? expectedSemester,
    bool updateProfile = true,
    bool skipIfUnchanged = false,
  ]) => _applyData(
    data,
    confirmReplace,
    expectedSemester: expectedSemester,
    updateProfile: updateProfile,
    skipIfUnchanged: skipIfUnchanged,
  );

  /// Refreshes the student's name, programme and academic year from the report.
  ///
  /// The semester and the semester's start/end dates already followed the PDF —
  /// the number here, the bounds in `PdfAttendanceImportService` — but these
  /// three did not, so a student moving to a new year kept last year's header on
  /// the profile while everything below it had moved on. They come off the same
  /// header as the dates, so a report that is authoritative for one is
  /// authoritative for all of them.
  ///
  /// Each field is written only when the parser actually found it: the header
  /// regexes fall back to an empty string when a report is laid out unusually,
  /// and blanking a name the user typed during setup is far worse than leaving
  /// it a semester out of date.
  @visibleForTesting
  static Future<void> applyProfileFields(
    Map<String, dynamic> data,
    SharedPreferences prefs,
  ) async {
    const fields = <String, String>{
      'name': 'full_name',
      'course': 'course',
      'year': 'year',
    };
    for (final entry in fields.entries) {
      final value = data[entry.key]?.toString().trim() ?? '';
      if (value.isEmpty) continue;
      await prefs.setString(entry.value, value);
    }
  }

  /// Reads a semester out of a header string that spells it as a digit or a
  /// Roman numeral, falling back to [fallback] when it says nothing usable.
  ///
  /// Delegates to [LocalPdfParser.semesterNumberFrom] — the three copies of this
  /// ladder that used to exist disagreed about zero-padded values.
  static int parseSemesterNumber(String s, int fallback) =>
      LocalPdfParser.semesterNumberFrom(s) ?? fallback;

  /// A message worth showing a student, for an error thrown by [pickAndSync].
  static String friendlyError(Object error) {
    final raw = error.toString();
    if (error is FormatException) {
      // The parser throws already-user-facing text — use it as-is.
      return error.message;
    }
    if (error is TimeoutException) {
      return "This PDF took too long to read. Make sure it's the attendance "
          'report downloaded from SAP.';
    }
    if (raw.contains('No such file') || raw.contains('FileSystemException')) {
      return 'The selected file could not be accessed. '
          'Please try selecting it again.';
    }
    return 'Something went wrong. Please try again with a valid attendance PDF.';
  }
}
