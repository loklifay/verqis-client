package io.verqis.client.xray

import org.junit.Assert.assertEquals
import org.junit.Test

class CoreTotalsTest {

    @Test
    fun `a restarted core goes on from what the earlier ones counted`() {
        val totals = CoreTotals()

        totals.coreStopping(CoreReading(received = 1_000, sent = 300, bypassReceived = 50, bypassSent = 20))
        totals.coreStopping(CoreReading(received = 200, sent = 100))

        assertEquals(
            CoreReading(received = 1_210, sent = 405, bypassReceived = 50, bypassSent = 20),
            totals.of(CoreReading(received = 10, sent = 5)),
        )
    }

    @Test
    fun `a new session counts from zero`() {
        val totals = CoreTotals()
        totals.coreStopping(CoreReading(received = 1_000, sent = 300))

        totals.sessionEnded()

        assertEquals(CoreReading(received = 7), totals.of(CoreReading(received = 7)))
    }

    @Test
    fun `tags moved by a swap leave the totals where they stood`() {
        val totals = CoreTotals()
        totals.coreStopping(CoreReading(received = 100))

        totals.retagged(
            before = CoreReading(received = 1_500, sent = 700),
            after = CoreReading(received = 1_000, sent = 500, bypassReceived = 500, bypassSent = 200),
        )

        assertEquals(
            CoreReading(received = 1_600, sent = 730, bypassReceived = 300, bypassSent = 60),
            totals.of(CoreReading(received = 1_000, sent = 530, bypassReceived = 800, bypassSent = 260)),
        )
    }
}
