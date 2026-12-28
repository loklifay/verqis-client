package io.verqis.client.xray

import android.net.ConnectivityManager
import android.system.OsConstants
import java.net.InetAddress
import java.net.InetSocketAddress
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class FlowNamerTest {

    private val application = RuntimeEnvironment.getApplication()

    private val withApps = JSONObject(
        """{"routing": {"rules": [
            {"type": "field", "process": ["org.example.browser", "org.example.mail"], "outboundTag": "sel-work"},
            {"type": "field", "process": "org.example.game", "outboundTag": "direct"},
            {"type": "field", "domain": ["example.org"], "outboundTag": "proxy"}
        ]}}"""
    )

    /** Names [packages] as the owner of every flow: the system service here gives every flow one uid. */
    private fun ownedBy(vararg packages: String) {
        val uid = checkNotNull(application.getSystemService(ConnectivityManager::class.java)).getConnectionOwnerUid(
            OsConstants.IPPROTO_TCP,
            InetSocketAddress(InetAddress.getByName("10.8.1.2"), 40000),
            InetSocketAddress(InetAddress.getByName("198.51.100.7"), 443),
        )
        shadowOf(application.packageManager).setPackagesForUid(uid, *packages)
    }

    private fun namer() = checkNotNull(FlowNamer.of(application, withApps))

    @Test
    fun `the packages are read from every rule, as one name or a list`() {
        assertEquals(setOf("org.example.browser", "org.example.mail", "org.example.game"), FlowNamer.namedIn(withApps))
    }

    @Test
    fun `a document without an application rule builds no namer`() {
        assertNull(FlowNamer.of(application, JSONObject("""{"routing": {"rules": [{"ip": ["10.0.0.0/8"]}]}}""")))
        assertNull(FlowNamer.of(application, JSONObject()))
    }

    @Test
    @Config(sdk = [28])
    fun `below Android 10 no namer is built`() {
        assertNull(FlowNamer.of(application, withApps))
    }

    @Test
    fun `a flow is named by the package of its owner`() {
        ownedBy("org.example.browser")

        assertEquals("org.example.browser", namer().name("tcp", "10.8.1.2", 40000, "198.51.100.7", 443))
    }

    @Test
    fun `of a uid several packages share the one a rule names is given, else the first`() {
        assertEquals("org.example.mail", FlowNamer.chosen(listOf("com.example.shared", "org.example.mail"), FlowNamer.namedIn(withApps)))
        assertEquals("com.example.shared", FlowNamer.chosen(listOf("com.example.shared", "com.example.other"), FlowNamer.namedIn(withApps)))

        ownedBy("com.example.shared", "org.example.game")
        assertEquals("org.example.game", namer().name("tcp", "10.8.1.2", 40000, "198.51.100.7", 443))
    }

    @Test
    fun `a flow without a nameable owner or of another network is named nothing`() {
        assertEquals("", namer().name("tcp", "10.8.1.2", 40000, "198.51.100.7", 443))

        ownedBy("org.example.browser")
        assertEquals("", namer().name("icmp", "10.8.1.2", 40000, "198.51.100.7", 443))
        assertEquals("", FlowNamer.chosen(emptyList(), setOf("org.example.browser")))
    }
}
