import 'dart:math' show Random;
import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart' show TimeOfDay, WidgetsFlutterBinding;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/attendance_dao.dart';
import '../database/subject_dao.dart';
import '../firebase_options.dart';
import 'auto_refresh_service.dart';
import 'notification_service.dart';
import 'cloud_sync_service.dart';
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

/// Why a whole night went by without a fetch.
enum MissedFetchReason {
  /// The phone had no internet at the chosen time, nor at any retry.
  offline,

  /// The fetch never ran: the phone was off, or Android had stopped the app.
  notRun,
}

/// A night without a fetch, to tell the student about when they open the app.
/// [time] is when it should have run.
class MissedFetch {
  const MissedFetch(this.reason, this.time);
  final MissedFetchReason reason;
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

  // Device-only. The first alarm and the recurring time have separate lifetimes.
  static const firstFetchKey = 'sap_first_fetch_at';
  static const daytimeSetupKey = 'sap_daytime_setup';
  static const firstIssueKey = 'sap_first_fetch_issue';
  static const _ist = Duration(hours: 5, minutes: 30);

  static TimeOfDay randomFirstTime(Random random) =>
      TimeOfDay(hour: 18, minute: random.nextInt(10));

  /// The chosen time in the IST report window following a daytime signup.
  static DateTime firstAttempt(DateTime signup, TimeOfDay time, int second) {
    if (!isAllowedTime(time)) throw ArgumentError.value(time);
    final day = signup.toUtc().add(_ist);
    return DateTime.utc(day.year, day.month, day.day + (time.hour < 7 ? 1 : 0),
        time.hour, time.minute, second).subtract(_ist);
  }

  static bool firstPending(SharedPreferences prefs) => prefs.containsKey(firstFetchKey);

