import 'dart:math' show Random;
import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart' show TimeOfDay, WidgetsFlutterBinding;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';

import '../database/attendance_dao.dart';
import '../database/subject_dao.dart';
import '../firebase_options.dart';
import 'auto_refresh_service.dart';
import 'notification_service.dart';
import 'portal/portal_scraper.dart' show fyjcSemester, periodName, syjcSemester;

/// The alarm side of the nightly fetch, in Android (NightlyFetch.kt).
const MethodChannel _channel = MethodChannel('com.parthm.attendease/nightly');

/// Entry point of one nightly fetch, run by Android's NightlyRunner in a
/// headless Flutter engine when the alarm goes off — usually with the app
/// closed. Tells Android when it's done so the engine and the foreground
/// service can go.
@pragma('vm:entry-point')
Future<void> nightlyFetchMain() async {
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
  try {
    await ScheduledFetchService.runScheduled();
  } catch (e) {
    debugPrint('[Nightly] run failed: $e');
  } finally {
    try {
      await _channel.invokeMethod<void>('runFinished');
    } catch (_) {}
  }
}

/// The user's nightly fetch setting. [time] is theirs if they picked one, else
/// the random one this phone was given (see [ScheduledFetchService.randomTime]).
class NightlySchedule {
  const NightlySchedule({required this.enabled, required this.time});
  final bool enabled;
  final TimeOfDay time;
}

/// Fetches attendance from SAP every night and tells the student with a
/// notification — so a forgotten fetch doesn't mean waiting until the portal
/// opens again at 6 PM.
///
/// Each phone gets its own random time, which the student can change. With one
/// default for everyone, nearly all of them would sign in to the college's
/// server in the same minute.
///
/// Scheduling is one Android alarm at a time, for the next run, set again
/// after each run (NightlyFetch.kt). It's exact — on the minute — once the
/// app's battery use is "Unrestricted", and otherwise within 10 minutes. It
/// survives reboots and app updates, and doesn't care whether the app was
/// swiped away. Android only.
class ScheduledFetchService {
  ScheduledFetchService._();

  static const String _enabledKey = 'nightly_fetch_enabled';
  static const String _hourKey = 'nightly_fetch_hour';
  static const String _minuteKey = 'nightly_fetch_minute';

  /// When the alarm is set for (epoch ms), so a retry later tonight survives
  /// the app being opened or the phone rebooting.
  static const String _nextAtKey = 'nightly_fetch_next_at';

  /// Set once this phone's time is its own: given at random, or picked by the
  /// student. Missing on installs from when everyone started at [_oldDefault].
  static const String _timeSettledKey = 'nightly_fetch_time_settled';

  /// Set when a student was moved off [_oldDefault], until they've been told.
  static const String _movedKey = 'nightly_fetch_time_moved';

  static const TimeOfDay _oldDefault = TimeOfDay(hour: 21, minute: 0);

  /// How many phones in ten get a time after midnight, when the teachers have
  /// had the evening to mark lectures. The rest get one from 7 PM.
  static const int _afterMidnightInTen = 8;

  /// A random time from 7:00 PM to 5:59 AM, mostly after midnight. It stops an
  /// hour before the portal closes so a failed fetch still has its retries.
  @visibleForTesting
  static TimeOfDay randomTime(Random random) {
    final minute = random.nextInt(10) < _afterMidnightInTen
        ? random.nextInt(6 * 60)
        : 19 * 60 + random.nextInt(5 * 60);
    return TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
  }

  /// Makes sure a time is saved, and that it isn't the old shared default.
  ///
  /// Reads and writes without a gap in between, so two callers at app start
  /// can't each choose a time.
  static Future<void> _settleTime(SharedPreferences prefs) async {
    if (prefs.getBool(_timeSettledKey) ?? false) return;
    final hour = prefs.getInt(_hourKey);
    final minute = prefs.getInt(_minuteKey);
    // Someone who chose 9:00 PM looks the same as someone who left it, so both
    // move, and [takeMovedTime] tells them.
    final moved = hour == _oldDefault.hour && minute == _oldDefault.minute;
    final writes = [prefs.setBool(_timeSettledKey, true)];
    if (hour == null || minute == null || moved) {
      final time = randomTime(Random());
      writes
        ..add(prefs.setInt(_hourKey, time.hour))
        ..add(prefs.setInt(_minuteKey, time.minute));
    }
    if (moved) {
      // The alarm already set is for the old time.
      writes.add(prefs.remove(_nextAtKey));
      if (prefs.getBool(_enabledKey) ?? false) writes.add(prefs.setBool(_movedKey, true));
    }
    await Future.wait(writes);
  }

