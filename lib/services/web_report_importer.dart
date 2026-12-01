import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../models/subject.dart';
import 'local_pdf_parser.dart';
import 'web_account_session.dart';
import 'web_report_store.dart';

/// A failure worth showing to the user verbatim.
class WebImportException implements Exception {
  final String message;
  const WebImportException(this.message);
  @override
  String toString() => message;
}

/// Thrown when the PDF is not an SVKM / Mithibai SAP report, so it cannot be
/// read in the browser. [canUseAi] is true only when someone is *already*
/// signed in — the backend needs a Firebase ID token, and this flow never
/// creates an account to get one.
class WebImportNeedsAi implements Exception {
  final bool canUseAi;
  const WebImportNeedsAi({required this.canUseAi});
}

/// Turns an attendance PDF into a [WebReport]. Never writes to Firebase.
class WebReportImporter {
  WebReportImporter._();

  static const _backendUrl =
      'https://attendease-backend-ndxs.onrender.com/api/analyze-attendance';

  /// Parses [bytes] entirely in the browser with [LocalPdfParser] — the same
  /// parser the Android app uses, so counts match exactly.
  ///
  /// Throws [WebImportNeedsAi] for other formats; the caller decides (with the
  /// user's consent) whether to try [analyzeWithAi].
  static Future<WebReport> parseLocally({
    required String fileName,
    required Uint8List bytes,
    required double overallTarget,
    required double subjectTarget,
  }) async {
    Map<String, dynamic> data;
    try {
      data = await LocalPdfParser.extractAttendanceFromPdf(bytes);
    } catch (e) {
      debugPrint('Local parse failed: ${e.runtimeType}');
      throw WebImportNeedsAi(canUseAi: await _signedInUser() != null);
    }

    final names = data['subjects'];
    if (names is! List || names.isEmpty) {
      throw WebImportNeedsAi(canUseAi: await _signedInUser() != null);
    }

    final subjects = <Subject>[];
    final idByName = <String, int>{};
    for (final raw in names) {
      final name = raw.toString().trim();
      if (name.isEmpty || idByName.containsKey(name)) continue;
      final id = subjects.length + 1;
      idByName[name] = id;
      subjects.add(
        Subject(id: id, name: name, requiredPercent: subjectTarget, semester: 1),
      );
    }

    final lectures = <WebLecture>[];
    for (final r in (data['attendanceRecords'] as List? ?? const [])) {
      final rec = Map<String, dynamic>.from(r as Map);
      final id = idByName[(rec['subject'] ?? '').toString().trim()];
      if (id == null) continue;
      lectures.add(
        WebLecture(
          date: rec['date'].toString(),
          subjectId: id,
          time: (rec['time'] ?? '').toString(),
          status: rec['status'].toString(),
        ),
      );
    }

    return WebReport(
      studentName: (data['name'] ?? '').toString().trim(),
      program: (data['course'] ?? '').toString().trim(),
      semester: _semesterLabel(data),
      academicYear: (data['year'] ?? '').toString().trim(),
      collegeType: (data['collegeType'] ?? '').toString(),
      startDate: (data['startDate'] ?? '').toString(),
      endDate: (data['endDate'] ?? '').toString(),
      fileName: fileName,
      uploadedAt: DateTime.now(),
      source: 'local',
      overallTarget: overallTarget,
      subjects: subjects,
      lectures: lectures,
      fixedStats: const {},
      skippedRows: (data['skippedRows'] as num?)?.toInt() ?? 0,
    );
  }

