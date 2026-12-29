package app.prism.next.prism_client

import java.io.Closeable
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.log10

internal interface PcmReader : Closeable {
    fun read(bytes: ByteArray, offset: Int): Int
}

/** Cancellable nonblocking reads keep device calls off the main thread.
 * At most three complete packets can wait in the platform event queue. */
internal class CapturePump(
    private val open: () -> PcmReader,
    private val post: (Runnable) -> Boolean,
    private val ready: () -> Unit,
    private val frame: (ByteArray, Double) -> Unit,
    private val failed: (String) -> Unit
) : Runnable {
    private val stopped = CountDownLatch(1)
    private val queued = AtomicInteger()
    private val active get() = stopped.count != 0L
    fun cancel() = stopped.countDown()

    override fun run() {
        if (!active) return
        try {
            open().use { mic ->
                if (!active || !post { if (active) ready() }) return
                val buffer = ByteArray(BYTES)
                var offset = 0
                var empty = 0
                while (active) {
                    val n = mic.read(buffer, offset)
                    check(n >= 0 && n <= BYTES - offset && n % 2 == 0)
                    if (n == 0) {
                        check(++empty < 75)
                        stopped.await(20, TimeUnit.MILLISECONDS)
                        continue
                    }
                    empty = 0
                    offset += n
                    if (offset < BYTES) continue
                    offset = 0
                    if (!active || queued.get() >= 3) continue
                    val packet = buffer.copyOf()
                    val db = decibels(packet)
                    queued.incrementAndGet()
                    if (!post {
                        try { if (active) frame(packet, db) } finally {
                            packet.fill(0)
                            queued.decrementAndGet()
                        }
                    }) return
                }
                buffer.fill(0)
            }
        } catch (_: SecurityException) {
            report("permission_denied")
        } catch (_: InterruptedException) {
            report("interrupted")
        } catch (_: Exception) {
            report("no_device")
        }
    }

    private fun report(code: String) {
        if (active) post { if (active) failed(code) }
    }

    companion object {
        const val BYTES = 1280
        fun decibels(bytes: ByteArray): Double {
            var sum = 0L
            var i = 0
            while (i < bytes.size) {
                val sample = (bytes[i].toInt() and 255) or (bytes[i + 1].toInt() shl 8)
                sum += sample.toLong() * sample
                i += 2
            }
            return if (sum == 0L) -120.0 else 10.0 * log10(sum / (640.0 * 32768.0 * 32768.0))
        }
    }
}
