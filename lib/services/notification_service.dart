import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, visibleForTesting;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Local notifications on this device — today only the nightly SAP fetch's
/// "attendance updated" message (see [ScheduledFetchService]).
///
/// Safe to call from the background fetch's isolate as well as the app: each
/// isolate initialises the plugin once on first use. Android only; on web
/// every call is a no-op.
class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static void Function()? openDashboard;

  static Future<void> listenForTaps(void Function() navigate) async {
    openDashboard = navigate;
    try {
      await _init();
    } catch (error) {
      debugPrint('Notification tap handling unavailable: $error');
    }
  }

  static bool _ready = false;

  /// The status-bar icon (android/app/src/main/res/drawable), kept from
  /// resource shrinking by res/raw/keep.xml.
  static const String _icon = 'ic_stat_attendease';

  static const String _channelId = 'attendance_updates';
  static const String _channelName = 'Attendance updates';
  static const String _channelDescription =
      'Tells you when AttendEase has fetched your latest attendance from SAP.';

  /// One id for every fetch result, so a newer one replaces the last rather
  /// than stacking up a notification per night. Never 1002: that is the
  /// "Fetching…" one (NightlyFetch.kt), and Android takes it down, whatever it
  /// has since been replaced with, when the fetch ends.
  static const int _fetchResultId = 1001;

  static Future<void> _init() async {
    if (_ready || kIsWeb) return;
    await _plugin.initialize(
      onDidReceiveNotificationResponse: (response) {
        if (response.payload == 'dashboard') openDashboard?.call();
      },
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(_icon),
      ),
    );
    _ready = true;
  }

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Asks for permission to post notifications (a system prompt on Android
  /// 13+; granted by default below that). True when notifications can show.
  static Future<bool> requestPermission() async {
    if (kIsWeb) return false;
    await _init();
    final android = _android;
    if (android == null) return false;
    final granted = await android.requestNotificationsPermission();
    return granted ?? await android.areNotificationsEnabled() ?? false;
  }

  /// Whether this app may post notifications right now.
  static Future<bool> enabled() async {
    if (kIsWeb) return false;
    await _init();
    return await _android?.areNotificationsEnabled() ?? false;
  }

  /// Removes every notification this app has posted — on logout, so the last
  /// account's attendance summary doesn't stay in the shade.
  static Future<void> cancelAll() async {
    if (kIsWeb) return;
    await _init();
    await _plugin.cancelAll();
  }

  /// Takes down the last fetch's result, once something newer has made it out
  /// of date: "Couldn't fetch attendance" is wrong as soon as a fetch works.
  static Future<void> clearFetchResult() async {
    if (kIsWeb) return;
    try {
      await _init();
      await _plugin.cancel(id: _fetchResultId);
    } catch (e) {
      debugPrint('[Notify] could not clear: $e');
    }
  }

  /// Whether a notification at [now] should arrive without sound or vibration:
  /// 10 PM to 7 AM. A fetch that late may run while the student is asleep, and
  /// the result only has to be there in the morning.
  @visibleForTesting
  static bool isQuietHour(DateTime now) => now.hour >= 22 || now.hour < 7;

  /// Shows (or replaces) the nightly fetch's result, silently at night (see
  /// [isQuietHour]). Tapping it opens the app.
  static Future<void> showFetchResult({required String title, required String body, bool dashboard = false}) async {
    if (kIsWeb) return;
    try {
      await _init();
      if (dashboard && !await enabled()) return;
      await _plugin.show(
        id: _fetchResultId,
        payload: dashboard ? 'dashboard' : null,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription: _channelDescription,
            icon: _icon,
            silent: isQuietHour(DateTime.now()),
            styleInformation: BigTextStyleInformation(body),
          ),
        ),
      );
    } catch (e) {
      // A notification that can't show must never fail the fetch behind it.
      debugPrint('[Notify] could not show: $e');
    }
  }
}
