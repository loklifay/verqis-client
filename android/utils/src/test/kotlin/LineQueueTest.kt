package io.verqis.client.util

import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.shadows.ShadowLog

@RunWith(RobolectricTestRunner::class)
class LineQueueTest {

    private val written = CopyOnWriteArrayList<Int>()
    private val dropped = CopyOnWriteArrayList<Int>()

    @Test
    fun `items are written in order and flush waits for them`() {
        val queue = LineQueue(16, { value: Int -> written.add(value) }, { dropped.add(it) })

        repeat(10) { queue.post(it) }
        queue.flush()

        assertEquals((0 until 10).toList(), written.toList())
    }

    @Test
    fun `a stuck writer does not hold flush past its limit`() {
        val hung = CountDownLatch(1)
        val release = CountDownLatch(1)
        val queue = LineQueue<Int>(16, {
            hung.countDown()
            release.await()
        }, {})
        queue.post(1)
        assertTrue(hung.await(5, TimeUnit.SECONDS))

        val waitedMillis = AtomicLong(-1)
        val flushing = Thread {
            val started = System.nanoTime()
            queue.flush(timeoutMillis = 150)
            waitedMillis.set((System.nanoTime() - started) / 1_000_000)
        }.apply { start() }
        flushing.join(5_000)
        val stillHeld = flushing.isAlive

        release.countDown()
        assertFalse("flush stayed behind a stuck writer", stillHeld)
        assertTrue("flush gave up after ${waitedMillis.get()} ms", waitedMillis.get() >= 140)
    }

    @Test
    fun `an overflow drops the oldest and reports how many once`() {
        val first = CountDownLatch(1)
        val release = CountDownLatch(1)
        val queue = LineQueue(2, { value: Int ->
            first.countDown()
            release.await()
            written.add(value)
        }, { dropped.add(it) })
        queue.post(0)
        assertTrue(first.await(5, TimeUnit.SECONDS))

        for (value in 1..5) queue.post(value)
        release.countDown()
        queue.flush()

        assertEquals(listOf(0, 4, 5), written.toList())
        assertEquals(listOf(3), dropped.toList())
    }

    @Test
    fun `a writer that cannot start loses the line and flush returns at once`() {
        val queue = LineQueue(16, { value: Int -> written.add(value) }, {}, { throw OutOfMemoryError("no threads") })

        assertFalse(queue.post(1))

        val started = System.nanoTime()
        queue.flush()

        assertTrue((System.nanoTime() - started) / 1_000_000 < 1_000)
        assertEquals(emptyList<Int>(), written.toList())
        assertTrue(ShadowLog.getLogsForTag("LineQueue").isNotEmpty())
    }

    @Test
    fun `a failing sink does not stop the writer`() {
        val queue = LineQueue(16, { value: Int ->
            if (value == 0) error("boom")
            written.add(value)
        }, {})

        queue.post(0)
        queue.post(1)
        queue.flush()

        assertEquals(listOf(1), written.toList())
    }
}
