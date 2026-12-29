package app.prism.next.prism_client

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Activity and channel ownership stays on the platform thread. Only the
 * capture worker opens, reads, stops and releases AudioRecord. */
internal class AudioCaptureBridge(
    private val hasPermission: () -> Boolean,
    private val requestPermission: () -> Unit,
    private val post: (Runnable) -> Boolean,
    private val open: () -> PcmReader = { DeviceMic.open() }
) : EventChannel.StreamHandler {
    constructor(activity: Activity) : this(
        { activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED },
        { activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), MICROPHONE) },
        Handler(Looper.getMainLooper())::post
    )
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "Prism PCM") }
    private var sink: EventChannel.EventSink? = null
    private var pending: MethodChannel.Result? = null
    private var capture: CapturePump? = null
    private var requesting = false
    private var resumed = false
    private var destroyed = false

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        stop()
        sink = null
    }

    fun start(reply: MethodChannel.Result) {
        if (destroyed || !resumed || sink == null) return reply.error("interrupted", null, null)
        if (capture != null || pending != null || requesting) return reply.error("device_busy", null, null)
        pending = reply
        try {
            if (hasPermission()) {
                begin()
            } else {
                requesting = true
                requestPermission()
            }
        } catch (_: Exception) {
            requesting = false
            failStart("permission_denied")
        }
    }

    fun permission(granted: Boolean) {
        if (!requesting) return
        requesting = false
        if (!granted) failStart("permission_denied") else begin()
    }

    fun resume() {
        resumed = true
        begin()
    }

    private fun begin() {
        if (!resumed || destroyed || pending == null || requesting || capture != null) return
        lateinit var session: CapturePump
        session = CapturePump(
            open = open,
            post = post,
            ready = {
                if (capture === session) {
                    val reply = pending
                    pending = null
                    reply?.success(null)
                }
            },
            frame = { bytes, db ->
                if (capture === session) sink?.success(mapOf("pcm" to bytes, "decibels" to db))
            },
            failed = { reason ->
                if (capture === session) {
                    capture = null
                    if (pending != null) failStart(reason) else sink?.error(reason, null, null)
                }
            }
        )
        capture = session
        worker.execute(session)
    }

    private fun failStart(reason: String) {
        val reply = pending
        pending = null
        reply?.error(reason, null, null)
    }

    fun stop(interrupted: Boolean = false) {
        val old = capture
        capture = null
        old?.cancel()
        if (pending != null) failStart("cancelled")
        else if (interrupted && old != null) sink?.error("interrupted", null, null)
    }

    fun pause() {
        resumed = false
        // The system permission dialog itself may pause the activity. A
        // granted request waits for resume and never starts in background.
        if (capture != null) stop(interrupted = true)
    }

    fun destroy() {
        if (destroyed) return
        destroyed = true
        stop()
        sink = null
        worker.shutdownNow()
    }

    companion object { const val MICROPHONE = 2901 }
}

private class DeviceMic(private val record: AudioRecord) : PcmReader {
    override fun read(bytes: ByteArray, offset: Int): Int =
        record.read(bytes, offset, bytes.size - offset, AudioRecord.READ_NON_BLOCKING)

    override fun close() {
        try { record.stop() } finally { record.release() }
    }

    companion object {
        fun open(): DeviceMic {
            val mono = AudioFormat.CHANNEL_IN_MONO
            val pcm = AudioFormat.ENCODING_PCM_16BIT
            val min = AudioRecord.getMinBufferSize(16000, mono, pcm)
            check(min > 0)
            for (source in intArrayOf(MediaRecorder.AudioSource.VOICE_RECOGNITION, MediaRecorder.AudioSource.MIC)) {
                var candidate: AudioRecord? = null
                try {
                    val record = AudioRecord(source, 16000, mono, pcm, maxOf(min, 6 * CapturePump.BYTES))
                    candidate = record
                    if (record.state != AudioRecord.STATE_INITIALIZED) continue
                    record.startRecording()
                    if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) continue
                    candidate = null
                    return DeviceMic(record)
                } catch (denied: SecurityException) {
                    throw denied
                } catch (_: IllegalArgumentException) {
                    // Some drivers expose only the general-purpose source.
                } catch (_: IllegalStateException) {
                    // Retry once using MIC on devices without that input path.
                } finally {
                    candidate?.let { record ->
                        try { runCatching { record.stop() } } finally { record.release() }
                    }
                }
            }
            error("no_device")
        }
    }
}
