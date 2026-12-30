package app.prism.next.prism_client

import android.content.Context
import android.os.UserManager
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.Semaphore

// Called on the main thread so activity attachment cannot race the decision
// to start a headless engine. Both foreground and paused owners use Dart RPC.
internal suspend fun runWidgetJob(
    attached: Boolean,
    vault: Semaphore,
    handoff: suspend () -> Boolean,
    cold: suspend () -> Boolean
): Boolean {
    if (attached) return handoff()
    if (!vault.tryAcquire()) return false
    return try { cold() } finally { vault.release() }
}

class WidgetSyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val app = applicationContext
        if (!app.getSystemService(UserManager::class.java).isUserUnlocked) return Result.retry()
        return try {
            val ok = withTimeoutOrNull(25_000L) {
                if (!WidgetSyncScheduler.enabled(app)) return@withTimeoutOrNull true
                withContext(Dispatchers.Main) {
                    runWidgetJob(MainActivity.isActive.get(), vault,
                        handoff = { MainActivity.runAttachedBackgroundSync() },
                        cold = { runEngine(app) })
                }
            }
            if (ok == true) Result.success() else Result.retry()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            Result.retry()
        } catch (_: UnsatisfiedLinkError) {
            Result.retry()
        }
    }

    private suspend fun runEngine(app: Context): Boolean {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationComplete(app, null)
        // No generated plugins, platform views or activity channels.
        val engine = FlutterEngine(app, null, false)
        try {
            val complete = CompletableDeferred<Boolean>()
            val keys = KeystoreBridge(app)
            val messenger = engine.dartExecutor.binaryMessenger
            val channel = MethodChannel(messenger, MainActivity.CHANNEL, StandardMethodCodec.INSTANCE,
                messenger.makeBackgroundTaskQueue())
            channel.setMethodCallHandler { call, reply ->
                try {
                    when (call.method) {
                        "device.timeZone" -> reply.success(java.util.TimeZone.getDefault().id)
                        "storage.privateDirectory" -> reply.success(keys.privateDirectory.absolutePath)
                        "keystore.getOrCreateMasterKey" -> {
                            System.loadLibrary("sqlcipher")
                            val key = keys.getOrCreateMasterKey(checkNotNull(call.arguments<String>()))
                            try { reply.success(key) } finally { key.fill(0) }
                        }
                        "widget.publish" -> {
                            WidgetSuite.publish(app, checkNotNull(call.argument<String>("snapshot")))
                            reply.success(null)
                        }
                        "widget.syncComplete" -> {
                            reply.success(null)
                            complete.complete(call.arguments == true)
                        }
                        else -> reply.notImplemented()
                    }
                } catch (_: Exception) {
                    reply.error("unavailable", null, null)
                } catch (_: UnsatisfiedLinkError) {
                    reply.error("native_asset", null, null)
                }
            }
            engine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "widgetBackgroundSyncMain")
            )
            return complete.await()
        } finally {
            engine.destroy()
        }
    }

    internal companion object {
        private val vault = Semaphore(1, true)

        // If the activity starts mid-sync, hold only its background key request
        // until Dart has closed the worker and the main thread destroys its engine.
        fun foregroundKey(read: () -> ByteArray): ByteArray {
            vault.acquire()
            return try { read() } finally { vault.release() }
        }
    }
}
