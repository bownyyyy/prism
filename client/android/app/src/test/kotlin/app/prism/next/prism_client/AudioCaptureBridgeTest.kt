package app.prism.next.prism_client

import android.Manifest
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Test

class AudioCaptureBridgeTest {
    private class Reply : MethodChannel.Result {
        val values = mutableListOf<String>()
        override fun success(result: Any?) { values.add("ok") }
        override fun error(code: String, message: String?, details: Any?) { values.add(code) }
        override fun notImplemented() { fail("unexpected method") }
    }

    private class Sink : EventChannel.EventSink {
        val errors = mutableListOf<String>()
        var frames = 0
        override fun success(event: Any?) {
            val packet = event as Map<*, *>
            assertEquals(1280, (packet["pcm"] as ByteArray).size)
            assertTrue((packet["decibels"] as Double).isFinite())
            frames++
        }
        override fun error(code: String, message: String?, details: Any?) { errors.add(code) }
        override fun endOfStream() {}
    }

    @Test fun mainActivityRejectsWrongMissingAndDeniedPermissionResults() {
        assertFalse(microphoneGranted(emptyArray(), intArrayOf()))
        assertFalse(microphoneGranted(arrayOf(Manifest.permission.CAMERA), intArrayOf(0)))
        assertFalse(microphoneGranted(arrayOf(Manifest.permission.RECORD_AUDIO), intArrayOf(-1)))
        assertTrue(microphoneGranted(arrayOf(Manifest.permission.RECORD_AUDIO), intArrayOf(0)))
    }

    @Test fun permissionDenialAndStopDuringRequestEachReplyExactlyOnce() {
        var prompts = 0
        val audio = AudioCaptureBridge({ false }, { prompts++ }, { false }) { error("unexpected open") }
        audio.onListen(null, Sink())
        audio.resume()
        try {
            val denied = Reply()
            audio.start(denied)
            audio.pause()
            audio.permission(false)
            audio.resume()
            assertEquals(listOf("permission_denied"), denied.values)
            val cancelled = Reply()
            audio.start(cancelled)
            val busy = Reply()
            audio.start(busy)
            assertEquals(listOf("device_busy"), busy.values)
            audio.onCancel(null)
            audio.permission(true)
            assertEquals(listOf("cancelled"), cancelled.values)
            assertEquals(2, prompts)
        } finally { audio.destroy() }
    }

    @Test fun interruptedMicReleasesOnPauseAndDropsLateFrames() {
        val queue = LinkedBlockingQueue<Runnable>()
        val released = CountDownLatch(1)
        val frameReady = CountDownLatch(1)
        val audio = AudioCaptureBridge({ false }, {}, { queue.offer(it) }) {
            object : PcmReader {
                private var sent = 0
                override fun read(bytes: ByteArray, offset: Int): Int {
                    if (sent++ < 2) return 640
                    frameReady.countDown()
                    return 0
                }
                override fun close() = released.countDown()
            }
        }
        val result = Reply()
        val sink = Sink()
        try {
            audio.onListen(null, sink)
            audio.resume()
            audio.start(result)
            audio.pause()
            audio.permission(true)
            assertTrue(queue.isEmpty())
            audio.resume()
            assertTrue(frameReady.await(3,TimeUnit.SECONDS))
            queue.remove().run()
            assertEquals(listOf("ok"), result.values)
            audio.pause()
            assertTrue(released.await(3, TimeUnit.SECONDS))
            queue.forEach { it.run() }
            assertEquals(0, sink.frames)
            assertEquals(listOf("interrupted"), sink.errors)
        } finally { audio.destroy() }
    }

    @Test fun decibelsMatchSignedLittleEndianSamplesAndSilence() {
        val block = ByteArray(CapturePump.BYTES)
        assertEquals(-120.0, CapturePump.decibels(block), 0.0)
        for (i in 1 until block.size step 2) block[i] = -128
        assertEquals(0.0, CapturePump.decibels(block), 0.000001)
        for (i in 1 until block.size step 2) block[i] = if (i % 4 == 1) 64 else -64
        assertEquals(-6.020599913, CapturePump.decibels(block), 0.000001)
    }

    @Test fun boundedQueuePartialReadsAndDeviceLossReleaseExactlyOnce() {
        val callbacks = mutableListOf<Runnable>()
        val closed = AtomicInteger()
        var sent = 0
        var reported = ""
        val input = object : PcmReader {
            var reads = 0
            override fun read(bytes: ByteArray, offset: Int): Int {
                if (++reads > 400) return -6
                bytes.fill(17, offset, offset+320)
                return 320
            }
            override fun close() { closed.incrementAndGet() }
        }
        val pump = CapturePump({ input }, { callbacks.add(it) }, {}, { bytes, _ ->
            assertTrue(bytes.size == 1280 && bytes.all { it.toInt() == 17 })
            sent++
        }, { reported = it })
        pump.run()
        assertEquals(5, callbacks.size)
        callbacks.forEach { it.run() }
        assertEquals(3, sent)
        assertEquals("no_device", reported)
        assertEquals(1, closed.get())
    }

    @Test fun cancelledBeforeOpenAndSecurityFailure() {
        val errors = mutableListOf<String>()
        fun pump() = CapturePump({ throw SecurityException() }, { it.run(); true }, {}, { _,_ -> }, { errors.add(it) })
        pump().apply { cancel(); run() }
        assertTrue(errors.isEmpty())
        pump().run()
        assertEquals(listOf("permission_denied"),errors)
    }
}
