package com.parthm.attendease

import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.SoundPool
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.pow
import kotlin.random.Random

/**
 * Plays the app's button sounds for Dart's `Sounds`.
 *
 * Only a phone on silent keeps them quiet. With the ringer on they are touch
 * sounds, at its ring and system volume. Vibrate and Do Not Disturb mute those,
 * so there they play as media, about as loud. Neither interrupts music.
 *
 * The files are beUI's; see third_party/beui_sounds/README.attendease.md.
 */
object UiSounds {
    private const val CHANNEL = "com.parthm.attendease/sounds"

    /**
     * Picked by ear: 0.35 was a little strong. Well under 1, so that media can be
     * turned up to match when its volume is low.
     */
    private const val VOLUME = 0.28f

    /** How loud touch sounds are on a phone never yet seen with its ringer on. */
    private const val USUAL_DB = -11f

    /** Below this, the volume is all the way down. */
    private const val MUTED_DB = -90f

    private val files = mapOf(
        "tap" to R.raw.sound_tap,
        "success" to R.raw.sound_success,
        "error" to R.raw.sound_error,
        "toggleOn" to R.raw.sound_toggle_on,
        "toggleOff" to R.raw.sound_toggle_off,
        "notify" to R.raw.sound_notify,
        "step" to R.raw.sound_step,
    )

    /** The files, loaded to be played one way. */
    private class Player(context: Context, usage: Int) {
        private val pool = SoundPool.Builder()
            .setMaxStreams(4)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(usage)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            .build()
        private val ids = files.mapValues { (_, file) -> pool.load(context, file, 1) }

        fun play(name: String, volume: Float) {
            val id = ids[name] ?: return
            // Repeated taps differ a little in pitch, as they do on beUI.
            val rate = if (name == "tap") 0.96f + Random.nextFloat() * 0.08f else 1f
            pool.play(id, volume, volume, 1, 0, rate)
        }
    }

    /** Kept for as long as the process, so a reopened app has them loaded. */
    private var touch: Player? = null
    private var media: Player? = null

    fun attach(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                // Loading takes a moment, so it is done before the first tap.
                "load" -> {
                    load(app)
                    result.success(null)
                }
                "play" -> {
                    play(app, call.arguments as? String ?: "tap")
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Both, because the phone can be put on vibrate while the app is open. */
    private fun load(context: Context) {
        touch = touch ?: Player(context, AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
        media = media ?: Player(context, AudioAttributes.USAGE_MEDIA)
    }

    private fun play(context: Context, name: String) {
        load(context)
        val audio = context.getSystemService(AudioManager::class.java)
        val doNotDisturb = context.getSystemService(NotificationManager::class.java)
            .currentInterruptionFilter
        val ringerOn = audio.ringerMode == AudioManager.RINGER_MODE_NORMAL &&
            doNotDisturb <= NotificationManager.INTERRUPTION_FILTER_ALL
        if (ringerOn) {
            rememberLoudness(context, audio)
            touch?.play(name, VOLUME)
        } else if (!isSilent(context, doNotDisturb)) {
            media?.play(name, mediaVolume(context, audio))
        }
    }

    /**
     * Whether the student put the phone on silent.
     *
     * `AudioManager.ringerMode` cannot tell: it also says silent all the while
     * Do Not Disturb is on. The setting holds the real one, except when Do Not
     * Disturb lets only alarms through, which writes silent there itself.
     */
    private fun isSilent(context: Context, doNotDisturb: Int): Boolean =
        doNotDisturb != NotificationManager.INTERRUPTION_FILTER_ALARMS &&
            Settings.Global.getInt(
                context.contentResolver,
                Settings.Global.MODE_RINGER,
                AudioManager.RINGER_MODE_NORMAL,
            ) == AudioManager.RINGER_MODE_SILENT

    /**
     * The volume that makes media as loud as touch sounds last were, as far as
     * the media volume allows. Before Android 9 there is no telling.
     */
    private fun mediaVolume(context: Context, audio: AudioManager): Float {
        val mediaDb = loudness(audio, AudioManager.STREAM_MUSIC) ?: return VOLUME
        val touchDb = saved(context).getFloat("touch_db", USUAL_DB)
        return (VOLUME * 10f.pow((touchDb - mediaDb) / 20)).coerceAtMost(1f)
    }

    private fun rememberLoudness(context: Context, audio: AudioManager) {
        val db = loudness(audio, AudioManager.STREAM_SYSTEM) ?: return
        val saved = saved(context)
        if (saved.getFloat("touch_db", 0f) != db) saved.edit().putFloat("touch_db", db).apply()
    }

    /** What the phone's speaker adds to a sound at the current volume. */
    private fun loudness(audio: AudioManager, stream: Int): Float? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        return audio.getStreamVolumeDb(
            stream,
            audio.getStreamVolume(stream),
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
        ).takeIf { it > MUTED_DB }
    }

    private fun saved(context: Context) =
        context.getSharedPreferences("ui_sounds", Context.MODE_PRIVATE)
}
