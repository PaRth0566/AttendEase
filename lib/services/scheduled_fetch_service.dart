import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart' show TimeOfDay, WidgetsFlutterBinding;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../database/attendance_dao.dart';
import '../database/subject_dao.dart';
import '../firebase_options.dart';
import 'auto_refresh_service.dart';
import 'notification_service.dart';

/// Entry point of the nightly fetch, run by WorkManager in a background
/// isolate — possibly with the app closed. Registered in `main()`.
@pragma('vm:entry-point')
void scheduledFetchDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    try {
      // The import backs up to the cloud for signed-in users, which needs
      // Firebase in this isolate too.
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
      }
    } catch (e) {
      debugPrint('[Nightly] Firebase init skipped: $e');
    }
    await ScheduledFetchService.runScheduled();
    // Always "success": the service schedules its own next run (or retry), so
    // WorkManager's own retry would only double up.
    return true;
  });
}

/// The user's nightly fetch setting.
class NightlySchedule {
  const NightlySchedule({required this.enabled, required this.time});
  final bool enabled;
  final TimeOfDay time;
}

/// Fetches attendance from SAP every night at a time the student picks, and
/// tells them with a notification — so a forgotten fetch doesn't mean waiting
/// until the portal opens again at 6 PM.
///
/// Scheduling is WorkManager: one one-off job at a time, for the next run,
/// re-registered after each run. It survives reboots, needs a network
/// connection, and may run a few minutes late (Android batches background
/// work), which is why the time only has to land inside the portal's
/// 6 PM–7 AM window rather than to the minute. No exact-alarm permission.
class ScheduledFetchService {
  ScheduledFetchService._();

  static const String _enabledKey = 'nightly_fetch_enabled';
  static const String _hourKey = 'nightly_fetch_hour';
  static const String _minuteKey = 'nightly_fetch_minute';

  static const String _uniqueName = 'attendease-nightly-fetch';
  static const String _taskName = 'nightlyFetch';

  static const TimeOfDay defaultTime = TimeOfDay(hour: 21, minute: 0);

  /// How long to wait before trying again after the portal couldn't be
  /// reached, while the window is still open.
  static const Duration _retryAfter = Duration(minutes: 30);

  /// Whether [time] is inside the portal's download window, 6:00 PM to
  /// 6:59 AM (it closes at 7).
  static bool isAllowedTime(TimeOfDay time) => time.hour >= 18 || time.hour < 7;

  /// The next moment at [time] strictly after [now], in [now]'s time zone.
  @visibleForTesting
  static DateTime nextRun(DateTime now, TimeOfDay time) {
    var at = DateTime(now.year, now.month, now.day, time.hour, time.minute);
    if (!at.isAfter(now)) at = DateTime(now.year, now.month, now.day + 1, time.hour, time.minute);
    return at;
  }

  /// Whether a retry [after] from [now] still lands before the window closes
  /// (with a little room so a late-running job doesn't miss it).
  @visibleForTesting
  static bool retryFitsWindow(DateTime now, Duration after) {
    final at = now.toUtc().add(const Duration(hours: 5, minutes: 30)).add(after);
    return at.hour >= 18 || at.hour < 6 || (at.hour == 6 && at.minute <= 30);
  }

