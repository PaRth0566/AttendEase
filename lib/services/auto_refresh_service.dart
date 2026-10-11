import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_refresh_bus.dart';
import 'attendance_report_sync_service.dart';
import 'portal/portal_credentials_store.dart';
import 'portal/portal_scraper.dart';

/// Outcome of an on-device refresh.
class AutoRefreshCheck {
  const AutoRefreshCheck({
    required this.imported,
    this.message,
    this.needsConfirmation = false,
  });

  final bool imported;
  final String? message;

  /// The fetched report describes a different student or course than the app
  /// holds. Nothing was imported; the user must decide.
  final bool needsConfirmation;
}

/// What a manual fetch did — the dashboard button and Settings map this to an
/// icon + a reason.
enum FetchOutcome {
  imported,
  nothingNew,
  ownerMismatch,
  outsideWindow,
  cooldown,
  notEnrolled,
  rejected,
  failed,
}

class FetchResult {
  const FetchResult(this.outcome, this.message);
  final FetchOutcome outcome;
  final String message;
  bool get isSuccess => outcome == FetchOutcome.imported;
  bool get isError =>
      outcome == FetchOutcome.failed || outcome == FetchOutcome.rejected;
}

/// On-device SVKM auto-refresh. The portal login, PDF download, parse and import
/// all happen on this device: the credentials live in the OS keystore (never on
/// a server), the scraper signs in with them, and the PDF is folded in through
/// the very same path a manual upload uses. Works for guest accounts — nothing
/// here needs a signed-in account or a backend.
class AutoRefreshService {
  const AutoRefreshService();

  static const _store = PortalCredentialsStore();

  static const _lastFetchedKey = 'auto_refresh_last_fetched_at';
  // Minimum gap between manual fetches, so the portal isn't hammered.
  static const _cooldown = Duration(hours: 3);
  // Set when the portal rejected the stored password, so app-open stops
  // retrying it (a repeated bad login risks locking the SVKM account). Cleared
  // on a successful enroll or manual fetch.
  static const _rejectedKey = 'auto_refresh_creds_rejected';
  // The semester start date the student set (ms since epoch). Every fetch runs
  // from here to today; null falls back to the auto term start.
  static const _termStartKey = 'portal_term_start';