  static DateTime? nextAttempt(SharedPreferences prefs) {
    final ms = prefs.getInt(_nextAtKey) ?? prefs.getInt(firstFetchKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<void> queueFirstFetch(DateTime signup, TimeOfDay time) async {
    final random = Random();
    final due = firstAttempt(signup, time, random.nextInt(60));
    var recurring = randomTime(random);
    while (recurring == time) {
      recurring = randomTime(random);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_hourKey, recurring.hour);
    await prefs.setInt(_minuteKey, recurring.minute);
    await prefs.setBool(_timeSettledKey, true);
    await prefs.setBool(daytimeSetupKey, true);
    await prefs.remove(firstIssueKey);
    await prefs.remove(_failedTriesKey);
    await prefs.remove(_failedWindowKey);
    await prefs.setInt(firstFetchKey, due.millisecondsSinceEpoch);
    await prefs.setInt(_nextAtKey, due.millisecondsSinceEpoch);
    await prefs.setBool(_enabledKey, true);
    await const AutoRefreshService().setPaused(false);
    try {
      await _schedule(due.isAfter(DateTime.now()) ? due : DateTime.now(), requiredAlarm: true);
    } catch (_) {
      await disable();
      await prefs.remove(firstFetchKey);
      await prefs.remove(daytimeSetupKey);
      throw const FormatException('Your phone could not schedule the first fetch. Please try again.');
    }
  }

  static const String _enabledKey = 'nightly_fetch_enabled';
  static const String _hourKey = 'nightly_fetch_hour';
  static const String _minuteKey = 'nightly_fetch_minute';

  /// When the alarm is set for (epoch ms), so a retry later tonight survives
  /// the app being opened or the phone rebooting.
  static const String _nextAtKey = 'nightly_fetch_next_at';

  /// Set once this phone's time is its own: given at random, or picked by the
  /// student. Missing on installs from when everyone started at [_oldDefault].
  static const String _timeSettledKey = 'nightly_fetch_time_settled';

  /// Set once a time saved by an earlier version has been brought into the
  /// evening, or the student has picked one since. From then on any time in the
  /// portal's window is theirs to keep.
  static const String _eveningKey = 'nightly_fetch_evening_settled';

  /// Set when a student's time was changed for them, until they've been told.
  static const String _movedKey = 'nightly_fetch_time_moved';

  static const TimeOfDay _oldDefault = TimeOfDay(hour: 21, minute: 0);

  /// A random time from 6:00 PM, when the portal opens, to 9:59 PM: the hours
  /// when most students' phones are on and online. Many turn the internet off
  /// overnight.
  @visibleForTesting
  static TimeOfDay randomTime(Random random) {
    final minute = random.nextInt(4 * 60);
    return TimeOfDay(hour: 18 + minute ~/ 60, minute: minute % 60);
  }

  /// Makes sure a time is saved, and that it isn't the old shared default. Once
  /// after an update, a time outside the evening ([isEveningTime]) gets a random
  /// one inside it, as many phones are offline later at night.
  ///
  /// Reads and writes without a gap in between, so two callers at app start
  /// can't each choose a time.
  static Future<void> _settleTime(SharedPreferences prefs) async {
    final settled = prefs.getBool(_timeSettledKey) ?? false;
    final evening = prefs.getBool(_eveningKey) ?? false;
    final hour = prefs.getInt(_hourKey);
    final minute = prefs.getInt(_minuteKey);
    final saved =
        hour == null || minute == null ? null : TimeOfDay(hour: hour, minute: minute);
    // Someone who chose 9:00 PM looks the same as someone who left it, so both
    // move, and [takeMovedTime] tells them.
    final moved = saved != null &&
        ((!evening && !isEveningTime(saved)) || (!settled && saved == _oldDefault));
    if (settled && evening && saved != null) return;
    final writes = [prefs.setBool(_timeSettledKey, true), prefs.setBool(_eveningKey, true)];
    if (saved == null || moved) {
      final time = randomTime(Random());
      writes
        ..add(prefs.setInt(_hourKey, time.hour))
        ..add(prefs.setInt(_minuteKey, time.minute));
    }
    if (moved) {
      // The alarm already set is for the old time, unless it's the first
      // fetch's, which has a time of its own.
      if (!firstPending(prefs)) writes.add(prefs.remove(_nextAtKey));
      if (prefs.getBool(_enabledKey) ?? false) writes.add(prefs.setBool(_movedKey, true));
    }
    await Future.wait(writes);
  }

  /// The new time, once, for a student whose nightly fetch was moved (see
  /// [_settleTime]); null when there is nothing to tell.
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

  /// How long to wait before trying again when the phone had no internet. These
  /// tries go on until the window closes and don't count towards [maxTries]:
  /// with no internet, nothing reaches the student's college account.
  static const Duration _offlineRetryAfter = Duration(minutes: 30);

  /// Why the last night's fetch was missed ([MissedFetchReason.name]), until
  /// the student has been told or a later night's fetch works.
  static const String _missedKey = 'nightly_fetch_missed';

  /// When the run now going began (epoch ms); gone once it has finished.
  static const String _startedKey = 'nightly_fetch_started_at';

  /// How late a run must be before it counts as never having run. Well past the
  /// 10 minutes Android may hold it back, and the few a run can take.
  static const Duration _notRunAfter = Duration(minutes: 30);

  /// The night that was missed, once; null when there is nothing to tell.
  static Future<MissedFetch?> takeMissedFetch() async {
    final schedule = await load();
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_missedKey);
    if (saved == null) return null;
    await prefs.remove(_missedKey);
    final reason = MissedFetchReason.values.asNameMap()[saved];
    // Opening the app fetches too, and may have made up for it.
    final madeUp = AutoRefreshService.fetchedSince(
        prefs, AutoRefreshService.fetchWindowStart(DateTime.now()));
    return reason == null || madeUp || !canRun(prefs)
        ? null
        : MissedFetch(reason, schedule.time);
  }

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

  /// Whether [time] is from 6:00 PM to 10:00 PM, when most phones are online.
  /// Only for the time a phone is given: a student may pick any that
  /// [isAllowedTime].
  static bool isEveningTime(TimeOfDay time) =>
      (time.hour >= 18 && time.hour < 22) || (time.hour == 22 && time.minute == 0);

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
    await prefs.setBool(_eveningKey, true);
    await prefs.remove(_movedKey);
    await prefs.remove(_missedKey); // it was about the old time

    if (firstPending(prefs)) {
      await ensureScheduled();
    } else {
      await _schedule(_recurringAlarm(prefs, DateTime.now(), time));
    }
  }

