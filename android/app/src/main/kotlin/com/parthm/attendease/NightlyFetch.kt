package com.parthm.attendease

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar

// The nightly SAP fetch (lib/services/scheduled_fetch_service.dart), driven
// by an alarm rather than WorkManager.
//
// WorkManager ran it late or not at all on a Samsung phone: swiping the app
// out of recents is recorded as "user requested", which WorkManager takes for
// a force-stop, so the next time its job started the app it cancelled every
// job — the one starting included — and the low-memory killer ended the
// process before it re-queued it. An alarm doesn't care how the app was
// closed, and fires on the minute.
//
// Flow: an exact alarm (exact when the app's battery use is "Unrestricted",
// which exempts it from the exact-alarm permission; otherwise within 10
// minutes) → NightlyAlarmReceiver → NightlyFetchService, a short foreground
// service so the process is protected while it runs → NightlyRunner, a
// headless Flutter engine running the Dart entry point `nightlyFetchMain`,
// which fetches, notifies, and schedules the next alarm over
// NightlyChannel.

private const val TAG = "AttendEaseNightly"

/** Sets and clears the nightly alarm. */
object NightlyScheduler {
    private const val PREFS = "FlutterSharedPreferences"
    private const val ENABLED = "flutter.nightly_fetch_enabled"
    private const val PAUSED = "flutter.auto_refresh_paused"
    private const val HOUR = "flutter.nightly_fetch_hour"
    private const val MINUTE = "flutter.nightly_fetch_minute"
    private const val NEXT_AT = "flutter.nightly_fetch_next_at"

    /** Without exact alarms, Android delivers within this window instead. */
    private const val INEXACT_WINDOW_MS = 10 * 60 * 1000L

    fun isActive(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return prefs.getBoolean(ENABLED, false) && !prefs.getBoolean(PAUSED, false)
    }

    private fun alarmIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context,
        0,
        Intent(context, NightlyAlarmReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /**
     * Sets the alarm for [atMillis], replacing any earlier one. True when it
     * is exact (on the minute); false when Android only promised a 10-minute
     * window.
     */
    fun schedule(context: Context, atMillis: Long): Boolean {
        if (!isActive(context)) return false
        val alarms = context.getSystemService(AlarmManager::class.java)
        val intent = alarmIntent(context)
        val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()
        if (canExact) {
            try {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, intent)
                return true
            } catch (error: SecurityException) {
                Log.w(TAG, "exact alarm refused, using a window", error)
            }
        }
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.contains("flutter.sap_first_fetch_at")) {
            // Let the first import wake a dozing phone at the earliest permitted time.
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, intent)
        } else {
            alarms.setWindow(AlarmManager.RTC_WAKEUP, atMillis, INEXACT_WINDOW_MS, intent)
        }
        return false
    }

    fun cancel(context: Context) {
        context.getSystemService(AlarmManager::class.java).cancel(alarmIntent(context))
    }

    /**
     * Re-arms the alarm from the saved setting. Alarms don't survive a
     * reboot or an app update, so those land here (NightlyRescheduleReceiver).
     */
    fun rescheduleFromPrefs(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        try {
            if (!isActive(context)) return
            val now = System.currentTimeMillis()
            // A retry set for later tonight is kept; otherwise the next
            // occurrence of the chosen time.
            val saved = prefs.getLong(NEXT_AT, 0L)
            val at = if (saved > now) {
                saved
            } else if (prefs.contains("flutter.sap_first_fetch_at")) {
                maxOf(now + 1000L, prefs.getLong("flutter.sap_first_fetch_at", now))
            } else {
                nextOccurrence(prefs.getLong(HOUR, 21L).toInt(), prefs.getLong(MINUTE, 0L).toInt(), now, prefs.getBoolean("flutter.sap_daytime_setup", false))
            }
            val exact = schedule(context, at)
            Log.i(TAG, "re-armed for $at (exact=$exact)")
        } catch (error: Exception) {
            Log.w(TAG, "could not re-arm", error)
        }
    }

    private fun nextOccurrence(hour: Int, minute: Int, now: Long, useIst: Boolean): Long {
        val zone = if (useIst) java.util.TimeZone.getTimeZone("Asia/Kolkata") else java.util.TimeZone.getDefault()
        val at = Calendar.getInstance(zone).apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, hour)
            set(Calendar.MINUTE, minute)
            // A random second, as Dart does: students who picked the same
            // minute don't all sign in at once.
            set(Calendar.SECOND, (0..59).random())
            set(Calendar.MILLISECOND, 0)
        }
        if (at.timeInMillis <= now) at.add(Calendar.DAY_OF_YEAR, 1)
        return at.timeInMillis
    }
}

/** The Dart side's handle on the alarm, on both the app's engine and the run's. */
object NightlyChannel {
    private const val NAME = "com.parthm.attendease/nightly"

