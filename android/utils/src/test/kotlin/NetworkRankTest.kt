package io.verqis.client.util

import io.verqis.client.util.NetworkTransport
import org.junit.Assert.assertTrue
import org.junit.Test

class NetworkRankTest {

    @Test
    fun `wifi beats the mobile network kept up beside it`() {
        assertTrue(
            networkRank(NetworkTransport.WIFI, validated = true) >
                networkRank(NetworkTransport.CELLULAR, validated = true)
        )
    }

    @Test
    fun `a wire beats them both`() {
        assertTrue(
            networkRank(NetworkTransport.ETHERNET, validated = true) >
                networkRank(NetworkTransport.WIFI, validated = true)
        )
    }

    @Test
    fun `a network that carries nothing loses to one that does`() {
        assertTrue(
            networkRank(NetworkTransport.CELLULAR, validated = true) >
                networkRank(NetworkTransport.ETHERNET, validated = false)
        )
    }
}