  static Future<NightlySchedule> load() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return NightlySchedule(
      enabled: prefs.getBool(_enabledKey) ?? false,
      time: TimeOfDay(
        hour: prefs.getInt(_hourKey) ?? defaultTime.hour,
        minute: prefs.getInt(_minuteKey) ?? defaultTime.minute,
      ),
    );
  }

  /// Turns the nightly fetch on (or moves it) for [time], which must satisfy
  /// [isAllowedTime].
  static Future<void> enable(TimeOfDay time) async {
    if (!isAllowedTime(time)) {
      throw ArgumentError('Nightly fetch time must be between 6:00 PM and 6:59 AM.');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, true);
    await prefs.setInt(_hourKey, time.hour);
    await prefs.setInt(_minuteKey, time.minute);
    await _schedule(nextRun(DateTime.now(), time), replace: true);
  }

  static Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, false);
    if (kIsWeb) return;
    try {
      await Workmanager().cancelByUniqueName(_uniqueName);
    } catch (e) {
      debugPrint('[Nightly] cancel failed: $e');
    }
  }

  /// On app start: make sure a run is scheduled if the feature is on, without
  /// disturbing one (or a pending retry) that already is.
  static Future<void> ensureScheduled() async {
    final s = await load();
    if (!s.enabled) return;
    await _schedule(nextRun(DateTime.now(), s.time), replace: false);
  }

  // Run as a short foreground service: a plain background job sits at
  // the bottom of Android's priority list, and on a phone short of
  // memory the low-memory killer ended it a fraction of a second after
  // it started — before the fetch, and before it could queue the next
  // night. While the fetch runs (~10 s) a "Fetching…" notification shows
  // and the process is protected. `shortService` needs no Play Console
  // declaration. If Android refuses the promotion (Android 12+ allows it
  // when the app's battery use is "Unrestricted"), the plugin carries on
  // as a normal background job.
  static final ForegroundServiceConfig _foreground = ForegroundServiceConfig(
    notificationTitle: 'AttendEase',
    notificationText: 'Fetching your attendance from SAP…',
    notificationChannelId: 'nightly_fetch_progress',
    notificationChannelName: 'Nightly fetch in progress',
    notificationId: 1002,
    foregroundServiceType: ForegroundServiceType.shortService,
  );

  /// [replace] true swaps out whatever is scheduled (a new time from
  /// Settings); false keeps it (app start). [fromRun] is for a run scheduling
  /// its own successor: "replace" there would cancel the very job that is
  /// still finishing, so the next run is appended behind it instead
  /// (WorkManager's APPEND_OR_REPLACE, `update` in this plugin).
  static Future<void> _schedule(DateTime at, {required bool replace, bool fromRun = false}) async {
    if (kIsWeb) return;
    final delay = at.difference(DateTime.now());
    try {
      await Workmanager().registerOneOffTask(
        _uniqueName,
        _taskName,
        initialDelay: delay.isNegative ? Duration.zero : delay,
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: fromRun
            ? ExistingWorkPolicy.update
            : (replace ? ExistingWorkPolicy.replace : ExistingWorkPolicy.keep),
        foregroundServiceConfig: _foreground,
      );
      debugPrint('[Nightly] next run at $at');
    } catch (e) {
      debugPrint('[Nightly] could not schedule: $e');
    }
  }

  /// One scheduled run (from [scheduledFetchDispatcher]): fetch, notify, and
  /// schedule the next run — or a retry later tonight if the portal couldn't
  /// be reached.
  static Future<void> runScheduled() async {
    final s = await load();
    if (!s.enabled) return;
    final now = DateTime.now();

    NightlyFetchResult result;
    try {
      result = await const AutoRefreshService().scheduledFetch(now: now);
    } catch (e) {
      result = NightlyFetchResult(NightlyOutcome.failed, '$e');
    }
    debugPrint('[Nightly] ${result.outcome}: ${result.message ?? ''}');

    if (result.outcome == NightlyOutcome.failed && retryFitsWindow(now, _retryAfter)) {
      await _schedule(now.add(_retryAfter), replace: true, fromRun: true);
      return;
    }

    await _notify(result);
    await _schedule(nextRun(DateTime.now(), s.time), replace: true, fromRun: true);
  }

  static Future<void> _notify(NightlyFetchResult result) async {
    switch (result.outcome) {
      case NightlyOutcome.skipped:
        return;
      case NightlyOutcome.updated:
        await NotificationService.showFetchResult(
          title: 'Attendance updated',
          body: await _summary() ?? 'Your latest attendance has been fetched from SAP.',
        );
      case NightlyOutcome.upToDate:
        final summary = await _summary();
        await NotificationService.showFetchResult(
          title: 'Attendance is up to date',
          body: summary == null ? 'No new lectures on SAP since the last fetch.' : 'No new lectures. $summary',
        );
      case NightlyOutcome.rejected:
        await NotificationService.showFetchResult(
          title: 'SAP password rejected',
          body: 'The nightly fetch couldn\'t sign in. Update your password in '
              'Profile → Account Settings → Auto-Refresh.',
        );
      case NightlyOutcome.needsAttention:
        await NotificationService.showFetchResult(
          title: 'Attendance not updated',
          body: 'The report looked like a different student or course. Open '
              'AttendEase and fetch from the dashboard to check.',
        );
      case NightlyOutcome.failed:
        await NotificationService.showFetchResult(
          title: 'Couldn\'t fetch attendance tonight',
          body: 'The SVKM portal couldn\'t be reached. AttendEase will try again tomorrow night.',
        );
    }
  }

  /// "Sem 6 · 82.4% overall (311/377 lectures)" for the semester just
  /// fetched, or null when it can't be worked out.
  static Future<String?> _summary() async {
    try {
      final semester = await const AutoRefreshService().currentSemester();
      if (semester == null) return null;
      final subjects = await SubjectDao().getSubjectsBySemester(semester);
      final stats = await AttendanceDao().getAttendanceStats(semester);
      var attended = 0, total = 0;
      for (final subject in subjects) {
        final s = stats[subject.id];
        if (s == null) continue;
        attended += s['attended'] ?? 0;
        total += s['total'] ?? 0;
      }
      if (total == 0) return 'Sem $semester: no lectures recorded yet.';
      final pct = (attended / total * 100).toStringAsFixed(1);
      return 'Sem $semester · $pct% overall ($attended/$total lectures).';
    } catch (e) {
      debugPrint('[Nightly] summary failed: $e');
      return null;
    }
  }
}
