import 'dart:async' show unawaited;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_core/firebase_core.dart' show Firebase;
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../database/db_helper.dart';
import 'app_refresh_bus.dart';
import 'attendance_report_sync_service.dart';
import 'cloud_sync_service.dart';
import 'fetch_change.dart';
import 'notification_service.dart';
import 'portal/portal_credentials_store.dart';
import 'scheduled_fetch_service.dart';
import 'portal/portal_scraper.dart';

/// Outcome of an on-device refresh.
class AutoRefreshCheck {
  const AutoRefreshCheck({
    required this.imported,
    this.message,
    this.needsConfirmation = false,
    this.unchanged = false,
  });

  final bool imported;
  final String? message;

  /// The portal's report had no new lectures; nothing was written.
  final bool unchanged;

  /// The fetched report describes a different student or course than the app
  /// holds. Nothing was imported; the user must decide.
  final bool needsConfirmation;
}

/// What the nightly scheduled fetch did, for its notification.
enum NightlyOutcome {
  /// New lectures were imported.
  updated,

  /// The portal had nothing new since the last import.
  upToDate,

  /// Didn't run: paused, outside the window, not set up, or
  /// the password was already known to be rejected. No notification.
  skipped,

  /// The portal rejected the saved password (just now).
  rejected,

  /// The report looked like a different student or course; nothing imported.
  needsAttention,

  /// The phone had no internet, so nothing was sent to the portal.
  offline,

  /// The portal couldn't be reached or the report couldn't be read.
  failed,
}

class NightlyFetchResult {
  const NightlyFetchResult(this.outcome, [this.message]);
  final NightlyOutcome outcome;
  final String? message;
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

  // Android's NightlyScheduler reads this preference when handling alarms.
  static const _pausedKey = 'auto_refresh_paused';
  static const _lastFetchedKey = 'auto_refresh_last_fetched_at';
  // Minimum gap between manual fetches, so the portal isn't hammered.
  static const _cooldown = Duration(hours: 3);
  // Set when the portal rejected the stored password, so app-open stops
  // retrying it (a repeated bad login risks locking the SVKM account). Cleared
  // on a successful enroll or manual fetch.
  static const _rejectedKey = 'auto_refresh_creds_rejected';
  // Set when the portal asked a working login to sign in again. See
  // [_scrapeAndImport].
  static const _doubtedKey = 'auto_refresh_login_doubted';
  // Legacy: the semester start date the student used to pick by hand. Fetch
  // windows now follow the semester calendar; only cleared on disenroll.
  static const _legacyTermStartKey = 'portal_term_start';
  // The semester the portal last named as current. Anything below it is a past
  // semester the dashboard can offer to fetch.
  static const _currentSemesterKey = 'portal_current_semester';
  // When the last refresh on app open failed after reaching the portal. A
  // problem that lasts would otherwise sign in again on every app open.
  static const _openFailedKey = 'auto_refresh_open_failed_at';
  static const _openRetryAfter = Duration(hours: 2);

  // How old the last fetch must be before opening the app refreshes on its
  // own. The portal serves reports one evening-to-morning window a day, so
  // this amounts to "once per window".
  static const _staleAfter = Duration(hours: 12);

  // One portal run at a time across the whole app: app-open and a button tap
  // racing would sign in twice.
  static bool _running = false;

  /// Goes up when the data on this device stops belonging to the account a run
  /// began for: a log-out, or SAP being disconnected.
  static int _account = 0;

  /// The part of a run that is writing right now, if any.
  static Future<void>? _writing;

  /// Stops every run from storing anything more, and waits for one that is in
  /// the middle of it.
  ///
  /// A download takes a while. One still going at log-out used to finish after
  /// the device had been cleared, and left the old account's attendance there
  /// for whoever logged in next.
  static Future<void> abandonRuns() async {
    _account++;
    await _writing;
  }

  /// Runs [action], which stores something for the account that was signed in
  /// when the run began, or throws if that is no longer so.
  static Future<T> _write<T>(int account, Future<T> Function() action) async {
    // Nothing is awaited between this check and the start of the work, so
    // [abandonRuns] always sees one or the other.
    if (account != _account) throw StateError('The account has changed.');
    final work = action();
    _writing = work.then<void>((_) {}, onError: (Object _) {});
    return work;
  }

