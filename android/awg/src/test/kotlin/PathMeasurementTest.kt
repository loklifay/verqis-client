package io.verqis.client.awg

import io.verqis.client.util.Subnet
import org.junit.Assert.assertEquals
import org.junit.Test

/** One measurement takes seconds, the whole range against a silent address most of a minute. */
class PathMeasurementTest {

    private val targets = listOf("10.8.1.1", "10.8.1.2", "10.8.1.3")
    private val ceiling = 1420
    private val fallback = 1280

    @Test
    fun `a path narrower than the interface is what comes back`() {
        val measured = narrowerPathMtu(targets, ceiling, fallback, stopped = { false }) { 1380 }

        assertEquals(1380, measured)
    }

    @Test
    fun `every target is asked in one go, so a silent one costs no wait of its own`() {
        val asked = mutableListOf<List<String>>()

        narrowerPathMtu(targets, ceiling, fallback, stopped = { false }) { all ->
            asked += all
            1300
        }

        assertEquals(listOf(targets), asked)
    }

    @Test
    fun `a path as wide as the interface leaves it where it is`() {
        val measured = narrowerPathMtu(targets, ceiling, fallback, stopped = { false }) { ceiling }

        assertEquals(0, measured)
    }

    @Test
    fun `a path nothing answers drops the interface to the conservative size`() {
        val measured = narrowerPathMtu(targets, ceiling, fallback, stopped = { false }) { null }

        assertEquals(fallback, measured)
    }

    @Test
    fun `an interface already below the conservative size is left alone`() {
        val measured = narrowerPathMtu(targets, 1200, fallback, stopped = { false }) { null }

        assertEquals(0, measured)
    }

    @Test
    fun `a search called off on the way gives no size`() {
        var stopped = false

        val measured = narrowerPathMtu(targets, ceiling, fallback, stopped = { stopped }) {
            stopped = true
            null
        }

        assertEquals(0, measured)
    }

    @Test
    fun `a search called off before it starts asks nobody`() {
        var asked = false

        val measured = narrowerPathMtu(targets, ceiling, fallback, stopped = { true }) {
            asked = true
            1300
        }

        assertEquals(0, measured)
        assertEquals(false, asked)
    }

    @Test
    fun `a search called off with no target to try keeps the size rather than falling back`() {
        assertEquals(0, narrowerPathMtu(emptyList(), ceiling, fallback, stopped = { true }) { 1300 })
    }

    @Test
    fun `a session with no address to echo off drops to the conservative size`() {
        assertEquals(
            fallback,
            narrowerPathMtu(emptyList(), ceiling, fallback, stopped = { false }) { 1300 }
        )
    }

    @Test
    fun `the peer of a 24 is its first host`() {
        assertEquals(listOf("10.8.1.1"), guesses("10.8.1.2/24"))
    }

    @Test
    fun `the peer of either half of a 25 is the first host of that half`() {
        assertEquals(listOf("10.8.1.1"), guesses("10.8.1.5/25"))
        assertEquals(listOf("10.8.1.129"), guesses("10.8.1.200/25"))
    }

    @Test
    fun `the peer of a 30 is its first host`() {
        assertEquals(listOf("10.0.0.5"), guesses("10.0.0.6/30"))
    }

    @Test
    fun `the peer of a 31 is its other end`() {
        assertEquals(listOf("10.0.0.5"), guesses("10.0.0.4/31"))
        assertEquals(listOf("10.0.0.4"), guesses("10.0.0.5/31"))
    }

    @Test
    fun `the peer of a lone 32 is the network address of its 24 or the first host`() {
        assertEquals(listOf("10.8.1.0", "10.8.1.1"), guesses("10.8.1.2/32"))
        assertEquals(listOf("10.8.1.0", "10.8.1.1"), guesses("10.8.1.254/32"))
    }

    @Test
    fun `the client's own address is no peer`() {
        assertEquals(emptyList<String>(), guesses("10.8.1.1/24"))
        assertEquals(emptyList<String>(), guesses("10.0.0.5/30"))
        assertEquals(listOf("10.8.1.0"), guesses("10.8.1.1/32"))
        assertEquals(listOf("10.8.1.1"), guesses("10.8.1.0/32"))
    }

    @Test
    fun `a session with no IPv4 address has no peer to guess`() {
        assertEquals(emptyList<String>(), guesses("fd00::2/64"))
    }

    private fun guesses(address: String) = tunnelPeerGuesses(listOf(Subnet.parse(address)))
}
