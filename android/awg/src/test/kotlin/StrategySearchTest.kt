package io.verqis.client.awg

import java.util.concurrent.ExecutionException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class StrategySearchTest {

    @Test
    fun `a lookup ended before it began does not begin`() {
        val lookups = Lookups()

        lookups.end(1)

        assertNull(lookups.begin(1))
        assertEquals(0, lookups.held)
    }

    @Test
    fun `a running lookup that is ended is called off and let go of`() {
        val lookups = Lookups()
        val lookup = checkNotNull(lookups.begin(1))

        lookups.end(1)

        assertTrue(lookup.signal.isCanceled)
        assertTrue(runCatching { lookup.answer.get() }.exceptionOrNull() is ExecutionException)
        assertEquals(0, lookups.held)
    }

    @Test
    fun `a lookup that answered is let go of when it ends and nothing is called off`() {
        val lookups = Lookups()
        val lookup = checkNotNull(lookups.begin(1))
        lookup.answer.complete(emptyList())

        lookups.end(1)

        assertFalse(lookup.signal.isCanceled)
        assertEquals(0, lookups.held)
    }
}