    fun attach(messenger: BinaryMessenger, context: Context, onRunFinished: (() -> Unit)? = null) {
        val app = context.applicationContext
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> {
                    val at = call.argument<Number>("at")?.toLong()
                    if (at == null) {
                        result.error("bad_args", "at is required", null)
                    } else {
                        result.success(NightlyScheduler.schedule(app, at))
                    }
                }
                "cancel" -> {
                    NightlyScheduler.cancel(app)
                    result.success(null)
                    if (onRunFinished == null) NightlyRunner.finish()
                }
                "runFinished" -> {
                    result.success(null)
                    // After the reply has gone back to Dart.
                    onRunFinished?.let { Handler(Looper.getMainLooper()).post(it) }
                }
                else -> result.notImplemented()
            }
        }
    }
}

/** Runs the Dart side of one nightly fetch in a headless Flutter engine. Main thread only. */
object NightlyRunner {
    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var onDone: (() -> Unit)? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val timeout = Runnable {
        Log.w(TAG, "run timed out")
        finish()
    }

    val isRunning: Boolean get() = onDone != null

    /**
     * Starts a run that gives up after [timeoutMs]; [done] is called once it
     * ends either way. False (and [done] never called) if one is already
     * going.
     */
    fun run(context: Context, timeoutMs: Long, done: () -> Unit): Boolean {
        if (isRunning) return false
        val app = context.applicationContext
        onDone = done
        // A foreground service doesn't keep the CPU awake; with the screen
        // off the phone would doze off mid-fetch.
        wakeLock = app.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "AttendEase:nightlyFetch")
            .apply {
                setReferenceCounted(false)
                acquire(timeoutMs)
            }
        main.postDelayed(timeout, timeoutMs)

        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationCompleteAsync(app, null, main) {
            if (!isRunning) return@ensureInitializationCompleteAsync // timed out meanwhile
            val flutter = FlutterEngine(app) // registers the app's plugins
            engine = flutter
            NightlyChannel.attach(flutter.dartExecutor.binaryMessenger, app) { finish() }
            flutter.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    "package:attend_ease/services/scheduled_fetch_service.dart",
                    "nightlyFetchMain",
                ),
            )
            Log.i(TAG, "run started")
        }
        return true
    }

    fun finish() {
        val done = onDone ?: return
        onDone = null
        main.removeCallbacks(timeout)
        engine?.destroy()
        engine = null
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        Log.i(TAG, "run finished")
        done()
    }
}

/** The alarm went off: run the fetch, protected by a foreground service when Android allows one. */
class NightlyAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!NightlyScheduler.isActive(context)) return
        Log.i(TAG, "alarm")
        if (NightlyFetchService.start(context)) return
        // Android refused the foreground service (the app is battery-
        // optimized). Run inside this receiver instead: its process is kept
        // alive while it runs, for up to a minute — enough for a normal fetch.
        val pending = goAsync()
        if (!NightlyRunner.run(context, RECEIVER_TIMEOUT_MS) { pending.finish() }) pending.finish()
    }

    private companion object {
        const val RECEIVER_TIMEOUT_MS = 50_000L
    }
}

/** Puts the alarm back after a reboot, an app update, or a clock change. */
class NightlyRescheduleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            -> NightlyScheduler.rescheduleFromPrefs(context)
        }
    }
}

/**
 * Hosts a nightly run as a short foreground service ("Fetching your
 * attendance from SAP…"): a plain background process at night is the first
 * thing the low-memory killer takes. shortService needs no Play Console
 * declaration and Android caps it at about 3 minutes; a fetch takes seconds.
 */
class NightlyFetchService : Service() {
    companion object {
        private const val CHANNEL_ID = "nightly_fetch_progress"
        private const val NOTIFICATION_ID = 1002
        private const val TIMEOUT_MS = 170_000L // inside shortService's 3 minutes

        /** False if Android won't let the app start one right now. */
        fun start(context: Context): Boolean = try {
            val service = Intent(context, NightlyFetchService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(service)
            } else {
                // Android 7 has no such call, and lets the app start a plain one.
                context.startService(service)
            }
            true
        } catch (error: Exception) {
            // ForegroundServiceStartNotAllowedException, mainly.
            Log.w(TAG, "foreground service not allowed: $error")
            false
        }
    }

    private var ownsRun = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            showProgress()
        } catch (error: Exception) {
            Log.w(TAG, "could not go foreground: $error")
        }
        if (!ownsRun) {
            ownsRun = NightlyRunner.run(this, TIMEOUT_MS) { stop() }
            if (!ownsRun) stop() // a run is already going elsewhere
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int) {
        // Android 14+: shortService's time is up.
        NightlyRunner.finish()
        stop()
    }

    override fun onDestroy() {
        if (ownsRun) NightlyRunner.finish()
        super.onDestroy()
    }

    private fun stop() {
        ownsRun = false
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun showProgress() {
        val notifications = getSystemService(NotificationManager::class.java)
        // Channels came with Android 8.
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Nightly fetch in progress", NotificationManager.IMPORTANCE_LOW),
            )
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_attendease)
            .setContentTitle("AttendEase")
            .setContentText("Fetching your attendance from SAP…")
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }
}
