package app.prism.next.prism_client

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.Executors

internal object BoundedCopy {
    const val limit = 8 * 1024 * 1024
    fun transfer(source: InputStream, dest: OutputStream): Int {
        var total = 0
        val buffer = ByteArray(32 * 1024)
        try {
            while (true) {
                val n = source.read(buffer)
                if (n < 0) break
                require(n > 0 && total <= limit - n)
                dest.write(buffer, 0, n)
                total += n
            }
            require(total > 0)
            return total
        } finally {
            buffer.fill(0)
        }
    }
}

/** One closed set for both the launcher PendingIntents and the inbound channel. */
internal enum class WidgetAction(val value: String, val requestCode: Int) {
    TODAY("today", 31),
    WRITE("write", 32),
    VOICE("voice", 33),
    ASK_AI("ask_ai", 34),
    NOTES("notes", 35);

    companion object {
        const val EXTRA = "widget_action"

        fun event(action: String?, capture: Boolean, share: Boolean): Map<String, Any>? {
            if (share) return null
            val allowed = entries.firstOrNull { it.value == action }
            return when {
                allowed != null -> mapOf("type" to EXTRA, "action" to allowed.value)
                capture -> mapOf("capture" to true)
                else -> null
            }
        }
    }
}

/** Activity recreation keeps pending cold intents. Never retain an Activity. */
internal object ShareInbox : EventChannel.StreamHandler {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private val waiting = ArrayDeque<Map<String, Any?>>()

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        while (waiting.isNotEmpty()) deliver(waiting.removeFirst())
    }
    override fun onCancel(arguments: Any?) { sink = null }
    fun detach() { sink = null }

    private fun deliver(data: Map<String, Any?>) {
        val target = sink
        if (target == null) waiting.addLast(data)
        else if (data["error"] == true) target.error("share_unavailable", null, null)
        else target.success(data)
    }

    fun accept(app: Context, intent: Intent) {
        // Copy only granted content streams, never external file paths,
        // EXTRA_HTML_TEXT or command-line options from another application.
        val share = intent.action == Intent.ACTION_SEND
        val widget = WidgetAction.event(intent.getStringExtra(WidgetAction.EXTRA),
            intent.getBooleanExtra("capture", false), share)
        if (widget == null && !share) return
        val mime = intent.type.orEmpty()
        val text = if (share) intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() else null
        @Suppress("DEPRECATION")
        val image = if (share && mime.startsWith("image/")) {
            if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            else intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        } else null
        val stream = image ?: if (share && mime.startsWith("image/"))
            intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri else null
        io.execute {
            val event = try {
                widget ?: run {
                    require(mime == "text/plain" || mime.startsWith("image/"))
                    require((text?.length ?: 0) <= 512 * 1024)
                    val paths = if (mime == "text/plain") emptyList()
                        else listOf(copyImage(app, checkNotNull(stream)).absolutePath)
                    require(!text.isNullOrBlank() || paths.isNotEmpty())
                    mapOf("type" to "share", "text" to text, "files" to paths)
                }
            } catch (_: Exception) { mapOf("error" to true) }
            main.post { deliver(event) }
        }
    }

    private fun copyImage(app: Context, uri: Uri): File {
        require(uri.scheme == "content" && !uri.authority.isNullOrBlank())
        val dir = File(app.cacheDir, "shared_inbox")
        check(dir.isDirectory || dir.mkdirs())
        // Failed/cancelled transfers never remain in the inbox indefinitely.
        val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
        dir.listFiles()?.filter { it.name.startsWith("shared-") && it.lastModified() < cutoff }
            ?.forEach { it.delete() }
        val output = File.createTempFile("shared-", ".part", dir)
        try {
            checkNotNull(app.contentResolver.openInputStream(uri)).use { source ->
                output.outputStream().use { dest -> BoundedCopy.transfer(source, dest) }
            }
            val options = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeFile(output.absolutePath, options)
            require(options.outWidth > 0 && options.outHeight > 0 &&
                options.outWidth.toLong() * options.outHeight <= 100_000_000)
            // Some senders use image/* or an inaccurate MIME type. Trust
            // decoded image bounds and the decoder's format, never the URI.
            val detected = when (options.outMimeType) {
                "image/jpeg", "image/jpg" -> ".jpg"
                "image/png" -> ".png"
                "image/gif" -> ".gif"
                "image/webp" -> ".webp"
                "image/heic" -> ".heic"
                "image/heif" -> ".heif"
                "image/avif" -> ".avif"
                "image/bmp", "image/x-ms-bmp" -> ".bmp"
                else -> throw IllegalArgumentException()
            }
            val renamed = File(dir, output.nameWithoutExtension + detected)
            check(!renamed.exists() && output.renameTo(renamed))
            return renamed
        } catch (e: Exception) {
            output.delete()
            throw e
        }
    }

    fun consume(app: Context, paths: List<String>) {
        val root = File(app.cacheDir, "shared_inbox").canonicalFile
        for (path in paths) {
            val file = File(path).canonicalFile
            require(file.parentFile == root && file.name.startsWith("shared-"))
            if (file.exists()) check(file.delete())
        }
    }
}
