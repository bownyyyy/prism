package app.prism.next.prism_client

import android.Manifest
import android.app.ActivityManager.TaskDescription
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import kotlinx.coroutines.CompletableDeferred
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

internal fun microphoneGranted(permissions: Array<out String>, results: IntArray) =
    permissions.firstOrNull() == Manifest.permission.RECORD_AUDIO &&
        results.firstOrNull() == PackageManager.PERMISSION_GRANTED

internal class CapturePolicy(val flagSecure: Boolean) {
    val recentsScreenshotEnabled = !flagSecure
}

internal fun taskPane(dark: Boolean) =
    if (dark) R.color.prism_pane_dark else R.color.prism_pane_light

class MainActivity : FlutterActivity() {
    private val audio by lazy { AudioCaptureBridge(this) }
    private val alarms by lazy { ReminderAlarm(applicationContext) }
    private val vault by lazy { KeystoreBridge(applicationContext) }
    private val updates by lazy { UpdateInstaller(applicationContext) }
    private var permission: MethodChannel.Result? = null
    private var methods: MethodChannel? = null
    private var intentChannel: EventChannel? = null
    private var audioChannel: EventChannel? = null
    @Volatile private var connected = false
    private val zoneReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (connected && intent.action == Intent.ACTION_TIMEZONE_CHANGED) {
                methods?.invokeMethod("device.timeZoneChanged", null)
            }
        }
    }

    private fun elapsed() = android.os.SystemClock.uptimeMillis() - android.os.Process.getStartUptimeMillis()
    private fun stamp(stage: String) {
        if (BuildConfig.FLAVOR == "qa") android.util.Log.i("PrismQA", stage + "_ms=" + elapsed())
    }

    override fun onStart() {
        stamp("start")
        super.onStart()
        stamp("started")
    }

    override fun onResume() {
        super.onResume()
        isForeground.set(true)
        audio.resume()
        stamp("resume")
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // A system picker or permission dialog can return focus to DecorView.
        // Leave any focused platform view or accessibility control alone.
        if (hasFocus && (currentFocus == null || currentFocus === window.decorView)) {
            findViewById<FlutterView>(FLUTTER_VIEW_ID)?.requestFocus()
        }
    }

    private fun applyCapturePolicy(secure: Boolean) {
        val policy = CapturePolicy(secure)
        if (policy.flagSecure) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (Build.VERSION.SDK_INT >= 33) {
            setRecentsScreenshotEnabled(policy.recentsScreenshotEnabled)
        }
    }

    @Suppress("DEPRECATION")
    private fun applyWindowTheme(dark: Boolean) {
        val pane = getColor(taskPane(dark))
        window.setBackgroundDrawable(ColorDrawable(pane))
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = !dark
            isAppearanceLightNavigationBars = !dark
        }
        val task = when {
            Build.VERSION.SDK_INT >= 33 -> TaskDescription.Builder()
                .setLabel("Prism")
                .setPrimaryColor(pane)
                .setBackgroundColor(pane)
                .setStatusBarColor(Color.TRANSPARENT)
                .setNavigationBarColor(Color.TRANSPARENT)
                .build()
            Build.VERSION.SDK_INT >= 28 -> TaskDescription("Prism", 0, pane)
            else -> TaskDescription("Prism", null, pane)
        }
        setTaskDescription(task)
    }

    override fun onFlutterUiDisplayed() {
        stamp("first_surface")
        super.onFlutterUiDisplayed()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        stamp("activity")
        // Preload the library and preference index without exporting a key.
        val app = applicationContext
        // FlutterLoader is idempotent. Overlap native engine loading with
        // secure-window setup only for the UI, never for a widget or alarm.
        FlutterInjector.instance().flutterLoader().startInitialization(app)
        io.execute {
            runCatching {
                System.loadLibrary("sqlcipher")
                app.getSharedPreferences("prism_next_v2", 0).contains(KeyEnvelope.current)
            }
        }
        // Before the first frame, use the last known secure preference.
        applyCapturePolicy(getSharedPreferences("prism_privacy", 0).getBoolean("secure", false))
        super.onCreate(savedInstanceState)
        ContextCompat.registerReceiver(this, zoneReceiver, IntentFilter(Intent.ACTION_TIMEZONE_CHANGED),
            ContextCompat.RECEIVER_NOT_EXPORTED)
        stamp("engine")
        WindowCompat.setDecorFitsSystemWindows(window, false)
        applyWindowTheme(resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES)
        if (savedInstanceState == null) receive(intent)
    }

    // Ignore untrusted Dart arguments supplied by external intents. A QA
    // migration can only select its own app-private, explicitly named fixture.
    override fun getInitialRoute() = "/"
    override fun getCachedEngineId(): String? = null
    override fun getCachedEngineGroupId(): String? = null
    override fun shouldDestroyEngineWithHost() = true
    override fun getBackgroundMode() = FlutterActivityLaunchConfigs.BackgroundMode.opaque
    override fun getFlutterShellArgs(): FlutterShellArgs =
        if (BuildConfig.DEBUG) super.getFlutterShellArgs() else FlutterShellArgs(emptyArray<String>())


    override fun getDartEntrypointArgs(): List<String>? {
        if (BuildConfig.FLAVOR != "qa") return null
        val args = mutableListOf("--qa", "android", "--benchmark")
        val fixture = File(noBackupFilesDir, "prism.sqlite")
        if (intent.getStringExtra("legacy-vault") == fixture.absolutePath) {
            args += listOf("--legacy-vault", fixture.absolutePath)
        }
        return args
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent) {
        try { ShareInbox.accept(applicationContext, intent) }
        catch (_: Exception) { /* Reject malformed external parcels without logging their contents. */ }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        connected = true
        audioChannel = EventChannel(messenger, "$CHANNEL/audio").also { it.setStreamHandler(audio) }
        intentChannel = EventChannel(messenger, "$CHANNEL/intents").also { it.setStreamHandler(ShareInbox) }
        // The initial Flutter surface may occupy the main thread while the
        // driver creates a graphics context. Directory and vault lookups have
        // no Activity dependency and can already answer on a serial task queue.
        methods = MethodChannel(messenger, CHANNEL, StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).also { channel ->
            channel.setMethodCallHandler { call, reply ->
                if (!connected) return@setMethodCallHandler
                when (call.method) {
                    "device.timeZone", "storage.privateDirectory", "storage.legacyVaultPath",
                    "keystore.getOrCreateMasterKey", "keystore.unwrapLegacyKey" ->
                        dispatch(call, reply)
                    else -> runOnUiThread { if (connected) dispatch(call, reply) }
                }
            }
        }
        attachedChannel = methods
        isActive.set(true)
    }

    private fun dispatch(call: MethodCall, reply: MethodChannel.Result) {
        try {
            when (call.method) {
                "device.timeZone" -> reply.success(java.util.TimeZone.getDefault().id)
                "maps.open" -> {
                    val lat = checkNotNull(call.argument<Double>("latitude"))
                    val lon = checkNotNull(call.argument<Double>("longitude"))
                    require(lat in -90.0..90.0 && lon in -180.0..180.0)
                    val point = String.format(java.util.Locale.ROOT, "%.6f,%.6f", lat, lon)
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("geo:$point?q=$point")))
                    reply.success(true)
                }
                "storage.privateDirectory" -> {
                    stamp("directory")
                    reply.success(vault.privateDirectory.absolutePath)
                }
                "storage.legacyVaultPath" -> reply.success(if (BuildConfig.FLAVOR == "qa") null else vault.legacyVault.absolutePath)
                "update.capabilities" -> background(reply) { updates.capabilities() }
                "update.openInstallPermissionSettings" -> {
                    updates.openInstallPermissionSettings()
                    reply.success(null)
                }
                "update.verifyAndInstallApk" -> background(reply) {
                    updates.verifyAndInstallApk(
                        checkNotNull(call.argument<String>("apkPath")),
                        checkNotNull(call.argument<String>("expectedSha256")),
                        checkNotNull(call.argument<String>("expectedSignerSha256")),
                        call.argument<Number>("toBuild")?.toLong()
                    )
                }
                "update.cleanupUpdates" -> background(reply) { updates.cleanupUpdates() }
                "storage.consumeShare" -> background(reply) {
                    ShareInbox.consume(applicationContext, checkNotNull(call.arguments<List<String>>()))
                    null
                }
                "keystore.getOrCreateMasterKey" -> background(reply) {
                    stamp("key_request")
                    System.loadLibrary("sqlcipher")
                    WidgetSyncWorker.foregroundKey {
                        vault.getOrCreateMasterKey(checkNotNull(call.arguments<String>()))
                    }.also { stamp("key_ready") }
                }
                "keystore.unwrapLegacyKey" -> background(reply) { vault.unwrapLegacyKey() }
                "security.setFlagSecure", "privacy.setFlagSecure" -> {
                    val secure = checkNotNull(call.arguments<Boolean>())
                    applyCapturePolicy(secure)
                    getSharedPreferences("prism_privacy", 0).edit().putBoolean("secure", secure).apply()
                    reply.success(null)
                }
                "window.setTheme" -> {
                    applyWindowTheme(checkNotNull(call.arguments<Boolean>()))
                    reply.success(null)
                }
                "widget.setSyncEnabled" -> background(reply) {
                    WidgetSuite.setSyncEnabled(applicationContext, checkNotNull(call.arguments<Boolean>()))
                    null
                }
                "widget.publish" -> background(reply) {
                    WidgetSuite.publish(applicationContext, checkNotNull(call.argument<String>("snapshot")))
                    null
                }
                "audio.start" -> audio.start(reply)
                "audio.stop" -> { audio.stop(); reply.success(null) }
                "reminders.precision" -> {
                    if (call.arguments == true && Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                        permission == null) {
                        permission = reply
                        try {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), POST_NOTIFICATIONS)
                        } catch (_: Exception) {
                            permission = null
                            reply.success(alarms.precision())
                        }
                    } else reply.success(alarms.precision())
                }
                "reminders.schedule" -> background(reply) {
                    alarms.schedule(AlarmRow(checkNotNull(call.argument<String>("id")),
                        checkNotNull(call.argument<String>("token")), checkNotNull(call.argument<Number>("epochMs")).toLong()))
                }
                "reminders.cancel" -> background(reply) {
                    alarms.cancel(checkNotNull(call.argument<String>("id")))
                    null
                }
                "reminders.receipts" -> background(reply) { alarms.receipts() }
                "qa.flush" -> if (BuildConfig.FLAVOR == "qa") {
                    val micros = checkNotNull(call.arguments<Number>()).toLong()
                    android.util.Log.i("PrismQA", "draft_commit_us=$micros")
                    reply.success(null)
                } else reply.notImplemented()
                "qa.ready" -> if (BuildConfig.FLAVOR == "qa") {
                    reportFullyDrawn()
                    stamp("interactive_process")
                    val number = checkNotNull(call.argument<Number>("frame")).toLong()
                    val origin = android.os.Process.getStartUptimeMillis()
                    android.util.Log.i("PrismQA", "ready_frame=$number process_start=$origin")
                    reply.success(null)
                } else reply.notImplemented()
                else -> reply.notImplemented()
            }
        } catch (_: Exception) {
            reply.error("unavailable", null, null)
        }
    }

    private fun background(reply: MethodChannel.Result, task: () -> Any?) {
        io.execute {
            var value: Any? = null
            try {
                value = task()
                // MethodChannel.Result encodes bytes synchronously before return.
                if (connected) reply.success(value)
            } catch (_: Exception) {
                if (connected) reply.error("unavailable", null, null)
            } catch (_: UnsatisfiedLinkError) {
                if (connected) reply.error("native_asset", null, null)
            } finally {
                if (value is ByteArray) value.fill(0)
            }
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        when (code) {
            AudioCaptureBridge.MICROPHONE -> audio.permission(microphoneGranted(permissions, results))
            POST_NOTIFICATIONS -> {
                permission?.success(alarms.precision())
                permission = null
            }
            else -> super.onRequestPermissionsResult(code, permissions, results)
        }
    }

    override fun onPause() {
        isForeground.set(false)
        audio.pause()
        super.onPause()
    }

    override fun onStop() {
        audio.stop(interrupted = true)
        super.onStop()
    }

    override fun onDestroy() {
        unregisterReceiver(zoneReceiver)
        audio.destroy()
        super.onDestroy()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        connected = false
        if (attachedChannel === methods) {
            isActive.set(false)
            isForeground.set(false)
            attachedChannel = null
            handoff?.complete(false)
            handoff = null
        }
        permission?.error("cancelled", null, null)
        permission = null
        audio.destroy()
        ShareInbox.detach()
        methods?.setMethodCallHandler(null)
        audioChannel?.setStreamHandler(null)
        intentChannel?.setStreamHandler(null)
        methods = null
        audioChannel = null
        intentChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    internal companion object {
        val isActive = AtomicBoolean(false)
        val isForeground = AtomicBoolean(false)
        private var attachedChannel: MethodChannel? = null
        private var handoff: CompletableDeferred<Boolean>? = null

        // Main-thread only. Detachment completes any outstanding job as a
        // retry. The worker bounds this entire exchange to 25 seconds.
        suspend fun runAttachedBackgroundSync(): Boolean {
            val channel = attachedChannel ?: return false
            handoff?.let { return it.await() && attachedChannel === channel }
            val pending = CompletableDeferred<Boolean>()
            handoff = pending
            return try {
                channel.invokeMethod("widget.backgroundSync", null, object : MethodChannel.Result {
                    override fun success(result: Any?) { pending.complete(result == true) }
                    override fun error(code: String, message: String?, details: Any?) { pending.complete(false) }
                    override fun notImplemented() { pending.complete(false) }
                })
                pending.await() && attachedChannel === channel
            } finally {
                if (handoff === pending) handoff = null
            }
        }
        const val CHANNEL = "app.prism.next/android"
        private const val POST_NOTIFICATIONS = 2902
        private val io = Executors.newSingleThreadExecutor()
    }
}
