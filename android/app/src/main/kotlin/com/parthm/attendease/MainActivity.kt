package com.parthm.attendease

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import android.view.Display
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val incomingPdfChannel = "com.parthm.attendease/incoming_pdf"
    private val playReviewChannel = "com.parthm.attendease/play_review"
    private val batteryChannel = "com.parthm.attendease/battery"
    private val downloadsChannel = "com.parthm.attendease/downloads"
    private val hapticsChannel = "com.parthm.attendease/haptics"
    private val deviceChannel = "com.parthm.attendease/device"

    /** The channel Dart listens on, once the engine is up. Null before that. */
    private var incomingPdf: MethodChannel? = null

    /**
     * A PDF read from an intent that Dart has not collected yet.
     *
     * Cold start needs this: the launch intent is delivered in onCreate, well
     * before configureFlutterEngine runs, so there is nobody to push it to. Dart
     * pulls it with getInitialPdf instead, which clears the field — otherwise a
     * later resume would replay the same import.
     */
    private var pendingPdf: Map<String, Any?>? = null
    private var dartListeningForPdfs = false
    private val pdfReader = Executors.newSingleThreadExecutor()

    /**
     * Cap on an incoming file. A semester report is a few hundred KB; anything
     * past this is not one, and reading it into a byte array to hand across the
     * channel would be the expensive way to find that out.
     */
    private val maxPdfBytes = 25L * 1024 * 1024

    private companion object {
        /** Marks an intent whose PDF has already been handed to Dart. */
        const val EXTRA_PDF_CONSUMED = "com.parthm.attendease.PDF_CONSUMED"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestHighestRefreshRate()
    }

    override fun onDestroy() {
        pdfReader.shutdownNow()
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        // Some OEM skins (MIUI/HyperOS, ColorOS, OxygenOS) reset the window's
        // preferred mode when the app comes back from the background or after a
        // multi-window change, so ask again every time we are in front.
        requestHighestRefreshRate()
    }

    /**
     * Asks the display for its fastest refresh rate at the current resolution.
     *
     * Flutter draws at whatever rate the window's vsync runs at, and many
     * Android skins pin apps that do not ask to 60 Hz even on a 90/120/144 Hz
     * panel — so without this the app is capped at 60 fps no matter how cheap
     * its frames are. Same resolution only: picking a mode with a different
     * size would make the panel switch resolution, which is a visible blank.
     *
     * Idle cost is small: Flutter only produces frames while something is
     * moving, and LTPO panels still drop their own rate when nothing changes.
     */
    private fun requestHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val display: Display = (
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            }
        ) ?: return
        val current = display.mode
        val best = display.supportedModes
            .filter {
                it.physicalWidth == current.physicalWidth &&
                    it.physicalHeight == current.physicalHeight
            }
            .maxByOrNull { it.refreshRate }
            ?: return
        val params = window.attributes
        if (params.preferredDisplayModeId == best.modeId) return
        params.preferredDisplayModeId = best.modeId
        window.attributes = params
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.parthm.attendease/local_install",
        ).setMethodCallHandler { call, result ->
            val marker = File(noBackupFilesDir, "account-install-checked")
            try {
                when (call.method) {
                    "isFirstInstallLaunch" -> {
                        // An in-place update keeps the guest on that install,
                        // including upgrades from before this marker existed.
                        @Suppress("DEPRECATION")
                        val app = packageManager.getPackageInfo(packageName, 0)
                        result.success(!marker.exists() && app.firstInstallTime == app.lastUpdateTime)
                    }
                    "markInstallChecked" -> {
                        marker.createNewFile()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: IOException) {
                result.error("install_check_failed", error.javaClass.simpleName, null)
            }
        }

        // Which look the phone gets goes by its Android version. See
        // DeviceGlassScope.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "androidVersion" -> result.success(Build.VERSION.SDK_INT)
                    else -> result.notImplemented()
                }
            }

        incomingPdf =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, incomingPdfChannel).apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getInitialPdf" -> {
                            dartListeningForPdfs = true
                            result.success(pendingPdf)
                            pendingPdf = null
                        }
                        else -> result.notImplemented()
                    }
                }
            }

        // Opening Play's review page needs an explicit package and a
        // resolveActivity check, neither of which url_launcher exposes — see
        // PlayReviewLauncher.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, playReviewChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openReviewPage" -> {
                        val packageId = call.argument<String>("packageId") ?: packageName
                        result.success(PlayReviewLauncher.open(this, packageId))
                    }
                    else -> result.notImplemented()
                }
            }

        // The nightly SAP fetch only runs reliably when the app is exempt from
        // battery optimization ("Unrestricted" on Samsung): otherwise Android
        // defers its job in Doze, refuses to promote it to a foreground
        // service, and the low-memory killer can end it mid-fetch. Settings
        // checks the state and sends the student to App info to change it —
        // deliberately not ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, whose
        // permission Google Play restricts.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, batteryChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isUnrestricted" -> {
                        val power = getSystemService(POWER_SERVICE) as android.os.PowerManager
                        result.success(power.isIgnoringBatteryOptimizations(packageName))
                    }
                    "openAppBatterySettings" -> {
                        val opened = try {
                            startActivity(
                                Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                                    .setData(Uri.fromParts("package", packageName, null))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                            true
                        } catch (error: Exception) {
                            false
                        }
                        result.success(opened)
                    }
                    else -> result.notImplemented()
                }
            }

        // Saving an exported report to Downloads. See saveToDownloads.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, downloadsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "savePdf" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val name = call.argument<String>("name")
                        if (bytes == null || name == null) {
                            result.error("bad_args", "bytes and name are required", null)
                        } else {
                            try {
                                result.success(saveToDownloads(bytes, name))
                            } catch (error: Exception) {
                                result.error("save_failed", error.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Profile's "Vibration" switch. Flutter performs all haptics on the
        // decor view, including ones its own widgets ask for (date and time
        // pickers, text selection), so this flag is what makes "off" mean off.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, hapticsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setEnabled" -> {
                        window.decorView.isHapticFeedbackEnabled = call.arguments as? Boolean ?: true
                        result.success(null)
                    }
                    "play" -> {
                        playHaptic(
                            call.argument<String>("kind") ?: "tap",
                            call.argument<String>("strength") ?: "normal",
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // The sounds of the main buttons, and Profile's "Sounds" switch.
        UiSounds.attach(flutterEngine.dartExecutor.binaryMessenger, applicationContext)

        // The nightly SAP fetch's alarm (see NightlyFetch.kt).
        NightlyChannel.attach(flutterEngine.dartExecutor.binaryMessenger, applicationContext)

        // The launch intent. Parked rather than pushed: this runs during
        // onCreate, so Dart's main() has not registered its handler yet and a
        // push here would land on nobody. Dart pulls it with getInitialPdf.
        consumeIntent(intent)
    }

    /**
     * Touch feedback at the strength picked in Profile.
     *
     * Fingers tell vibrations apart by length and texture far better than by
     * force, so the five differ in kind: faint and light are the motor's tick,
     * normal its crisp click, and firm and strong ever longer pulses. Motors
     * without ticks and clicks get plain pulses, each level about half as long
     * again as the one below so they differ even where force cannot be set.
     */
    @Suppress("DEPRECATION")
    private fun playHaptic(kind: String, strength: String) {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
        if (!vibrator.hasVibrator()) return
        // Newer versions apply the phone's touch feedback switch themselves.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU &&
            Settings.System.getInt(contentResolver, Settings.System.HAPTIC_FEEDBACK_ENABLED, 1) == 0
        ) {
            return
        }

        val pulses = when (kind) {
            "success" -> 2
            "error" -> 3
            else -> 1
        }
        // A tap is the smallest of these and a removal the firmest.
        val weight = when (kind) {
            "tap", "selection" -> 0.65f
            "heavy" -> 1f
            else -> 0.8f
        }
        val (fullLength, force) = when (strength) {
            "faint" -> 14 to 55
            "light" -> 21 to 95
            "firm" -> 48 to 205
            "strong" -> 72 to 255
            else -> 32 to 150
        }
        val length = (fullLength * weight).toLong()
        val timings = LongArray(pulses * 2) { if (it % 2 == 1) length else if (it == 0) 0L else 80L }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            vibrator.vibrate(timings, -1)
            return
        }

        val ticks = strength == "faint" || strength == "light"
        val primitive = if (ticks) {
            VibrationEffect.Composition.PRIMITIVE_TICK
        } else {
            VibrationEffect.Composition.PRIMITIVE_CLICK
        }
        val effect = if (
            (ticks || strength == "normal") &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            vibrator.areAllPrimitivesSupported(primitive)
        ) {
            val scale = when (strength) {
                "faint" -> weight * 0.4f
                "light" -> weight * 0.8f
                else -> weight
            }
            VibrationEffect.startComposition().apply {
                repeat(pulses) { addPrimitive(primitive, scale, if (it == 0) 0 else 80) }
            }.compose()
        } else {
            VibrationEffect.createWaveform(
                timings,
                IntArray(pulses * 2) { if (it % 2 == 1) force else 0 },
                -1,
            )
        }

        // As touch feedback, so the phone's own settings for it still apply.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
        } else {
            vibrator.vibrate(
                effect,
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // singleTop: a PDF tapped while AttendEase is already running lands here
        // rather than in a new instance. Dart is listening by now, so push.
        setIntent(intent)
        consumeIntent(intent)
    }

    /**
     * Pulls a PDF out of [intent] and either pushes it to Dart or parks it for
     * the next getInitialPdf.
     *
     * Start the read during intent delivery so the activity's temporary URI
     * grant is available. Keep provider I/O off the activity thread.
     */
    private fun consumeIntent(intent: Intent?) {
        if (intent == null) return
        try {
            readPdfFrom(intent)
        } catch (error: RuntimeException) {
            // Any app can start this one with extras it cannot unpack, which
            // throws. That is not a reason to close.
            Log.w("AttendEase", "ignored an unreadable intent", error)
        }
    }

    private fun readPdfFrom(intent: Intent) {
        // The activity holds onto its intent, so a recreated activity — process
        // death, or any configuration change that outlives the portrait lock —
        // would read the same URI a second time and prompt to import a report
        // the user already dealt with. Mark it instead.
        if (intent.getBooleanExtra(EXTRA_PDF_CONSUMED, false)) return
        val uri = extractPdfUri(intent) ?: return
        pdfReader.execute {
            val payload = readPdf(uri)
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                intent.putExtra(EXTRA_PDF_CONSUMED, true)
                if (payload != null) {
                    if (dartListeningForPdfs) {
                        incomingPdf?.invokeMethod("onPdfReceived", payload)
                    } else {
                        pendingPdf = payload
                    }
                }
            }
        }
    }

    private fun extractPdfUri(intent: Intent?): Uri? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
            Intent.ACTION_SEND_MULTIPLE -> {
                val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                }
                // One report at a time — merging several has semantics of its own.
                list?.firstOrNull()
            }
            else -> null
        }
    }

    /**
     * Reads [uri] into a byte array plus its display name, or null if it cannot
     * be read. A failure is reported as "nothing arrived" rather than a crash:
     * the user tapped a file, and an unreadable one is a normal outcome.
     */
    private fun readPdf(uri: Uri): Map<String, Any?>? {
        return try {
            val size = querySize(uri)
            if (size != null && size > maxPdfBytes) return null
            val bytes = contentResolver.openInputStream(uri)?.use { input ->
                val output = ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    if (Thread.currentThread().isInterrupted) return null
                    val read = input.read(buffer)
                    if (read < 0) break
                    if (output.size().toLong() + read > maxPdfBytes) return null
                    output.write(buffer, 0, read)
                }
                output.toByteArray()
            } ?: return null
            // Trust the bytes, not the name or the declared type. WhatsApp and
            // Drive hand over opaque URIs with no .pdf anywhere in them
            // (content://com.whatsapp.provider.media/item/4eb68bb2-...), so the
            // file's own header is the only reliable way to tell a PDF from
            // whatever else the broad intent filters let through. Anything that
            // is not a PDF is dropped here rather than reaching the parser and
            // becoming a confusing "can't read this" dialog the user did not ask
            // for.
            if (!looksLikePdf(bytes)) return null
            mapOf("bytes" to bytes, "name" to (queryName(uri) ?: "report.pdf"))
        } catch (error: Exception) {
            null
        }
    }

    /** Whether [bytes] starts with the PDF magic number, `%PDF-`. */
    private fun looksLikePdf(bytes: ByteArray): Boolean {
        val magic = byteArrayOf(0x25, 0x50, 0x44, 0x46, 0x2D) // %PDF-
        if (bytes.size < magic.size) return false
        // Some producers pad with junk before the header, so scan a short
        // prefix rather than insisting it sits at offset zero.
        val limit = minOf(bytes.size - magic.size, 1024)
        for (start in 0..limit) {
            if (magic.indices.all { bytes[start + it] == magic[it] }) return true
        }
        return false
    }

    private fun querySize(uri: Uri): Long? = queryColumn(uri, OpenableColumns.SIZE) {
        if (it.isNull(0)) null else it.getLong(0)
    }

    private fun queryName(uri: Uri): String? = queryColumn(uri, OpenableColumns.DISPLAY_NAME) {
        if (it.isNull(0)) null else it.getString(0)
    } ?: uri.lastPathSegment?.substringAfterLast('/')

    /**
     * Writes [bytes] to the shared Downloads folder through MediaStore and
     * returns the name it was saved under, or null below Android 10, where
     * MediaStore.Downloads doesn't exist (Dart falls back to the system save
     * dialog there).
     *
     * Writing straight to /storage/emulated/0/Download needed a storage
     * permission the app doesn't have on Android 7–9 and is blocked by scoped
     * storage on 10, so the export always failed there; on 11+ it also failed
     * whenever a same-named file from an earlier install was already there.
     * MediaStore needs no permission and renames a clash to "name (1).pdf".
     */
    private fun saveToDownloads(bytes: ByteArray, name: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "application/pdf")
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            // Hidden from other apps until the bytes are fully written.
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("MediaStore refused the new download")
        try {
            resolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("Could not open the new download")
            resolver.update(
                uri,
                ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                null,
                null,
            )
        } catch (error: Exception) {
            resolver.delete(uri, null, null)
            throw error
        }
        return queryColumn(uri, MediaStore.MediaColumns.DISPLAY_NAME) {
            if (it.isNull(0)) null else it.getString(0)
        } ?: name
    }

    private fun <T> queryColumn(
        uri: Uri,
        column: String,
        read: (android.database.Cursor) -> T?,
    ): T? = try {
        contentResolver.query(uri, arrayOf(column), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) read(cursor) else null
        }
    } catch (error: Exception) {
        null
    }
}