  static DateTime _recurringAlarm(SharedPreferences prefs, DateTime now, TimeOfDay time) {
    if (prefs.getBool(daytimeSetupKey) != true) return _nextAlarm(now, time);
    final ist = now.toUtc().add(_ist);
    var due = DateTime.utc(ist.year, ist.month, ist.day, time.hour, time.minute)
        .subtract(_ist);
    if (!due.isAfter(now)) due = due.add(const Duration(days: 1));
    return due.add(Duration(seconds: Random().nextInt(60)));
  }

  static Future<void> resumeFirstFetch(SharedPreferences prefs) async {
    if (!firstPending(prefs) || !canRun(prefs)) return;
    // A corrected password can use the current portal window immediately.
    await prefs.remove(_nextAtKey);
    await ensureScheduled();
  }

  static Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, false);
    await prefs.remove(_missedKey);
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

  static bool canRun(SharedPreferences prefs) =>
      (prefs.getBool(_enabledKey) ?? false) && !AutoRefreshService.isPaused(prefs);

  /// On app start or resume: make sure the alarm is set if nightly fetch is on — for a
  /// retry still pending tonight, or else the next occurrence of the chosen
  /// time. Setting it again is harmless (it replaces itself), and it brings
  /// the alarm back after a force-stop, which clears it.
  ///
  /// Every run sets the next one, so a saved time that is well past means that
  /// run never happened; it's noted for [takeMissedFetch].
  static Future<void> ensureScheduled() async {
    final s = await load();
    final prefs = await SharedPreferences.getInstance();
    if (!canRun(prefs)) return;
    final now = DateTime.now();
    final saved = prefs.getInt(_nextAtKey);
    final pending = saved == null ? null : DateTime.fromMillisecondsSinceEpoch(saved);
    final startedMs = prefs.getInt(_startedKey);
    final started = startedMs == null ? null : DateTime.fromMillisecondsSinceEpoch(startedMs);
    // A run that never came, or that began and was never heard from again. The
    // first fetch has its own screen that says where it's at.
    for (final due in [pending, started]) {
      if (due == null || firstPending(prefs) || now.difference(due) <= _notRunAfter) continue;
      if (due == started) await prefs.remove(_startedKey);
      if (!AutoRefreshService.fetchedSince(prefs, AutoRefreshService.fetchWindowStart(due))) {
        await prefs.setString(_missedKey, MissedFetchReason.notRun.name);
      }
    }
    if (pending != null && pending.isAfter(now)) {
      await _schedule(pending);
    } else if (firstPending(prefs)) {
      final due = DateTime.fromMillisecondsSinceEpoch(prefs.getInt(firstFetchKey)!);
      final open = const AutoRefreshService().isWithinFetchWindow(now);
      final next = open ? now.add(const Duration(seconds: 1))
          : firstAttempt(now, randomFirstTime(Random()), Random().nextInt(60));
      await _schedule(due.isAfter(now) ? due : next);
    } else {
      await _schedule(_recurringAlarm(prefs, now, s.time));
    }
  }

  /// Sets the alarm for [at], replacing whatever was set.
  static Future<void> _schedule(DateTime at, {bool requiredAlarm = false}) async {
    if (!_android) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (!canRun(prefs)) return;
      await prefs.setInt(_nextAtKey, at.millisecondsSinceEpoch);
      final exact = await _channel.invokeMethod<bool>('schedule', {'at': at.millisecondsSinceEpoch});
      debugPrint('[Nightly] next run at $at (${exact == true ? 'exact' : 'within 10 min'})');
    } catch (e) {
      debugPrint('[Nightly] could not schedule: $e');
      if (requiredAlarm) rethrow;
    }
  }

  /// One scheduled run (from [nightlyFetchMain]): fetch, notify, and
  /// schedule the next run — or a retry later tonight if it failed, up to
  /// [maxTries] tries, or if there was no internet, until the window closes.
  static Future<void> runScheduled({@visibleForTesting DateTime? at}) async {
    await load();
    final prefs = await SharedPreferences.getInstance();
    if (!canRun(prefs)) return;
    final now = at ?? DateTime.now();

    final first = prefs.getInt(firstFetchKey);
    final scheduled = nextAttempt(prefs);
    if (first != null && scheduled != null && scheduled.isAfter(now)) {
      await _schedule(scheduled);
      return;
    }
    if (first != null && !const AutoRefreshService().isWithinFetchWindow(now)) {
      await _schedule(firstAttempt(now, randomFirstTime(Random()), Random().nextInt(60)));
      return;
    }
    // Arm a fallback before starting the network request. Android may reclaim
    // the background engine before it has time to report an outcome.
    var firstRetryArmed = false;
    var firstTries = 0;
    if (first != null) {
      firstTries = await countFailedTry(prefs, now);
      firstRetryArmed = firstTries < maxTries && retryFitsWindow(now, _retryAfter);
      final fallback = firstRetryArmed ? now.add(_retryAfter)
          : _recurringAlarm(prefs, now, (await load()).time);
      await _schedule(fallback);
    } else {
      // Should this run be cut short, tomorrow's still happens, and the student
      // hears about tonight on opening the app (see [ensureScheduled]).
      await prefs.setInt(_startedKey, now.millisecondsSinceEpoch);
      await _schedule(_recurringAlarm(prefs, now, (await load()).time));
    }
    // Read before this run's own fetch overwrites it.
    final fetchedBefore = AutoRefreshService.lastFetched(prefs);
    final alreadyFetched = AutoRefreshService.fetchedSince(
        prefs, AutoRefreshService.fetchWindowStart(now));
    NightlyFetchResult result;
    try {
      result = await const AutoRefreshService().scheduledFetch(now: now);
    } catch (e) {
      result = NightlyFetchResult(NightlyOutcome.failed, '$e');
    }
    debugPrint('[Nightly] ${result.outcome}: ${result.message ?? ''}');
    final success = result.outcome == NightlyOutcome.updated || result.outcome == NightlyOutcome.upToDate;
    await prefs.reload();
    await prefs.remove(_startedKey);
    if (success) await prefs.remove(_missedKey);
    if (!canRun(prefs)) return;

    if (first != prefs.getInt(firstFetchKey)) return;
    if (first != null && success) {
      await finishFirstReport(first, result, now);
      return;
    } else if (first != null && result.outcome != NightlyOutcome.skipped) {
      await prefs.setString(firstIssueKey, result.outcome == NightlyOutcome.rejected
          ? 'SAP rejected your login. Update your password in SAP settings.'
          : result.message ?? 'SAP could not deliver your report yet.');
    }

    if (result.outcome == NightlyOutcome.failed && firstRetryArmed) return;
    if (first == null && result.outcome == NightlyOutcome.failed &&
        await countFailedTry(prefs, now) < maxTries &&
        retryFitsWindow(now, _retryAfter)) {
      await _schedule(now.add(_retryAfter));
      return;
    }
    if (result.outcome == NightlyOutcome.offline) {
      if (retryFitsWindow(now, _offlineRetryAfter)) {
        // Counted before it ran; with no internet it wasn't a try.
        if (first != null) await prefs.setInt(_failedTriesKey, firstTries - 1);
        await _schedule(now.add(_offlineRetryAfter));
        return;
      }
      if (first == null && !alreadyFetched) {
        await prefs.setString(_missedKey, MissedFetchReason.offline.name);
      }
    }
    await prefs.remove(_failedTriesKey);
    await prefs.remove(_failedWindowKey);

    final next = _recurringAlarm(prefs, at ?? DateTime.now(), (await load()).time);
    if (success) {
      await prefs.remove(_toldIssueKey);
      await _notify(result, next: next, since: fetchedBefore);
    } else if (result.outcome == NightlyOutcome.rejected ||
        (!alreadyFetched && await _isNews(prefs, result, now))) {
      // With tonight's attendance already in, a run that fails costs nothing.
      // A rejected password does: it stops every fetch from here on.
      await _notify(result, next: next);
    }
    await _schedule(next);
  }

  /// The last standing problem the student was told about, and when.
  static const String _toldIssueKey = 'nightly_fetch_told_issue';

  /// Whether a failed run is worth a notification. A semester that hasn't
  /// started stays that way for weeks, so the same standing problem is
  /// repeated once a week rather than every night.
  static Future<bool> _isNews(
    SharedPreferences prefs,
    NightlyFetchResult result,
    DateTime now,
  ) async {
    if (result.outcome != NightlyOutcome.needsAttention) return true;
    final told = prefs.getString(_toldIssueKey)?.split('|');
    if (told != null && told.length == 2 && told[1] == result.message) {
      final at = DateTime.fromMillisecondsSinceEpoch(int.tryParse(told[0]) ?? 0);
      if (now.difference(at).inDays < 7) return false;
    }
    await prefs.setString(
        _toldIssueKey, '${now.millisecondsSinceEpoch}|${result.message ?? ''}');
    return true;
  }

  /// Completes daytime setup after a SAP fetch or a manually imported PDF.
  static Future<void> finishFirstReport(int token, NightlyFetchResult? result, DateTime now) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (prefs.getInt(firstFetchKey) != token) return;
    await prefs.setBool('is_setup_complete', true);
    await prefs.remove(firstFetchKey);
    await prefs.remove(firstIssueKey);
    await prefs.remove(_failedTriesKey);
    await prefs.remove(_failedWindowKey);
    if (result != null) {
      await NotificationService.showFetchResult(
        dashboard: true,
        title: 'Your first SAP report is ready',
        body: '${await _summary() ?? ''}\nTap to open your dashboard.'.trim(),
      );
    }
    final nightly = await load();
    if (canRun(prefs)) await _schedule(_recurringAlarm(prefs, now, nightly.time));
    if (Firebase.apps.isNotEmpty) await CloudSyncService().backupDataToCloud();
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

  static Future<void> _notify(
    NightlyFetchResult result, {
    required DateTime next,
    DateTime? since,
  }) async {
    final text = notificationFor(
      result,
      next: next,
      since: since,
      summary: await _summary(),
    );
    if (text == null) return;
    await NotificationService.showFetchResult(title: text.title, body: text.body);
  }

  /// What to tell the student about a run: only what is true of it. [next] is
  /// when the fetch runs again, [since] when attendance was last fetched
  /// before it, and [summary] where the student stands now. Null: nothing.
  @visibleForTesting
  static ({String title, String body})? notificationFor(
    NightlyFetchResult result, {
    required DateTime next,
    DateTime? since,
    String? summary,
  }) {
    String clock(DateTime at) => DateFormat('EEE, h:mm a').format(at);
    final standing = summary == null ? '' : '\n$summary';
    return switch (result.outcome) {
      NightlyOutcome.skipped => null,
      NightlyOutcome.updated => (
        title: 'Attendance updated',
        body: '${result.message ?? 'SAP has new attendance for you.'}$standing',
      ),
      NightlyOutcome.upToDate => (
        title: 'No new attendance',
        body: since == null
            ? 'SAP has nothing new yet.$standing'
            : 'Nothing new on SAP since ${clock(since)}.$standing',
      ),
      NightlyOutcome.rejected => (
        title: 'SAP password rejected',
        body:
            'The SVKM portal didn\'t accept your saved password, so AttendEase '
            'has stopped trying. Update it in Profile → Auto-Refresh from SAP.',
      ),
      NightlyOutcome.needsAttention => (
        title: 'Attendance not updated',
        body: result.message ?? 'Open AttendEase and fetch from the dashboard to check.',
      ),
      NightlyOutcome.offline => (
        title: 'Couldn\'t fetch your attendance',
        body:
            'Your phone had no internet. Next try: ${clock(next)}. '
            'Open AttendEase to pick a time when it\'s usually on.',
      ),
      NightlyOutcome.failed => (
        title: 'Couldn\'t fetch your attendance',
        body:
            '${result.message ?? 'The SVKM portal couldn\'t be reached.'}\n'
            'Next try: ${clock(next)}.',
      ),
    };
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
