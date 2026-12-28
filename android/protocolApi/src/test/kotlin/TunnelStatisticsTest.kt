package io.verqis.client.protocol

import android.os.Bundle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class TunnelStatisticsTest {

    private fun carried(statistics: TunnelStatistics) = TunnelStatistics.of(statistics.toBundle())

    /** The fixture's format: one pair a line, strings escaped as JSON. */
    private fun fixtureText(map: Map<String, Any>): String = map.entries.joinToString(",\n", "{\n", "\n}\n") { (key, value) ->
        val text = when (value) {
            is String -> "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\""
            else -> value.toString()
        }
        "  \"$key\": $text"
    }

    @Test
    fun `a full snapshot crosses the Bundle unchanged`() {
        val read = carried(FULL_STATISTICS)

        assertEquals(FULL_STATISTICS.copy(deliveredBytes = 0, answerWindowSeconds = 0, meteredSecondChannelBytes = 0), read)
        assertEquals(1756400000L, read.lastHandshakeSeconds)
        assertEquals("blocked.example\nalso.example", read.autoBypassNames)
        assertEquals(2, read.channels)
        assertTrue(read.secondChannelMetered)
        assertEquals(1756400000123L, read.secondChannelLastReceivedMillis)
        assertEquals("tooSmall", read.secondChannel)
        assertEquals(95000L, read.secondChannelHeldMillis)
        assertEquals(1220, read.interfaceMtu)
        assertEquals(1420, read.soleInterfaceMtu)
        assertEquals(2, read.postQuantum)
        assertEquals("{\"com.example.game\":312}", read.appBlockRefused)
        assertEquals(7L, read.strictSplitRefused)
    }

    @Test
    fun `the service's own fields stay behind`() {
        val serviceOnly = TunnelStatistics(deliveredBytes = 4096, answerWindowSeconds = 35, meteredSecondChannelBytes = 2048)

        assertFalse(serviceOnly.settled().isEmpty)
        assertSame(TunnelStatistics.EMPTY, carried(serviceOnly))
    }

    @Test
    fun `the map is written as the fixture Dart reads`() {
        val fixture = checkNotNull(javaClass.getResource("/tunnel_statistics.json")).readText().replace("\r\n", "\n")

        assertEquals(fixture, fixtureText(FULL_STATISTICS.toMap()))
    }

    @Test
    fun `the map and the Bundle share the 55 keys of the contract`() {
        val keys = TunnelStatistics.FIELDS.map { it.key }

        assertEquals(55, keys.toSet().size)
        assertEquals(keys, FULL_STATISTICS.toMap().keys.toList())
        assertEquals(keys.toSet(), FULL_STATISTICS.toBundle().keySet())
    }

    @Test
    fun `each counted field alone makes a snapshot`() {
        for (statistics in listOf(
            TunnelStatistics(silentFlows = 1),
            TunnelStatistics(dpiTreated = 1),
            TunnelStatistics(dpiStages = "[{}]"),
            TunnelStatistics(channelRebuilds = 1),
            TunnelStatistics(brokenChannels = 1),
            TunnelStatistics(coverAnswering = 2),
            TunnelStatistics(coverBytes = 1024),
            TunnelStatistics(autoBypassNames = "blocked.example"),
            TunnelStatistics(stalledNames = "stalled.example"),
            TunnelStatistics(crowdedFlows = 2),
            TunnelStatistics(slowFlows = 1),
            TunnelStatistics(unnamedFlows = 1),
            TunnelStatistics(secondChannelSentBytes = 2048),
            TunnelStatistics(primaryChannelSentBytes = 2048),
            TunnelStatistics(secondChannelReceivedBytes = 2048),
            TunnelStatistics(primaryChannelReceivedBytes = 2048),
            TunnelStatistics(hopPort = 20043),
            TunnelStatistics(postQuantum = 1),
            TunnelStatistics(resolverSpare = 1),
            TunnelStatistics(appBlockRefused = "{\"com.example.game\":1}"),
            TunnelStatistics(strictSplitRefused = 1),
        )) {
            assertFalse(statistics.toString(), statistics.isEmpty)
            assertEquals(statistics, carried(statistics))
        }
    }

    @Test
    fun `a handshake alone makes a snapshot`() {
        val read = carried(TunnelStatistics(lastHandshakeSeconds = 1756400000))

        assertFalse(read.isEmpty)
        assertEquals(1756400000L, read.lastHandshakeSeconds)
    }

    @Test
    fun `what any live session has is no snapshot`() {
        for (statistics in listOf(
            TunnelStatistics(),
            TunnelStatistics(nameSource = "resolver"),
            TunnelStatistics(coverAnswering = 0),
            TunnelStatistics(channels = 1),
            TunnelStatistics(interfaceMtu = 1420),
            TunnelStatistics(channels = 1, interfaceMtu = 1420, nameSource = "resolver", secondChannel = "off"),
        )) {
            assertTrue(statistics.toString(), statistics.isEmpty)
            assertSame(TunnelStatistics.EMPTY, statistics.settled())
        }
    }

    @Test
    fun `an empty snapshot reaches Dart as zeros in every key`() {
        val quiet = TunnelStatistics(channels = 1, interfaceMtu = 1420, nameSource = "resolver", secondChannel = "off")

        val map = quiet.settled().toMap()

        assertEquals(55, map.size)
        for ((key, value) in map) {
            assertTrue("$key = $value", value == 0L || value == 0 || value == false || value == "")
        }
    }

    @Test
    fun `the time the service held a second link is dropped from an empty snapshot`() {
        val empty = TunnelStatistics.EMPTY.copy(secondChannelHeldMillis = 5000)
        val busy = TunnelStatistics(rxBytes = 1).copy(secondChannelHeldMillis = 5000)

        assertEquals(0L, carried(empty).toMap()["secondChannelHeldMillis"])
        assertEquals(5000L, carried(busy).toMap()["secondChannelHeldMillis"])
    }

    @Test
    fun `the time a sample was read neither makes a snapshot nor outlives an empty one`() {
        val empty = TunnelStatistics.EMPTY.copy(sampledAtMillis = 734400125)
        val busy = TunnelStatistics(rxBytes = 1).copy(sampledAtMillis = 734400125)

        assertTrue(empty.isEmpty)
        assertSame(TunnelStatistics.EMPTY, carried(empty))
        assertEquals(734400125L, carried(busy).toMap()["sampledAtMillis"])
    }

    @Test
    fun `an absent key reads as zero`() {
        val bundle = FULL_STATISTICS.toBundle().apply { remove("channels") }

        val read = TunnelStatistics.of(bundle)

        assertEquals(0, read.channels)
        assertEquals(carried(FULL_STATISTICS).copy(channels = 0), read)
    }

    @Test
    fun `an empty Bundle is the empty snapshot`() {
        assertSame(TunnelStatistics.EMPTY, TunnelStatistics.of(Bundle()))
    }

    @Test
    fun `the guard's refusals are reported by package`() {
        val refusals = OwnerRefusals()
        repeat(312) { refusals.note(Refusal.Blocked("com.example.game")) }
        repeat(7) { refusals.note(Refusal.StrictSplit) }

        val reported = TunnelStatistics.EMPTY.withRefusals(refusals)
        val none = TunnelStatistics.EMPTY.withRefusals(OwnerRefusals())

        assertEquals("{\"com.example.game\":312}", reported.appBlockRefused)
        assertEquals(7L, reported.strictSplitRefused)
        assertEquals("", none.appBlockRefused)
        assertEquals(0L, none.strictSplitRefused)
    }
}
