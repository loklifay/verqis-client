package io.verqis.client

import io.verqis.client.util.Reachability
import java.net.SocketException
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
internal class DiagnosticsTest {

    private fun JSONArray.strings(): List<String> = List(length(), ::getString)

    @Test
    fun `adapters that could not be listed are said unreadable rather than none`() {
        val network = Diagnostics.network(RuntimeEnvironment.getApplication(), Reachability.VALIDATED) {
            throw SocketException("netlink refused")
        }

        assertTrue(network.getJSONArray("unavailable").strings().contains("interfaces"))
        assertEquals(0, network.getJSONArray("interfaces").length())
    }

    @Test
    fun `a device listing no adapter has read its list`() {
        val network = Diagnostics.network(RuntimeEnvironment.getApplication(), Reachability.VALIDATED) {
            emptyList()
        }

        assertFalse(network.getJSONArray("unavailable").strings().contains("interfaces"))
    }
}
