package io.verqis.client.protocol

import io.verqis.client.protocol.PortBusyException
import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.protocol.RaiseException
import java.net.InetAddress
import java.net.ServerSocket
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class ProxyProfileTest {

    private fun profileOn(port: Int) =
        ProxyProfile(host = "127.0.0.1", port = port, user = "someone", password = "secret")

    @Test(expected = PortBusyException::class)
    fun `a port another app holds is refused by name`() {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { held ->
            profileOn(held.localPort).ensureListenable()
        }
    }

    @Test
    fun `a port nobody holds is let go again`() {
        val port = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { it.localPort }

        profileOn(port).ensureListenable()
        profileOn(port).ensureListenable()
    }

    @Test
    fun `a shared port listens on every interface`() {
        val config = JSONObject("""{"proxy":{"mode":"share","port":8080,"user":"someone","password":"secret"}}""")

        assertEquals(ProxyProfile("0.0.0.0", 8080, "someone", "secret"), requireProxyProfile(config))
    }

    @Test(expected = RaiseException::class)
    fun `a port without a user is refused`() {
        requireProxyProfile(JSONObject("""{"proxy":{"mode":"loopback","port":1080,"password":"secret"}}"""))
    }

    @Test(expected = RaiseException::class)
    fun `a port without a password is refused`() {
        requireProxyProfile(JSONObject("""{"proxy":{"mode":"loopback","port":1080,"user":"someone"}}"""))
    }
}