  /// Manual, user-initiated fetch (dashboard button / Settings). Enforces the
  /// portal's time window and a cooldown, imports on success, and returns a
  /// [FetchResult] describing what happened for the UI to show.
  Future<FetchResult> manualFetch({ReportReplaceConfirm? confirmReplace}) async {
    if (!await _store.has()) {
      return const FetchResult(FetchOutcome.notEnrolled,
          'Connect your SVKM account first: Profile → Account Settings → Auto-Refresh.');
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_rejectedKey) ?? false) {
      return const FetchResult(FetchOutcome.rejected,
          'Your saved SVKM password was rejected. Update it in Settings → Auto-Refresh.');
    }
    if (!isWithinFetchWindow()) {
      return const FetchResult(FetchOutcome.outsideWindow,
          'The SVKM portal only allows attendance downloads between 6 PM and 7 AM. '
          'Please try again this evening.');
    }
    final last = prefs.getInt(_lastFetchedKey) ?? 0;
    final sinceMs = DateTime.now().millisecondsSinceEpoch - last;
    if (last > 0 && sinceMs < _cooldown.inMilliseconds) {
      final left = _cooldown - Duration(milliseconds: sinceMs);
      return FetchResult(FetchOutcome.cooldown,
          'Already updated recently — you can refresh again in about ${_hm(left)}.');
    }
    try {
      final check = await _scrapeAndImport(confirmReplace: confirmReplace);
      if (check.imported) {
        AppRefreshBus.instance.refreshAll();
        return FetchResult(FetchOutcome.imported, check.message ?? 'Attendance updated.');
      }
      if (check.needsConfirmation) {
        return FetchResult(FetchOutcome.ownerMismatch,
            check.message ?? 'The report looks like a different student or course.');
      }
      return FetchResult(FetchOutcome.nothingNew, check.message ?? 'Nothing new to import.');
    } on PortalException catch (e) {
      if (e.code == 'invalid_credentials') {
        return const FetchResult(FetchOutcome.rejected,
            'The SVKM portal rejected your saved password. Update it in Settings.');
      }
      if (e.code == 'no_pdf') {
        return const FetchResult(FetchOutcome.failed,
            'No attendance report was available right now. Please try again later.');
      }
      return const FetchResult(FetchOutcome.failed,
          'Could not reach the SVKM portal. Check your connection and try again.');
    } catch (_) {
      return const FetchResult(FetchOutcome.failed, 'Something went wrong. Please try again.');
    }
  }

  // The SVKM portal only serves the attendance report in the evening-to-morning
  // window; outside it a download returns nothing.
  bool isWithinFetchWindow([DateTime? now]) {
    final istHour = (now ?? DateTime.now())
        .toUtc()
        .add(const Duration(hours: 5, minutes: 30))
        .hour;
    return istHour >= 18 || istHour < 7;
  }

  static String _hm(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    return h > 0 ? '${h}h ${m}m' : '${m}m';
  }

  /// Reads stored creds → scrapes the portal (term start → today) → imports the
  /// PDF the same way a manual upload does. Callers gate the time window and
  /// cooldown first (see [manualFetch]).
  Future<AutoRefreshCheck> _scrapeAndImport({ReportReplaceConfirm? confirmReplace}) async {
    final creds = await _store.read();
    if (creds == null) {
      return const AutoRefreshCheck(imported: false, message: 'Not connected.');
    }
    final prefs = await SharedPreferences.getInstance();
    final start = await getTermStart();
    final window = (
      from: formatPortalDate(start ?? currentTermWindow().from),
      to: formatPortalDate(currentTermWindow().to),
    );
    Uint8List bytes;
    try {
      bytes = await const PortalScraper()
          .fetchAttendancePdf(creds.username, creds.password, window: window);
    } on PortalException catch (e) {
      if (e.code == 'invalid_credentials') await prefs.setBool(_rejectedKey, true);
      rethrow;
    }

    final result = await const AttendanceReportSyncService()
        .syncFromBytes(bytes, confirmReplace: confirmReplace);
    await prefs.setInt(_lastFetchedKey, DateTime.now().millisecondsSinceEpoch);
    await prefs.remove(_rejectedKey);

    if (result == null) {
      return const AutoRefreshCheck(
        imported: false,
        needsConfirmation: true,
        message: 'The refreshed report looks like a different student or course, '
            'so nothing was imported.',
      );
    }
    return AutoRefreshCheck(
      imported: true,
      message: 'Attendance updated from the SAP portal (${result.periodLabel}).',
    );
  }

  Future<Map<String, dynamic>> status() async {
    final creds = await _store.read();
    if (creds == null) return {'enrolled': false};
    final u = creds.username;
    final masked =
        u.length <= 4 ? '••••' : '${u.substring(0, 2)}••••${u.substring(u.length - 2)}';
    final prefs = await SharedPreferences.getInstance();
    return {
      'enrolled': true,
      'usernameMasked': masked,
      if (prefs.getBool(_rejectedKey) ?? false) 'lastError': 'invalid_credentials',
    };
  }

  /// Verifies the pair against the live portal, then stores it on-device.
  /// Throws [FormatException] with user-facing text on a rejected password.
  /// Returns a warning when stored but the portal could not be reached to
  /// prove the pair works, else null.
  Future<String?> enroll(String username, String password) async {
    username = username.trim();
    String? warning;
    try {
      await const PortalScraper().verifyLogin(username, password);
    } on PortalException catch (e) {
      if (e.code == 'invalid_credentials') {
        throw const FormatException('The SVKM portal rejected this ID or password.');
      }
      warning = 'Saved, but the portal could not be reached to verify right now.';
    }
    await _store.write(username, password);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_rejectedKey);
    return warning;
  }

  Future<void> disenroll() async {
    await _store.delete();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_lastFetchedKey);
    await prefs.remove(_rejectedKey);
    await prefs.remove(_termStartKey);
  }

  /// The semester start date used as each fetch window's start, or null to use
  /// the auto term start.
  Future<DateTime?> getTermStart() async {
    final prefs = await SharedPreferences.getInstance();
    final ms = prefs.getInt(_termStartKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setTermStart(DateTime date) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_termStartKey, date.millisecondsSinceEpoch);
  }

  /// Re-stores the password for the already-enrolled account (e.g. after the
  /// student changed it on the SVKM portal). Verified against the portal first;
  /// the SVKM ID is kept as-is.
  Future<String?> updatePassword(String password) async {
    final creds = await _store.read();
    if (creds == null) {
      throw const FormatException('Enable auto-refresh first.');
    }
    return enroll(creds.username, password);
  }

}