  @visibleForTesting
  static int get accountForTest => _account;

  @visibleForTesting
  static Future<T> writeForTest<T>(int account, Future<T> Function() action) =>
      _write(account, action);

  static bool credentialsRejected(SharedPreferences prefs) =>
      prefs.getBool(_rejectedKey) ?? false;

  /// Whether attendance has been fetched since [moment], by any route.
  static bool fetchedSince(SharedPreferences prefs, DateTime moment) =>
      (prefs.getInt(_lastFetchedKey) ?? 0) >= moment.millisecondsSinceEpoch;

  static DateTime? lastFetched(SharedPreferences prefs) {
    final ms = prefs.getInt(_lastFetchedKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static bool isPaused(SharedPreferences prefs) =>
      prefs.getBool(_pausedKey) ?? false;

  Future<void> setPaused(bool paused) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_pausedKey, paused)) {
      throw StateError('Could not save auto-refresh setting.');
    }
  }

  /// The silent refresh when the app opens or comes back to the foreground.
  ///
  /// Runs only when it can succeed and is worth it: setup finished, the SVKM
  /// login saved and not rejected, inside the portal's 6 PM–7 AM window, and
  /// the last fetch more than [_staleAfter] ago. It never asks anything — a
  /// report that looks like a different student is left alone for a manual
  /// fetch to raise. After a failure that wasn't just the network it waits
  /// [_openRetryAfter] before signing in again. Returns true when new data was
  /// imported.
  Future<bool> refreshIfStale() async {
    if (_running || !isWithinFetchWindow()) return false;
    final prefs = await SharedPreferences.getInstance();
    // The nightly fetch runs in its own background isolate and writes these
    // keys there; re-read so a fetch it just made counts.
    await prefs.reload();
    if (isPaused(prefs) || ScheduledFetchService.firstPending(prefs)) return false;
    if (!(prefs.getBool('is_setup_complete') ?? false)) return false;
    if (credentialsRejected(prefs)) return false;
    final last = prefs.getInt(_lastFetchedKey) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < _staleAfter.inMilliseconds) return false;
    final failed = prefs.getInt(_openFailedKey) ?? 0;
    if (now - failed < _openRetryAfter.inMilliseconds) return false;
    if (!await _store.has()) return false;
    if (_running) return false; // started while the checks above were read

    _running = true;
    final account = _account;
    try {
      final check = await _scrapeAndImport();
      debugPrint('[AutoRefresh] on open: ${check.message}');
      if (check.imported || check.unchanged) {
        // Whatever last night's notification said is out of date now.
        unawaited(NotificationService.clearFetchResult());
      }
      if (check.imported) AppRefreshBus.instance.refreshAll();
      return check.imported;
    } catch (e) {
      debugPrint('[AutoRefresh] on open failed: $e');
      if (account == _account && (e is! PortalException || e.code != 'network')) {
        await prefs.setInt(_openFailedKey, DateTime.now().millisecondsSinceEpoch);
      }
      return false;
    } finally {
      _running = false;
    }
  }

  /// The nightly scheduled fetch (see `ScheduledFetchService`), run in a
  /// background isolate with the app possibly closed.
  ///
  /// Same gates as [refreshIfStale] except staleness: it always fetches at
  /// the time the student picked, even if the app already fetched earlier
  /// tonight — lectures may have been marked since, and they're expecting the
  /// notification. One sign-in per run; `ScheduledFetchService` limits the
  /// runs in a night. Never asks anything. Returns what happened, for the
  /// notification.
  Future<NightlyFetchResult> scheduledFetch({DateTime? now}) async {
    final at = now ?? DateTime.now();
    if (!isWithinFetchWindow(at)) return const NightlyFetchResult(NightlyOutcome.skipped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (isPaused(prefs) || (!ScheduledFetchService.firstPending(prefs) && !(prefs.getBool('is_setup_complete') ?? false))) {
      return const NightlyFetchResult(NightlyOutcome.skipped);
    }
    // Already told once; repeating a bad login every night risks a lockout.
    if (credentialsRejected(prefs)) return const NightlyFetchResult(NightlyOutcome.skipped);
    if (!await _store.has()) return const NightlyFetchResult(NightlyOutcome.skipped);

    try {
      final before = await _records();
      final check = await _scrapeAndImport(firstFetch: prefs.getInt(ScheduledFetchService.firstFetchKey));
      if (check.needsConfirmation) {
        return const NightlyFetchResult(
            NightlyOutcome.needsAttention,
            'The report looked like a different student or course. Open '
            'AttendEase and fetch from the dashboard to check.');
      }
      final after = await _records();
      if (before == null || after == null) {
        return NightlyFetchResult(
            check.imported ? NightlyOutcome.updated : NightlyOutcome.upToDate);
      }
      final change = before.changeTo(after);
      return change.isNothing
          ? const NightlyFetchResult(NightlyOutcome.upToDate)
          : NightlyFetchResult(NightlyOutcome.updated, change.summary);
    } on PortalException catch (e) {
      if (e.code == 'invalid_credentials') {
        return const NightlyFetchResult(NightlyOutcome.rejected);
      }
      debugPrint('[Nightly] $e');
      if (await _noInternet(e)) {
        return const NightlyFetchResult(
            NightlyOutcome.offline, 'Your phone had no internet to reach SAP.');
      }
      // Trying again tonight can't fix these.
      if (const {'term_not_listed', 'not_started'}.contains(e.code)) {
        return NightlyFetchResult(NightlyOutcome.needsAttention, e.userMessage);
      }
      return NightlyFetchResult(NightlyOutcome.failed, e.userMessage);
    } on FormatException catch (e) {
      // Written for the student: which semester came instead, or what the
      // report lacked.
      return NightlyFetchResult(NightlyOutcome.failed, e.message);
    } catch (e) {
      debugPrint('[Nightly] $e');
      return const NightlyFetchResult(NightlyOutcome.failed,
          'Something went wrong while updating your attendance.');
    }
  }

  /// SAP's lectures as stored now, or null if they can't be read. They only
  /// word the notification, so that must not stand in the way of a fetch.
  static Future<SapRecords?> _records() async {
    try {
      return await SapRecords.read(await DBHelper.instance.database);
    } catch (e) {
      debugPrint('[Nightly] could not compare: $e');
      return null;
    }
  }

  /// Whether [e] came from the phone having no internet, rather than from a
  /// portal that is down: no network at all, or one that can't even look up
  /// the portal's address (Wi-Fi without internet, mobile data used up).
  static Future<bool> _noInternet(PortalException e) async {
    if (e.code != 'network') return false;
    if (e.message.contains('Failed host lookup')) return true;
    try {
      return (await Connectivity().checkConnectivity()).contains(ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }

  /// The start of the portal's current (or most recent) download window:
  /// 6 PM IST today, or yesterday when it's before 6 PM. As a UTC instant.
  static DateTime fetchWindowStart(DateTime now) {
    const ist = Duration(hours: 5, minutes: 30);
    final local = now.toUtc().add(ist);
    var start = DateTime.utc(local.year, local.month, local.day, 18);
    if (local.hour < 18) start = start.subtract(const Duration(days: 1));
    return start.subtract(ist);
  }

  /// Manual, user-initiated fetch (dashboard button / Settings). Enforces the
  /// portal's time window and a cooldown, imports on success, and returns a
  /// [FetchResult] describing what happened for the UI to show.
  Future<FetchResult> manualFetch({ReportReplaceConfirm? confirmReplace}) async {
    if (_running) {
      return const FetchResult(FetchOutcome.cooldown, 'Already fetching from SAP — one moment.');
    }
    _running = true;
    try {
      return await _manualFetch(confirmReplace: confirmReplace);
    } finally {
      _running = false;
    }
  }

  Future<FetchResult> _manualFetch({ReportReplaceConfirm? confirmReplace}) async {
    if (!await _store.has()) {
      return const FetchResult(FetchOutcome.notEnrolled,
          'Connect your SVKM account first: Profile → Auto-Refresh from SAP.');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload(); // see the nightly fetch, which writes from another isolate
    if (credentialsRejected(prefs)) {
      return const FetchResult(FetchOutcome.rejected,
          'Your saved SVKM password was rejected. Update it in Profile → Auto-Refresh from SAP.');
    }
    if (ScheduledFetchService.firstPending(prefs) && !isPaused(prefs) &&
        (await ScheduledFetchService.load()).enabled && prefs.getString(ScheduledFetchService.firstIssueKey) == null) {
      return const FetchResult(FetchOutcome.cooldown,
          'Your first SAP fetch is scheduled. Your dashboard will update automatically.');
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
      final first = prefs.getInt(ScheduledFetchService.firstFetchKey);
      final check = await _scrapeAndImport(confirmReplace: confirmReplace, firstFetch: first, manual: true);
      if (first != null && (check.imported || check.unchanged)) {
        // No notification: the student is here, watching it happen.
        await ScheduledFetchService.finishFirstReport(first, null, DateTime.now());
      }
      if (check.imported || check.unchanged) {
        unawaited(NotificationService.clearFetchResult());
      }
      if (check.imported) {
        AppRefreshBus.instance.refreshAll();
        return FetchResult(FetchOutcome.imported, check.message ?? 'Attendance updated.');
      }
      if (check.needsConfirmation) {
        return FetchResult(FetchOutcome.ownerMismatch,
            check.message ?? 'The report looks like a different student or course.');
      }
      if (check.unchanged) {
        return FetchResult(FetchOutcome.nothingNew, check.message ?? 'Already up to date.');
      }
      return FetchResult(FetchOutcome.nothingNew, check.message ?? 'Nothing new to import.');
    } on PortalException catch (e) {
      if (e.code == 'invalid_credentials') {
        return const FetchResult(FetchOutcome.rejected,
            'The SVKM portal rejected your saved password. Update it in Profile → Auto-Refresh from SAP.');
      }
      debugPrint('[AutoRefresh] manual fetch failed: $e');
      return FetchResult(FetchOutcome.failed, e.userMessage);
    } on FormatException catch (e) {
      // Already user-facing: a semester mismatch or a parser message.
      return FetchResult(FetchOutcome.failed, e.message);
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

  /// Fetches past semesters' reports from the portal and imports each into its
  /// own semester — the empty-dashboard "Fetch Semester N" and "Fetch all
  /// missing semesters" buttons. All of them are downloaded on one sign-in.
  ///
  /// Same gates as [manualFetch] except the cooldown, and it doesn't reset the
  /// cooldown either: a past semester is a one-off download, and pulling it
  /// shouldn't block the next refresh of the current one. The profile header
  /// (name, course, year) is left alone so an old report can't roll it back,
  /// and the semester open on screen stays open.
  ///
  /// [onProgress] fires as each semester starts downloading.
  Future<FetchResult> fetchPastSemesters(
    List<int> semesters, {
    ReportReplaceConfirm? confirmReplace,
    void Function(int index, int semester)? onProgress,
  }) async {
    if (_running) {
      return const FetchResult(FetchOutcome.cooldown, 'Already fetching from SAP — one moment.');
    }
    _running = true;
    try {
      return await _fetchPastSemesters(semesters,
          confirmReplace: confirmReplace, onProgress: onProgress);
    } finally {
      _running = false;
    }
  }

  Future<FetchResult> _fetchPastSemesters(
    List<int> semesters, {
    ReportReplaceConfirm? confirmReplace,
    void Function(int index, int semester)? onProgress,
  }) async {
    if (semesters.isEmpty) {
      return const FetchResult(FetchOutcome.nothingNew, 'No past semesters to fetch.');
    }
    final account = _account;
    final creds = await _store.read();
    if (creds == null) {
      return const FetchResult(FetchOutcome.notEnrolled,
          'Connect your SVKM account first: Profile → Auto-Refresh from SAP.');
    }
    final prefs = await SharedPreferences.getInstance();
    if (credentialsRejected(prefs)) {
      return const FetchResult(FetchOutcome.rejected,
          'Your saved SVKM password was rejected. Update it in Profile → Auto-Refresh from SAP.');
    }
    if (!isWithinFetchWindow()) {
      return const FetchResult(FetchOutcome.outsideWindow,
          'The SVKM portal only allows attendance downloads between 6 PM and 7 AM. '
          'Please try again this evening.');
    }
    final List<SemesterFetch> fetched;
    try {
      fetched = await const PortalScraper().fetchSemesterReports(
        creds.username,
        creds.password,
        semesters,
        onProgress: onProgress,
      );
    } on PortalException catch (e) {
      // Only the sign-in throws here; per-semester failures come back below.
      if (e.code == 'invalid_credentials') {
        if (account == _account) await prefs.setBool(_rejectedKey, true);
        return const FetchResult(FetchOutcome.rejected,
            'The SVKM portal rejected your saved password. Update it in Profile → Auto-Refresh from SAP.');
      }
      debugPrint('[AutoRefresh] past fetch sign-in failed: $e');
      return FetchResult(FetchOutcome.failed, e.userMessage);
    } catch (_) {
      return const FetchResult(FetchOutcome.failed, 'Something went wrong. Please try again.');
    }
    if (account != _account) return _abandoned;
    await prefs.remove(_rejectedKey);

    // Each import switches the active semester to the one it wrote; put the
    // student back on the semester they were looking at.
    final openSemester = prefs.getInt('semester');
    final imported = <int>[];
    final failures = <int, String>{};
    var ownerMismatch = false;
    for (final f in fetched) {
      final report = f.report;
      if (report == null) {
        failures[f.semester] = _pastFetchError(f.error!, f.semester);
        continue;
      }
      try {
        final result = await _write(
          account,
          () => const AttendanceReportSyncService().syncFromBytes(
            report.bytes,
            confirmReplace: confirmReplace,
            expectedSemester: f.semester,
            updateProfile: false,
            backup: false,
          ),
        );
        if (result == null) {
          ownerMismatch = true;
          failures[f.semester] = 'looks like a different student or course';
        } else {
          imported.add(f.semester);
        }
      } on FormatException catch (e) {
        failures[f.semester] = e.message;
      } catch (_) {
        failures[f.semester] = 'could not be imported';
      }
    }
    if (account != _account) return _abandoned;
    if (openSemester != null) await _openSemester(prefs, openSemester);
    if (imported.isNotEmpty) {
      AppRefreshBus.instance.refreshAll();
      // One upload for the whole run instead of one per semester.
      await CloudSyncService().backupDataToCloud();
    }

    return _pastFetchResult(semesters, imported, failures, ownerMismatch);
  }

  static const _abandoned =
      FetchResult(FetchOutcome.nothingNew, 'The fetch was stopped.');

  /// One past semester — see [fetchPastSemesters].
  Future<FetchResult> fetchPastSemester(
    int semester, {
    ReportReplaceConfirm? confirmReplace,
  }) =>
      fetchPastSemesters([semester], confirmReplace: confirmReplace);

  static String _pastFetchError(PortalException e, int semester) => switch (e.code) {
        'semester_unavailable' => 'the SVKM portal doesn\'t list ${periodName(semester)} for your account',
        'not_started' => '${periodName(semester)} hasn\'t started yet',
        'no_pdf' => 'the portal had no attendance report for ${periodName(semester)}',
        'network' => 'could not reach the SVKM portal',
        'login_not_accepted' => 'SVKM\'s attendance page did not accept the login',
        'portal_error' => 'the SVKM portal is having problems right now',
        _ => 'the SVKM portal page was not what AttendEase expected',
      };

  static FetchResult _pastFetchResult(
    List<int> asked,
    List<int> imported,
    Map<int, String> failures,
    bool ownerMismatch,
  ) {
    String sems(Iterable<int> s) => s.length == 1 ? periodName(s.first) : 'Semesters ${s.join(', ')}';
    String sentence(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

    if (failures.isEmpty) {
      return FetchResult(FetchOutcome.imported, '${sems(imported)} fetched from the SAP portal.');
    }
    if (asked.length == 1) {
      final reason = failures.values.first;
      if (ownerMismatch) {
        return const FetchResult(FetchOutcome.ownerMismatch,
            'That report looks like a different student or course, so nothing was imported.');
      }
      return FetchResult(
        reason.contains('hasn\'t started') ? FetchOutcome.nothingNew : FetchOutcome.failed,
        '${sentence(reason)}.',
      );
    }
    final failed = failures.entries.map((e) => '${periodName(e.key)}: ${e.value}').join('; ');
    if (imported.isEmpty) {
      return FetchResult(FetchOutcome.failed, 'Nothing was imported. $failed.');
    }
    return FetchResult(FetchOutcome.imported, 'Fetched ${sems(imported)}. Not fetched: $failed.');
  }

  /// The semester the portal last reported as current, or null if no portal
  /// fetch has recorded one yet.
  Future<int?> currentSemester() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_currentSemesterKey);
  }

  Future<void> setCurrentSemester(int semester) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_currentSemesterKey, semester);
  }

  /// Whether the saved login is a junior college one: what the portal last
  /// listed for it, or before the first fetch, the profile's college section.
  Future<bool> isJuniorLogin() async {
    final current = await currentSemester();
    if (current != null) return isJuniorTerm(current);
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('college_type') == 'junior';
  }

  /// Puts the student on [semester]. Junior screens also read the `term` name,
  /// so the two always move together.
  static Future<void> _openSemester(SharedPreferences prefs, int semester) async {
    await prefs.setInt('semester', semester);
    if (isJuniorTerm(semester)) {
      await prefs.setString('term', periodName(semester));
    }
  }

  /// Reads stored creds → downloads the current semester's report → imports
  /// the PDF the same way a manual upload does. Callers gate the time window
  /// and cooldown first (see [manualFetch], [refreshIfStale]).
  ///
  /// A report with no new lectures is skipped rather than re-imported. When
  /// the portal has moved on to a new semester since the last fetch, the one
  /// before it is pulled once more on the same sign-in: refreshing stops at
  /// the new semester, so without this the old one's last weeks would never
  /// arrive.
  Future<AutoRefreshCheck> _scrapeAndImport({ReportReplaceConfirm? confirmReplace, int? firstFetch, bool manual = false}) async {
    final account = _account;
    final creds = await _store.read();
    if (creds == null) {
      if (firstFetch != null) throw const FormatException('Reconnect SAP in Profile.');
      return const AutoRefreshCheck(imported: false, message: 'Not connected.');
    }
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getInt(_currentSemesterKey);
    const sync = AttendanceReportSyncService();

    final PortalSession session;
    try {
      session = await const PortalScraper().signIn(creds.username, creds.password);
    } on PortalException catch (e) {
      if (e.code != 'invalid_credentials' || account != _account) rethrow;
      // A portal under load shows its login form again to a good password too.
      // In the background, a login that has worked before gets one more try
      // later on before the student is told to change it.
      final doubted = prefs.containsKey(_doubtedKey);
      if (!manual && !doubted && prefs.containsKey(_lastFetchedKey)) {
        await prefs.setBool(_doubtedKey, true);
        throw PortalException('login_unconfirmed', 'Login form shown again; will retry.');
      }
      await prefs.setBool(_rejectedKey, true);
      rethrow;
    }

    AttendanceReportSyncResult? result;
    final PortalReport report;
    String? finalized;
    var wrote = false;
    try {
      report = await session.fetch();
      if (firstFetch != null) {
        await prefs.reload();
        if (firstFetch != prefs.getInt(ScheduledFetchService.firstFetchKey) || (!manual && isPaused(prefs))) {
          throw StateError('The first fetch was cancelled.');
        }
      } else if (Firebase.apps.isNotEmpty &&
          await CloudSyncService().syncBidirectional(pullOnly: true) == 'restored') {
        // Another device backed up since the last sync. Building on its data
        // keeps this import from competing with it.
        AppRefreshBus.instance.refreshAll();
      }
      result = await _write(account, () async {
        final imported = await sync.syncFromBytes(
          report.bytes,
          confirmReplace: confirmReplace,
          expectedSemester: report.semester,
          skipIfUnchanged: true,
          backup: false,
        );
        await prefs.setInt(_lastFetchedKey, DateTime.now().millisecondsSinceEpoch);
        await prefs.remove(_openFailedKey);
        await prefs.remove(_rejectedKey);
        await prefs.remove(_doubtedKey);
        if (imported != null) await setCurrentSemester(report.semester);
        return imported;
      });
      wrote = result != null && !result.unchanged;

      // Only within one college: a login that has moved from a degree semester
      // to a junior term (or back) is a different student's.
      if (result != null &&
          previous != null &&
          previous < report.semester &&
          isJuniorTerm(previous) == isJuniorTerm(report.semester)) {
        // Best effort: the new semester is already in, so a hiccup here only
        // costs the old semester's last weeks, which a past-semester fetch can
        // still pick up.
        try {
          final old = await session.fetch(semester: previous);
          final oldResult = await _write(
            account,
            () => sync.syncFromBytes(
              old.bytes,
              expectedSemester: previous,
              updateProfile: false,
              skipIfUnchanged: true,
              backup: false,
            ),
          );
          if (oldResult != null && !oldResult.unchanged) {
            finalized = periodName(previous);
            wrote = true;
          }
        } catch (e) {
          debugPrint('[AutoRefresh] finalizing ${periodName(previous)} failed: $e');
        }
        // The old semester's import switched the open semester to it.
        await _write(account, () => _openSemester(prefs, report.semester));
      }
    } finally {
      session.close();
    }

    if (wrote && firstFetch == null) await CloudSyncService().backupDataToCloud();

    if (result == null) {
      return const AutoRefreshCheck(
        imported: false,
        needsConfirmation: true,
        message: 'The refreshed report looks like a different student or course, '
            'so nothing was imported.',
      );
    }
    final also = finalized == null ? '' : ' $finalized was completed too.';
    if (result.unchanged) {
      return AutoRefreshCheck(
        imported: finalized != null,
        unchanged: finalized == null,
        message: 'Already up to date — no new lectures on the portal.$also',
      );
    }
    return AutoRefreshCheck(
      imported: true,
      message: 'Attendance updated from the SAP portal (${result.periodLabel}).$also',
    );
  }

  Future<Map<String, dynamic>> status() async {
    final creds = await _store.read();
    if (creds == null) return {'enrolled': false};
    final u = creds.username;
    final masked =
        u.length <= 4 ? '••••' : '${u.substring(0, 2)}••••${u.substring(u.length - 2)}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return {
      'enrolled': true,
      'paused': isPaused(prefs),
      'usernameMasked': masked,
      if (credentialsRejected(prefs)) 'lastError': 'invalid_credentials',
    };
  }

  /// Verifies the pair against the live portal, then stores it on-device.
  /// Throws [FormatException] with user-facing text on a rejected password.
  /// Returns a warning when stored but the portal could not be reached to
  /// prove the pair works, else null.
  Future<String?> enroll(String username, String password) async {
    username = username.trim();
    final account = _account;
    String? warning;
    try {
      await const PortalScraper().verifyLogin(username, password);
    } on PortalException catch (e) {
      if (e.code == 'invalid_credentials') {
        throw const FormatException('The SVKM portal rejected this ID or password.');
      }
      warning = 'Saved, but the portal could not be reached to verify right now.';
    }
    // Logged out while the portal was being asked: this is not the next
    // account's login.
    if (account != _account) throw StateError('The account has changed.');
    await _store.write(username, password);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_openFailedKey);
    await prefs.remove(_rejectedKey);
    await prefs.remove(_doubtedKey);
    // "SAP password rejected" is no longer true.
    unawaited(NotificationService.clearFetchResult());
    return warning;
  }

  Future<void> disenroll() async {
    await abandonRuns();
    await _store.delete();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pausedKey);
    await prefs.remove(_lastFetchedKey);
    await prefs.remove(_openFailedKey);
    await prefs.remove(_rejectedKey);
    await prefs.remove(_doubtedKey);
    await prefs.remove(ScheduledFetchService.firstFetchKey);
    await prefs.remove(ScheduledFetchService.firstIssueKey);
    await prefs.remove(_legacyTermStartKey);
    await prefs.remove(_currentSemesterKey);
  }

  /// Re-stores the password for the already-enrolled account (e.g. after the
  /// student changed it on the SVKM portal). Verified against the portal first;
  /// the SVKM ID is kept as-is.
  Future<String?> updatePassword(String password) async {
    final creds = await _store.read();
    if (creds == null) {
      throw const FormatException('Enable auto-refresh first.');
    }
    final warning = await enroll(creds.username, password);
    final prefs = await SharedPreferences.getInstance();
    if (ScheduledFetchService.firstPending(prefs)) {
      await prefs.remove(ScheduledFetchService.firstIssueKey);
      await ScheduledFetchService.resumeFirstFetch(prefs);
    }
    return warning;
  }

}
