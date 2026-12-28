package io.verqis.client.util

import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import android.util.Log as NativeLog

private const val TAG = "LineQueue"
private const val WRITER_THREAD_NAME = "log-writer"

internal const val FLUSH_LIMIT_MILLIS = 2_000L

/**
 * One daemon thread drains the items in order. Bounded: when full the oldest goes, and the writer
 * says how many before the next item it hands over.
 */
internal class LineQueue<T : Any>(
    private val capacity: Int,
    private val sink: (T) -> Unit,
    private val onDropped: (Int) -> Unit,
    private val startThread: (Runnable) -> Thread = { body ->
        Thread(body, WRITER_THREAD_NAME).apply {
            isDaemon = true
            start()
        }
    }
) {
    private val lock = ReentrantLock()
    private val available = lock.newCondition()
    private val progressed = lock.newCondition()
    private val pending = ArrayDeque<T>()
    private var posted = 0L
    private var settled = 0L
    private var droppedSinceLastReport = 0
    private var worker: Thread? = null

    /** False when no writer can run, and the item is lost. */
    fun post(item: T): Boolean = lock.withLock {
        if (!workerAvailable()) return false
        if (pending.size == capacity) {
            pending.removeFirst()
            droppedSinceLastReport++
            settled++
        }
        pending.addLast(item)
        posted++
        available.signal()
        true
    }

    /** Waits for what has been posted so far, for no longer than [timeoutMillis]. */
    fun flush(timeoutMillis: Long = FLUSH_LIMIT_MILLIS) {
        lock.withLock {
            if (!workerAvailable()) {
                NativeLog.e(TAG, "The log writer is unavailable, nothing to wait for")
                return
            }
            val target = posted
            var remaining = TimeUnit.MILLISECONDS.toNanos(timeoutMillis)
            try {
                while (settled < target && remaining > 0) remaining = progressed.awaitNanos(remaining)
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
    }

    private fun workerAvailable(): Boolean {
        if (worker?.isAlive == true) return true
        return try {
            worker = startThread(Runnable { drain() })
            true
        } catch (e: OutOfMemoryError) {
            NativeLog.e(TAG, "The log writer could not start: $e")
            false
        } catch (e: IllegalThreadStateException) {
            NativeLog.e(TAG, "The log writer could not start: $e")
            false
        }
    }

    private fun drain() {
        while (true) {
            val item: T
            val dropped: Int
            lock.withLock {
                while (pending.isEmpty()) available.awaitUninterruptibly()
                item = pending.removeFirst()
                dropped = droppedSinceLastReport
                droppedSinceLastReport = 0
            }
            try {
                if (dropped > 0) onDropped(dropped)
                sink(item)
            } catch (e: Exception) {
                NativeLog.e(TAG, "A log line was not written: $e")
            } finally {
                lock.withLock {
                    settled++
                    progressed.signalAll()
                }
            }
        }
    }
}