  /// The new time, once, for a student whose nightly fetch was moved off the
  /// old shared 9:00 PM; null when there is nothing to tell.
  static Future<TimeOfDay?> takeMovedTime() async {
    final schedule = await load();
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(_movedKey) ?? false)) return null;
    await prefs.remove(_movedKey);
    return schedule.enabled ? schedule.time : null;
  }

  /// How long to wait before trying again after the portal couldn't be
  /// reached, while the window is still open.
  static const Duration _retryAfter = Duration(minutes: 15);

  /// How many times one night's fetch is tried. Each try signs in to the
  /// student's college account, so a problem that lasts must not go on all
  /// night.
  @visibleForTesting
  static const int maxTries = 3;

  /// Failed tries so far, and the download window they were made in (its start,
  /// epoch ms), so a count left over from another night is never carried on.
  static const String _failedTriesKey = 'nightly_fetch_failed_tries';
  static const String _failedWindowKey = 'nightly_fetch_failed_window';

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

  /// [nextRun] at a random second of its minute, so students who picked the
  /// same time still don't all sign in at once.
  static DateTime _nextAlarm(DateTime now, TimeOfDay time) =>
      nextRun(now, time).add(Duration(seconds: Random().nextInt(60)));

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
    await _settleTime(prefs);
    return NightlySchedule(
      enabled: prefs.getBool(_enabledKey) ?? false,
      time: TimeOfDay(hour: prefs.getInt(_hourKey)!, minute: prefs.getInt(_minuteKey)!),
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
    await prefs.setBool(_timeSettledKey, true);
    await prefs.remove(_movedKey);
    await _schedule(_nextAlarm(DateTime.now(), time));
  }

  static Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, false);
    await cancelPending();
  }

  /// Cancels the current alarm while keeping the user's nightly preference.
  static Future<void> cancelPending() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_nextAtKey);
    if (!_android) return;
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (e) {
      debugPrint('[Nightly] cancel failed: $e');
    }
  }

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool _canRun(SharedPreferences prefs) =>
      (prefs.getBool(_enabledKey) ?? false) && !AutoRefreshService.isPaused(prefs);

  /// On app start or resume: make sure the alarm is set if nightly fetch is on — for a
  /// retry still pending tonight, or else the next occurrence of the chosen
  /// time. Setting it again is harmless (it replaces itself), and it brings
  /// the alarm back after a force-stop, which clears it.
  static Future<void> ensureScheduled() async {
    final s = await load();
    final prefs = await SharedPreferences.getInstance();
    if (!_canRun(prefs)) return;
    final now = DateTime.now();
    final saved = prefs.getInt(_nextAtKey);
    final pending = saved == null ? null : DateTime.fromMillisecondsSinceEpoch(saved);
    await _schedule(pending != null && pending.isAfter(now) ? pending : _nextAlarm(now, s.time));
  }

  /// Sets the alarm for [at], replacing whatever was set.
  static Future<void> _schedule(DateTime at) async {
    if (!_android) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (!_canRun(prefs)) return;
      await prefs.setInt(_nextAtKey, at.millisecondsSinceEpoch);
      final exact = await _channel.invokeMethod<bool>('schedule', {'at': at.millisecondsSinceEpoch});
      debugPrint('[Nightly] next run at $at (${exact == true ? 'exact' : 'within 10 min'})');
    } catch (e) {
      debugPrint('[Nightly] could not schedule: $e');
    }
  }

  /// One scheduled run (from [nightlyFetchMain]): fetch, notify, and
  /// schedule the next run — or a retry later tonight if it failed, up to
  /// [maxTries] tries.
  static Future<void> runScheduled({@visibleForTesting DateTime? at}) async {
    final s = await load();
    final prefs = await SharedPreferences.getInstance();
    if (!_canRun(prefs)) return;
    final now = at ?? DateTime.now();

    NightlyFetchResult result;
    try {
      result = await const AutoRefreshService().scheduledFetch(now: now);
    } catch (e) {
      result = NightlyFetchResult(NightlyOutcome.failed, '$e');
    }
    debugPrint('[Nightly] ${result.outcome}: ${result.message ?? ''}');
    await prefs.reload();
    if (!_canRun(prefs)) return;

    if (result.outcome == NightlyOutcome.failed &&
        await countFailedTry(prefs, now) < maxTries &&
        retryFitsWindow(now, _retryAfter)) {
      await _schedule(now.add(_retryAfter));
      return;
    }
    await prefs.remove(_failedTriesKey);
    await prefs.remove(_failedWindowKey);

    await _notify(result);
    await _schedule(_nextAlarm(at ?? DateTime.now(), s.time));
  }

  /// Records a failed try made at [now] and returns how many tonight has had.
  @visibleForTesting
  static Future<int> countFailedTry(SharedPreferences prefs, DateTime now) async {
    final window = AutoRefreshService.fetchWindowStart(now).millisecondsSinceEpoch;
    final before =
        prefs.getInt(_failedWindowKey) == window ? prefs.getInt(_failedTriesKey) ?? 0 : 0;
    await prefs.setInt(_failedWindowKey, window);
    await prefs.setInt(_failedTriesKey, before + 1);
    return before + 1;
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
              'Profile → Auto-Refresh from SAP.',
        );
      case NightlyOutcome.needsAttention:
        await NotificationService.showFetchResult(
          title: 'Attendance not updated',
          body: result.message ?? 'Open AttendEase and fetch from the dashboard to check.',
        );
      case NightlyOutcome.failed:
        await NotificationService.showFetchResult(
          title: 'Couldn\'t fetch attendance tonight',
          body: '${result.message ?? 'The SVKM portal couldn\'t be reached.'}\n'
              'AttendEase will try again tomorrow night.',
        );
    }
  }

  /// "Sem 6 · 82.4% overall (311/377 lectures)" for the semester just
  /// fetched, or null when it can't be worked out.
  static Future<String?> _summary() async {
    try {
      final semester = await const AutoRefreshService().currentSemester();
      if (semester == null) return null;
      final label = semester == fyjcSemester || semester == syjcSemester
          ? periodName(semester)
          : 'Sem $semester';
      final subjects = await SubjectDao().getSubjectsBySemester(semester);
      final stats = await AttendanceDao().getAttendanceStats(semester);
      var attended = 0, total = 0;
      for (final subject in subjects) {
        final s = stats[subject.id];
        if (s == null) continue;
        attended += s['attended'] ?? 0;
        total += s['total'] ?? 0;
      }
      if (total == 0) return '$label: no lectures recorded yet.';
      final pct = (attended / total * 100).toStringAsFixed(1);
      return '$label · $pct% overall ($attended/$total lectures).';
    } catch (e) {
      debugPrint('[Nightly] summary failed: $e');
      return null;
    }
  }
}
