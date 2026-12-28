package io.verqis.client.flutter

import android.os.Bundle
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.SessionReading
import io.verqis.client.util.Reachability
import java.net.InetAddress
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
internal class TunnelStatusTest {

    @Test
    fun `a shared port takes the address of now and an unchanged one keeps the map`() {
        val status = Bundle().apply {
            TunnelState.CONNECTED.putInto(this)
            putString(ChannelKeys.PROXY_LISTENING, "0.0.0.0:1080")
        }
        val snapshot = statusMap(status, Reachability.VALIDATED) { wifi("192.168.1.20") }

        assertSame(snapshot, withNeighbourAddresses(snapshot) { wifi("192.168.1.20") })
        val moved = withNeighbourAddresses(snapshot) { wifi("10.0.0.7") }
        assertEquals("10.0.0.7", (moved["proxy"] as Map<*, *>)["reachable"])
        assertEquals("192.168.1.20", (snapshot["proxy"] as Map<*, *>)["reachable"])
        val gone = withNeighbourAddresses(snapshot) { emptyList() }["proxy"] as Map<*, *>
        assertFalse(gone.containsKey("reachable"))
        assertFalse(gone.containsKey("addresses"))
    }

    @Test
    fun `a hotspot beside Wi-Fi is a second address of the shared port`() {
        val status = Bundle().apply {
            TunnelState.CONNECTED.putInto(this)
            putString(ChannelKeys.PROXY_LISTENING, "0.0.0.0:1080")
        }
        val snapshot = statusMap(status, Reachability.VALIDATED) { wifi("192.168.1.20") }

        val both = withNeighbourAddresses(snapshot) {
            listOf(NeighbourAddress("192.168.1.20", "wifi"), NeighbourAddress("192.168.43.1", "wifi"))
        }

        val proxy = both["proxy"] as Map<*, *>
        assertEquals("192.168.1.20", proxy["reachable"])
        assertEquals(
            listOf(
                mapOf("address" to "192.168.1.20", "transport" to "wifi"),
                mapOf("address" to "192.168.43.1", "transport" to "wifi"),
            ),
            proxy["addresses"],
        )
    }

    @Test
    fun `an up session counts on between statuses`() {
        val snapshot = mapOf<String, Any>("state" to "connected", "connectedForMillis" to 5L)

        assertEquals(60_005L, carriedClock(snapshot, 60_000)["connectedForMillis"])
        assertEquals("the snapshot itself stays", 5L, snapshot["connectedForMillis"])
    }

    @Test
    fun `other states keep the number they were given`() {
        listOf("disconnected", "connecting").forEach { state ->
            val snapshot = mapOf<String, Any>("state" to state, "connectedForMillis" to 0L)

            assertEquals(0L, carriedClock(snapshot, 60_000)["connectedForMillis"])
        }
    }

    @Test
    fun `a pause counts down between statuses and holds until the service ends it`() {
        val snapshot = mapOf<String, Any>("state" to "disconnected", "pauseLeftMillis" to 90_000L)

        assertEquals(30_000L, carriedClock(snapshot, 60_000)["pauseLeftMillis"])
        assertEquals(1L, carriedClock(snapshot, 120_000)["pauseLeftMillis"])
        assertEquals("the snapshot itself stays", 90_000L, snapshot["pauseLeftMillis"])
    }

    @Test
    fun `a snapshot without a pause keeps its zero`() {
        val snapshot = mapOf<String, Any>("state" to "disconnected", "pauseLeftMillis" to 0L)

        assertSame(snapshot, carriedClock(snapshot, 60_000))
    }

    @Test
    fun `a snapshot without a clock is left alone`() {
        val snapshot = mapOf<String, Any>("state" to "connected")

        assertSame(snapshot, carriedClock(snapshot, 60_000))
    }

