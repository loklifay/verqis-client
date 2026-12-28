import io.verqis.client.LatestWriter
import java.util.concurrent.Executors
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LatestWriterTest {

    @Test
    fun `an offer during a hung write returns at once and the last one is written`() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val first = CompletableDeferred<Unit>()
        val disk = CompletableDeferred<Unit>()
        val written = mutableListOf<Int>()
        val lastWritten = CompletableDeferred<Unit>()
        val writer = LatestWriter<Int>(scope) { value ->
            synchronized(written) { written += value }
            if (value == 1) {
                first.complete(Unit)
                disk.await()
            }
            if (value == 4) lastWritten.complete(Unit)
            true
        }

        writer.offer(1)
        withTimeout(5_000) { first.await() }
        writer.offer(2)
        writer.offer(3)
        writer.offer(4)
        disk.complete(Unit)

        withTimeout(5_000) { lastWritten.await() }
        assertEquals(listOf(1, 4), synchronized(written) { written.toList() })
        scope.cancel()
    }

    @Test
    fun `settling waits for the last offer behind a held write`() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val first = CompletableDeferred<Unit>()
        val disk = CompletableDeferred<Unit>()
        val written = mutableListOf<Int>()
        val writer = LatestWriter<Int>(scope) { value ->
            if (value == 1) {
                first.complete(Unit)
                disk.await()
            }
            synchronized(written) { written += value }
            true
        }

        writer.offer(1)
        withTimeout(5_000) { first.await() }
        writer.offer(2)
        val settling = async { writer.settled() }
        disk.complete(Unit)

        withTimeout(5_000) { settling.await() }
        assertEquals(2, synchronized(written) { written.last() })
        scope.cancel()
    }

    @Test
    fun `a write the disk refused once is tried again before settling`() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val attempts = mutableListOf<Int>()
        val writer = LatestWriter<Int>(scope) { value ->
            synchronized(attempts) {
                attempts += value
                attempts.size > 1
            }
        }

        writer.offer(1)

        withTimeout(5_000) { writer.settled() }
        assertEquals(listOf(1, 1), synchronized(attempts) { attempts.toList() })
        scope.cancel()
    }

    @Test
    fun `a disk that keeps refusing never reads as settled`() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val writer = LatestWriter<Int>(scope) { false }

        writer.offer(1)

        assertNull(withTimeoutOrNull(500) { writer.settled() })
        scope.cancel()
    }

    @Test
    fun `a newer offer takes the place of a refused one`() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val refused = CompletableDeferred<Unit>()
        val written = mutableListOf<Int>()
        val writer = LatestWriter<Int>(scope) { value ->
            if (value == 1) {
                refused.complete(Unit)
                false
            } else {
                synchronized(written) { written += value }
                true
            }
        }

        writer.offer(1)
        withTimeout(5_000) { refused.await() }
        writer.offer(2)

        withTimeout(5_000) { writer.settled() }
        assertEquals(listOf(2), synchronized(written) { written.toList() })
        scope.cancel()
    }

    @Test
    fun `a refused offer retried later does not land over a value written since`() = runBlocking {
        val thread = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
        val scope = CoroutineScope(SupervisorJob() + thread)
        val refused = CompletableDeferred<Unit>()
        val disk = mutableListOf<Int>()
        val writer = LatestWriter<Int>(scope) { value ->
            synchronized(disk) {
                if (value == 1 && !refused.isCompleted) {
                    refused.complete(Unit)
                    false
                } else {
                    disk += value
                    true
                }
            }
        }

        writer.offer(1)
        withTimeout(5_000) { refused.await() }
        assertTrue(writer.writeNow(2))

        // Refused after the 1 was and on the same thread, so its retry comes after that of the 1.
        var tries = 0
        val later = LatestWriter<Int>(scope) { ++tries > 1 }
        later.offer(1)
        withTimeout(5_000) { later.settled() }
        assertEquals(listOf(2), synchronized(disk) { disk.toList() })
        scope.cancel()
        thread.close()
    }
}