  /// Sends the PDF to the AI backend. Only callable for a user who is already
  /// signed in; the token is read, never minted. Totals only — no daily rows.
  static Future<WebReport> analyzeWithAi({
    required String fileName,
    required Uint8List bytes,
    required double overallTarget,
    required double subjectTarget,
  }) async {
    final user = await _signedInUser();
    final token = await user?.getIdToken();
    if (token == null || token.isEmpty) {
      throw const WebImportException(
        'This report format can only be read in the AttendEase Android app.',
      );
    }

    final http.Response response;
    final client = http.Client();
    try {
      final request = http.MultipartRequest('POST', Uri.parse(_backendUrl))
        ..headers['Authorization'] = 'Bearer $token'
        ..files.add(
          http.MultipartFile.fromBytes(
            'report',
            bytes,
            filename: fileName,
            contentType: MediaType('application', 'pdf'),
          ),
        );
      response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 55));
    } on TimeoutException {
      throw const WebImportException(
        'Report analysis timed out. Please try again.',
      );
    } on http.ClientException {
      throw const WebImportException(
        'Network error. Check your connection and try again.',
      );
    } finally {
      client.close();
    }

    if (response.statusCode == 429) {
      throw const WebImportException(
        'Too many analysis requests. Wait a minute before trying again.',
      );
    }
    if (response.statusCode != 200) {
      throw WebImportException(
        response.statusCode >= 500
            ? 'The analysis service is temporarily unavailable. Try again in a few minutes.'
            : 'Could not process your report. Please try again.',
      );
    }

    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['success'] != true) {
        throw WebImportException(
          (body['error'] as String?) ?? 'Could not process your report.',
        );
      }
      final insights = (body['insights'] as String)
          .replaceAll('```json', '')
          .replaceAll('```', '')
          .trim();
      final parsed = jsonDecode(insights) as Map<String, dynamic>;

      final subjects = <Subject>[];
      final stats = <int, Map<String, int>>{};
      for (final item in (parsed['subjects'] as List? ?? const [])) {
        final attended = int.tryParse(item['attended'].toString());
        final total = int.tryParse(item['total'].toString());
        if (attended == null ||
            total == null ||
            attended < 0 ||
            total < attended) {
          throw const WebImportException(
            'Analysis returned invalid attendance totals. Try again or verify your report.',
          );
        }
        final id = subjects.length + 1;
        subjects.add(
          Subject(
            id: id,
            name: item['name'].toString(),
            requiredPercent: subjectTarget,
            semester: 1,
          ),
        );
        stats[id] = {'attended': attended, 'total': total};
      }
      final start = (parsed['reportStartDate'] ?? '').toString();
      final end = (parsed['reportEndDate'] ?? '').toString();
      if (subjects.isEmpty || start.isEmpty || end.isEmpty) {
        throw const WebImportException(
          'That does not look like an attendance report. Please upload the correct PDF.',
        );
      }

      return WebReport(
        studentName: (parsed['studentName'] ?? '').toString().trim(),
        program: (parsed['program'] ?? '').toString().trim(),
        semester: (parsed['semester'] ?? '').toString().trim(),
        academicYear: (parsed['academicYear'] ?? '').toString().trim(),
        collegeType: '',
        startDate: start,
        endDate: end,
        fileName: fileName,
        uploadedAt: DateTime.now(),
        source: 'ai',
        overallTarget: overallTarget,
        subjects: subjects,
        lectures: const [],
        fixedStats: stats,
      );
    } on WebImportException {
      rethrow;
    } catch (_) {
      throw const WebImportException(
        'Unable to read your attendance report. Make sure you uploaded the correct PDF.',
      );
    }
  }

  /// The current Firebase user, if any. Guarded because tests and some web
  /// hosts run without Firebase initialised.
  static Future<User?> _signedInUser() async {
    if (kIsWeb) return (await WebAccountSession.ready)?.currentUser;
    try {
      return FirebaseAuth.instance.currentUser;
    } catch (_) {
      return null;
    }
  }

  static String _semesterLabel(Map<String, dynamic> data) {
    if (data['collegeType'] == 'junior') {
      return (data['term'] ?? '').toString().trim();
    }
    final n = data['semesterNumber'];
    if (n is int && n >= 1) return '$n';
    final raw = (data['semester'] ?? '').toString();
    return LocalPdfParser.semesterNumberFrom(raw)?.toString() ?? raw.trim();
  }
}