    @Test
    fun `the status file is what the channel sends`() {
        val status = Bundle().apply {
            TunnelState.CONNECTED.putInto(this)
            putLong(ChannelKeys.CONNECTED_FOR, 90_000L)
            putLong(ChannelKeys.PAUSE_LEFT, 300_000L)
            putBoolean(ChannelKeys.ALWAYS_ON, true)
            putBoolean(ChannelKeys.LOCKDOWN, false)
            putBoolean(ChannelKeys.DOWN_BY_RULE, true)
            putString(ChannelKeys.PROXY_LISTENING, "0.0.0.0:1080")
            putInt(ChannelKeys.PROXY_CLIENTS, 2)
            putBoolean(ChannelKeys.STOP_ASKED, true)
            putBoolean(ChannelKeys.UNANSWERED, true)
            putBoolean(ChannelKeys.STARVED, true)
            putBoolean(ChannelKeys.LOCAL_NETWORKS_BEHIND, true)
            putBoolean(ChannelKeys.APPS_BEHIND, true)
            putString(ChannelKeys.CONFIG_DIGEST, "5f1d0c3e")
            putString(ChannelKeys.SESSION_SERVER_ID, "flat")
            putString(ChannelKeys.SESSION_NAME, "203.0.113.10")
            putString(ChannelKeys.SESSION_BASE_SERVER_ID, "home")
            putString(ChannelKeys.SESSION_BASE_CONTAINER, "amnezia-xray")
            SessionReading(
                container = "amnezia-awg",
                protocol = "awg",
                ipv6 = "block",
                resolverAddress = "1.1.1.1",
                resolverTransport = "https",
                systemDns = true,
                nameIsAddress = true,
                terms = """{"anchorServerId":"office","endpointPort":51830,"answers":{"cabin":42000}}""",
                movedByNetwork = true,
            ).putInto(this)
        }

        val written = JSONObject(statusMap(status, Reachability.PORTAL) {
            listOf(NeighbourAddress("192.168.1.20", "wifi"), NeighbourAddress("192.168.42.129", "ethernet"))
        } as Map<*, *>).toString(2) + "\n"

        val fixture = checkNotNull(javaClass.classLoader?.getResource("tunnel_status.json")).readText().replace("\r\n", "\n")
        assertEquals(fixture, written)
    }

    @Test
    fun `always-on and lockdown nobody could read are left out rather than off`() {
        val status = Bundle().apply { TunnelState.CONNECTED.putInto(this) }

        val map = statusMap(status, Reachability.VALIDATED) { emptyList() }

        assertFalse(STATUS_ALWAYS_ON in map)
        assertFalse(STATUS_LOCKDOWN in map)
    }

    @Test
    fun `a port heard only on the device is not shared and a missing count is left out`() {
        val status = Bundle().apply {
            TunnelState.CONNECTED.putInto(this)
            putString(ChannelKeys.PROXY_LISTENING, "127.0.0.1:1080")
        }

        val proxy = statusMap(status, Reachability.VALIDATED) { wifi("192.168.1.20") }["proxy"] as Map<*, *>

        assertEquals(mapOf("listening" to "127.0.0.1:1080", "shared" to false), proxy)
    }

    @Test
    fun `the guests of a port are listed with their ends, and one that takes guests but has none says so`() {
        fun guestsOf(vararg ids: String) = statusMap(Bundle().apply {
            TunnelState.CONNECTED.putInto(this)
            putString(ChannelKeys.PROXY_LISTENING, "0.0.0.0:1080")
            putStringArray(ChannelKeys.PROXY_GUEST_IDS, arrayOf(*ids))
            putLongArray(ChannelKeys.PROXY_GUEST_ENDS, longArrayOf(1_756_403_600_000L, 0L).copyOf(ids.size))
            putBooleanArray(ChannelKeys.PROXY_GUEST_LOCAL, booleanArrayOf(true, false).copyOf(ids.size))
        }, Reachability.VALIDATED) { emptyList() }.let { (it["proxy"] as Map<*, *>)["guests"] }

        assertEquals(
            listOf(mapOf("id" to "1", "untilMillis" to 1_756_403_600_000L, "localNetwork" to true), mapOf("id" to "2")),
            guestsOf("1", "2"),
        )
        assertEquals(emptyList<Any>(), guestsOf())
    }

    @Test
    fun `a shared port with no local network names no address`() {
        val status = Bundle().apply {
            TunnelState.CONNECTED.putInto(this)
            putString(ChannelKeys.PROXY_LISTENING, "0.0.0.0:1080")
        }

        val proxy = statusMap(status, Reachability.VALIDATED) { emptyList() }["proxy"] as Map<*, *>

        assertEquals(mapOf("listening" to "0.0.0.0:1080", "shared" to true), proxy)
    }

    @Test
    fun `the address a neighbour reaches is on Wi-Fi or the hotspot, never the mobile network`() {
        fun address(text: String) = InetAddress.getByName(text)
        val mobile = "rmnet_data0" to listOf(address("10.71.4.2"))

        assertEquals(wifi("192.168.1.20"), lanAddressesAmong(listOf(mobile, "wlan0" to listOf(address("192.168.1.20")))))
        assertEquals(wifi("10.42.0.1"), lanAddressesAmong(listOf(mobile, "swlan0" to listOf(address("fe80::1"), address("10.42.0.1")))))
        assertEquals(emptyList<NeighbourAddress>(), lanAddressesAmong(listOf(mobile)))
    }

    @Test
    fun `every local network the phone shares is named, the likeliest first`() {
        fun address(text: String) = InetAddress.getByName(text)

        val named = lanAddressesAmong(
            listOf(
                "rndis0" to listOf(address("192.168.42.129")),
                "swlan0" to listOf(address("10.42.0.1")),
                "wlan0" to listOf(address("192.168.1.20")),
            ),
        )

        assertEquals(
            listOf(
                NeighbourAddress("192.168.1.20", "wifi"),
                NeighbourAddress("10.42.0.1", "wifi"),
                NeighbourAddress("192.168.42.129", "ethernet"),
            ),
            named,
        )
    }

    private fun wifi(address: String) = listOf(NeighbourAddress(address, "wifi"))

    @Test
    fun `a session names its server`() {
        val status = Bundle().apply {
            TunnelState.CONNECTED.putInto(this)
            putString(ChannelKeys.SESSION_SERVER_ID, "server-1")
        }

        val map = statusMap(status, Reachability.VALIDATED)

        assertEquals(mapOf("serverId" to "server-1", "description" to ""), map["session"])
        assertFalse(map.containsKey("configDigest"))
    }

    @Test
    fun `a session whose name is its address says so, and one whose name is not leaves it out`() {
        fun session(nameIsAddress: Boolean) = statusMap(
            Bundle().apply {
                TunnelState.CONNECTED.putInto(this)
                putString(ChannelKeys.SESSION_SERVER_ID, "server-1")
                putString(ChannelKeys.SESSION_NAME, "203.0.113.7")
                SessionReading(protocol = "awg", nameIsAddress = nameIsAddress).putInto(this)
            },
            Reachability.VALIDATED,
        )["session"]

        assertEquals(
            mapOf("serverId" to "server-1", "description" to "203.0.113.7", "protocol" to "awg", "nameIsAddress" to true),
            session(nameIsAddress = true),
        )
        assertEquals(mapOf("serverId" to "server-1", "description" to "203.0.113.7", "protocol" to "awg"), session(nameIsAddress = false))
    }

    @Test
    fun `apps the service let through are named only while there are some`() {
        val status = Bundle().apply {
            TunnelState.CONNECTED.putInto(this)
            putBundle(ChannelKeys.APPS_LET_THROUGH, Bundle().apply { putLong("com.example.game", 1_700_000_900_000L) })
        }
        val none = Bundle().apply { putBundle(ChannelKeys.APPS_LET_THROUGH, Bundle()) }

        assertEquals(mapOf("com.example.game" to 1_700_000_900_000L), statusMap(status, Reachability.VALIDATED)["appsLetThrough"])
        assertFalse(statusMap(none, Reachability.VALIDATED).containsKey("appsLetThrough"))
    }

    @Test
    fun `a status without a state is disconnected`() {
        assertEquals("disconnected", statusMap(Bundle(), Reachability.UNKNOWN)["state"])
    }
}
