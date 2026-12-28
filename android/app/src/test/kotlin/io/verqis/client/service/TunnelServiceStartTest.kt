package io.verqis.client.service

import android.Manifest
import android.app.AppOpsManager
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import androidx.datastore.dataStoreFile
import android.net.ConnectivityManager
import android.net.VpnManager
import android.net.VpnService
import android.os.Bundle
import android.os.Process
import android.os.SystemClock
import io.verqis.client.AwgService
import io.verqis.client.Ikev2Service
import io.verqis.client.XrayService
import io.verqis.client.protocol.BadConfigException
import io.verqis.client.protocol.TunnelState
import java.net.ServerSocket
import java.net.UnknownHostException
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowVpnService

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceStartTest : ServiceTest() {

    private fun <S : TunnelService> Harness<S>.start(intent: Intent, flags: Int = 0, startId: Int = 1) {
        service.onStartCommand(intent, flags, startId)
        idle()
    }

    private fun startedServices(): List<Intent> = generateSequence { shadowOf(app).nextStartedService }.toList()

    private fun proxyConfig(port: Int = ServerSocket(0).use { it.localPort }) =
        """{"protocol":"awg","description":"Port","proxy":{"mode":"loopback","port":$port}}"""

    @Test
    fun `a start raises the config it names, not the last one`() {
        val tunnel = awgService()
        dependencies.record.text = """{"protocol":"awg","description":"Earlier","sessionServerId":"earlier"}"""
        val named = dependencies.handoff.put("""{"protocol":"awg","description":"Named","sessionServerId":"named"}""")

        tunnel.start(Intent(app, AwgService::class.java).putExtra(ChannelKeys.CONFIG_NAME, named))
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals("named", tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID))
    }

    @Test
    fun `a start whose named config is gone raises nothing`() {
        val tunnel = awgService()
        dependencies.record.text = DEFAULT_CONFIG

        tunnel.start(Intent(app, AwgService::class.java).putExtra(ChannelKeys.CONFIG_NAME, UUID.randomUUID().toString()))
        settle()

        assertEquals(listOf("invalid_config"), tunnel.errors())
        assertEquals(0, awg.starts.get())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
    }

    @Test
    fun `a redelivered start whose named config is gone raises the one kept for it`() {
        val tunnel = awgService()
        dependencies.record.document = ConfigDocument(KeptConfig(DEFAULT_CONFIG, "sent"))

        tunnel.start(
            Intent(app, AwgService::class.java)
                .putExtra(ChannelKeys.CONFIG_NAME, UUID.randomUUID().toString())
                .putExtra(TunnelExtras.CONFIG_ORIGIN, "sent"),
            Service.START_FLAG_REDELIVERY
        )
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a redelivered start whose named config is gone raises nothing when the kept one is another start's`() {
        val tunnel = awgService()
        dependencies.record.document = ConfigDocument(KeptConfig(DEFAULT_CONFIG, "earlier"))

        tunnel.start(
            Intent(app, AwgService::class.java)
                .putExtra(ChannelKeys.CONFIG_NAME, UUID.randomUUID().toString())
                .putExtra(TunnelExtras.CONFIG_ORIGIN, "sent"),
            Service.START_FLAG_REDELIVERY
        )
        settle()

        assertEquals(listOf("invalid_config"), tunnel.errors())
        assertEquals(0, awg.starts.get())
    }

    @Test
    fun `a connect by name raises the config it names`() {
        val tunnel = awgService()
        val named = dependencies.handoff.put("""{"protocol":"awg","description":"Named","sessionServerId":"named"}""")

        tunnel.send(ServiceAction.CONNECT, Bundle().apply { putString(ChannelKeys.CONFIG_NAME, named) })
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals("named", tunnel.statuses().last().getString(ChannelKeys.SESSION_SERVER_ID))
    }

    @Test
    fun `a connect whose named config is gone raises nothing`() {
        val tunnel = awgService()
        dependencies.record.text = DEFAULT_CONFIG

        tunnel.send(ServiceAction.CONNECT, Bundle().apply { putString(ChannelKeys.CONFIG_NAME, UUID.randomUUID().toString()) })
        settle()

        assertEquals(listOf("invalid_config"), tunnel.errors())
        assertEquals(0, awg.starts.get())
    }

    @Test
    fun `a config of another service is refused without its engine`() {
        val tunnel = awgService()

        tunnel.connect("""{"protocol":"xray"}""")
        settle()

        assertEquals(listOf("invalid_config"), tunnel.errors())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(0, xray.initializations.get())
        assertEquals(0, xray.starts.get())
    }

    @Test
    fun `an unreadable config is refused twice and does not become the last one`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        waitUntil("the record") { dependencies.record.text == DEFAULT_CONFIG }

        tunnel.connect("{not json")
        settle()

        assertEquals(listOf("invalid_config", "invalid_config"), tunnel.errors())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(DEFAULT_CONFIG, dependencies.record.text)
    }

    @Test
    fun `always-on in a service that does not own the config hands it to the owner`() {
        dependencies.record.text = """{"protocol":"xray","description":"X"}"""
        val tunnel = awgService(bind = false, register = false)
        startedServices()

        tunnel.start(Intent(VpnService.SERVICE_INTERFACE))

        val shadow = shadowOf(tunnel.service)
        assertEquals(TUNNEL_NOTIFICATION_ID, shadow.lastForegroundNotificationId)
        assertTrue(shadow.isForegroundStopped)
        assertTrue(shadow.notificationShouldRemoved)
        val started = startedServices().single()
        assertEquals(XrayService::class.java.name, started.component?.className)
        assertNull(started.extras)
        assertTrue(shadow.isStoppedBySelf)

        val owner = xrayService()
        owner.start(started)
        owner.network(NETWORK_ONE)
        waitUntil("the owner raising the last config") { owner.state == TunnelState.CONNECTED }
        assertEquals(listOf("X"), xray.startNames.toList())
    }

    @Test
    fun `always-on that cannot reach the owner says so and stops`() {
        dependencies.record.text = """{"protocol":"xray","description":"X"}"""
        val tunnel = awgService()
        tunnel.service.startOwner = { _, _ -> false }

        tunnel.start(Intent(VpnService.SERVICE_INTERFACE))

        assertEquals(listOf("tunnel_error"), tunnel.errors())
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
    }

    @Test
    fun `always-on refuses a proxy session`() {
        dependencies.record.text = proxyConfig()
        val tunnel = awgService()

        tunnel.start(Intent(VpnService.SERVICE_INTERFACE))
        settle()

        assertEquals(listOf("invalid_config"), tunnel.errors())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(0, awg.starts.get())
    }

    @Test
    fun `a start without extras raises the last config`() {
        dependencies.record.text = DEFAULT_CONFIG
        val tunnel = awgService()

        tunnel.start(Intent(app, AwgService::class.java))
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(listOf("Test"), awg.startNames.toList())
        assertEquals(TUNNEL_NOTIFICATION_ID, shadowOf(tunnel.service).lastForegroundNotificationId)
    }

    @Test
    fun `a restart in a trusted network keeps the tunnel down until another network`() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        val config = JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString()
        dependencies.record.text = config
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val active = checkNotNull(manager.activeNetwork)
        shadowOf(manager).setNetworkCapabilities(active, capabilities())
        shadowOf(manager).setLinkProperties(active, linkProperties(gateway = "192.168.1.1"))
        val tunnel = awgService()

        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, config), Service.START_FLAG_REDELIVERY)
        tunnel.network(NETWORK_ONE, link = linkProperties(gateway = "192.168.1.1"))
        settle()

        assertEquals(0, awg.starts.get())
        val status = tunnel.statuses().last()
        assertEquals(TunnelState.DISCONNECTED, TunnelState.of(status))
        assertTrue(status.getBoolean(ChannelKeys.DOWN_BY_RULE))
        assertEquals("Trusted network", tunnel.service.postedNotificationTexts?.title)
        tunnel.service.onUnbind(Intent())
        idle()
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", gateway = "10.0.0.1"))
        waitUntil("the tunnel back in another network") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a restart in a trusted network under always-on raises the tunnel`() {
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        val config = JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString()
        dependencies.record.text = config
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val active = checkNotNull(manager.activeNetwork)
        shadowOf(manager).setNetworkCapabilities(active, capabilities())
        shadowOf(manager).setLinkProperties(active, linkProperties(gateway = "192.168.1.1"))
        val tunnel = awgService()
        tunnel.service.alwaysOnForTest = true

        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, config), Service.START_FLAG_REDELIVERY)
        tunnel.network(NETWORK_ONE, link = linkProperties(gateway = "192.168.1.1"))

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a raise with no network waits behind a held interface and goes on once one opens`() {
        val tunnel = awgHarness()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }

        tunnel.connect(JSONObject(DEFAULT_CONFIG).put("waitForNetwork", true).toString())
        waitUntil("waiting") { tunnel.state == TunnelState.WAITING && tunnel.lastStatus() == TunnelState.WAITING }
        assertTrue(awg.startNames.isEmpty())
        assertFalse(holding.closed)

        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(listOf("Test"), awg.startNames.toList())
        waitUntil("the hold let go") { holding.closed }
        val stages = JSONArray(SessionHistory.toJson()).let { it.getJSONObject(it.length() - 1) }.getJSONArray("stages")
        assertEquals("network", stages.getJSONObject(0).getString("name"))
    }

    @Test
    fun `a stop ends the wait for a network and its hold`() {
        val tunnel = awgHarness()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        tunnel.connect(JSONObject(DEFAULT_CONFIG).put("waitForNetwork", true).toString())
        waitUntil("waiting") { tunnel.state == TunnelState.WAITING }

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.network(NETWORK_ONE)

        assertTrue(holding.closed)
        assertTrue(awg.startNames.isEmpty())
    }

    private fun cancelWait() = app.sendBroadcast(Intent(TunnelActions.CANCEL_WAIT).setPackage(app.packageName))

    @Test
    fun `the wait ended from the notification raises nothing once a network opens`() {
        val tunnel = awgService()
        tunnel.waitForNetwork()

        cancelWait()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.network(NETWORK_ONE)
        settle()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertTrue(awg.startNames.isEmpty())
    }

    @Test
    fun `the end of a wait pressed after the session came up leaves it up`() {
        val tunnel = awgService()
        tunnel.waitForNetwork()
        tunnel.network(NETWORK_ONE)
        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }

        cancelWait()
        settle()

        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
    }

    private fun Harness<*>.waitForNetwork() {
        connect(JSONObject(DEFAULT_CONFIG).put("waitForNetwork", true).toString())
        waitUntil("waiting") { state == TunnelState.WAITING && lastStatus() == TunnelState.WAITING }
    }

    private fun Harness<*>.lookupFailsAfterTheWait() {
        awg.startFailure = UnknownHostException("No resolver answers yet")
        waitForNetwork()
        network(NETWORK_ONE)
        waitUntil("the first try") { awg.starts.get() == 1 }
        settle()
    }

    @Test
    fun `a name that does not resolve right after the wait is looked up once more behind the same hold`() {
        val tunnel = awgService()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        tunnel.lookupFailsAfterTheWait()
        assertEquals(TunnelState.CONNECTING, tunnel.state)
        assertTrue(tunnel.errors().isEmpty())
        assertFalse(holding.closed)

        awg.startFailure = null
        advance(2_000L)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(2, awg.starts.get())
        waitUntil("the hold let go") { holding.closed }
    }

    @Test
    fun `a name that does not resolve twice after the wait ends the start`() {
        val tunnel = awgService()
        tunnel.lookupFailsAfterTheWait()

        advance(2_000L)

        waitUntil("refused") { tunnel.state == TunnelState.DISCONNECTED && tunnel.errors().isNotEmpty() }
        assertEquals(listOf("server_unresolved"), tunnel.errors())
        assertEquals(2, awg.starts.get())
    }

    @Test
    fun `a stop before the second lookup leaves the tunnel down`() {
        val tunnel = awgService()
        tunnel.lookupFailsAfterTheWait()

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        awg.startFailure = null
        advance(2_000L)
        settle()

        assertEquals(1, awg.starts.get())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
    }

    @Test
    fun `only a name unresolved after a wait is tried again`() {
        val refused = awgService()
        awg.startFailure = BadConfigException("The config field port holds an unreadable value")
        refused.waitForNetwork()
        refused.network(NETWORK_ONE)
        waitUntil("the config refused") { refused.state == TunnelState.DISCONNECTED }
        assertEquals(1, awg.starts.get())

        val straight = awgService()
        awg.startFailure = UnknownHostException("No resolver answers yet")
        straight.network(NETWORK_ONE)
        straight.connect(JSONObject(DEFAULT_CONFIG).put("waitForNetwork", true).toString())
        waitUntil("the lookup refused") { awg.starts.get() == 2 && straight.state == TunnelState.DISCONNECTED }
        advance(2_000L)
        settle()
        assertEquals(2, awg.starts.get())
    }

    @Test
    fun `a holding interface refused for a moment is asked for once more`() {
        val tunnel = awgService()
        val holding = Holding()
        var asked = 0
        tunnel.service.holdingForTest = { holding.takeIf { ++asked == 2 } }
        tunnel.waitForNetwork()

        advance(1_000L)
        assertEquals(2, asked)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        waitUntil("the hold let go") { holding.closed }
    }

    @Test
    fun `a wait no interface can hold still raises the tunnel once the network opens`() {
        val tunnel = awgService()
        var asked = 0
        tunnel.service.holdingForTest = { asked++; null }
        tunnel.waitForNetwork()

        advance(60_000L)
        assertEquals(2, asked)
        assertEquals(TunnelState.WAITING, tunnel.state)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a wait without the consent ends with its reason and starts nothing later`() {
        val tunnel = awgService()
        tunnel.service.holdingForTest = { null }
        shadowOf(app.getSystemService(AppOpsManager::class.java))
            .setMode("android:activate_vpn", Process.myUid(), app.packageName, AppOpsManager.MODE_IGNORED)

        tunnel.connect(JSONObject(DEFAULT_CONFIG).put("waitForNetwork", true).toString())
        waitUntil("refused") { tunnel.state == TunnelState.DISCONNECTED && tunnel.errors().isNotEmpty() }
        tunnel.network(NETWORK_ONE)
        settle()

        assertEquals(listOf("permission_denied"), tunnel.errors())
        assertEquals(0, awg.starts.get())
    }

    @Test
    fun `a redelivered start raises the config a live change left, not the one it was sent`() {
        val first = awgHarness()
        val sent = """{"protocol":"awg","description":"A"}"""
        val changed = """{"protocol":"awg","description":"B"}"""
        first.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, sent))
        first.network(NETWORK_ONE)
        waitUntil("connected") { first.state == TunnelState.CONNECTED }
        first.send(ServiceAction.RECONFIGURE, android.os.Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, changed)
        })
        waitUntil("the record") { dependencies.record.text == changed }
        first.destroy()

        val tunnel = awgService()
        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, sent), Service.START_FLAG_REDELIVERY)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(listOf("A", "B"), awg.startNames.toList())
        settle()
        assertEquals(changed, dependencies.record.text)
    }

    @Test
    fun `a start the system delivers again after a stop by hand leaves the tunnel down`() {
        val first = awgService()
        first.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, DEFAULT_CONFIG))
        first.network(NETWORK_ONE)
        waitUntil("connected") { first.state == TunnelState.CONNECTED }
        first.disconnect()
        waitUntil("the stop written") { runBlocking { TunnelStateFile.read() }.upWanted == false }
        first.destroy()

        val again = awgService()
        again.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, DEFAULT_CONFIG), Service.START_FLAG_REDELIVERY)
        again.network(NETWORK_ONE)
        settle()

        assertEquals(1, awg.starts.get())
        assertFalse(again.state in setOf(TunnelState.CONNECTING, TunnelState.CONNECTED))
    }

    @Test
    fun `a redelivered start raises the config it was sent, not the one an earlier start left`() {
        val first = awgHarness()
        first.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"awg","description":"A"}"""))
        first.network(NETWORK_ONE)
        waitUntil("connected") { first.state == TunnelState.CONNECTED }
        waitUntil("the record") { dependencies.record.text.contains("\"A\"") }
        first.destroy()

        val tunnel = awgService()
        tunnel.start(
            Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"awg","description":"B"}"""),
            Service.START_FLAG_REDELIVERY
        )
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(listOf("A", "B"), awg.startNames.toList())
    }

    @Test
    fun `the address that answered reaches the start it came with and the session keeps the name`() {
        val sent = """{"protocol":"awg","description":"A","hostName":"vpn.example","answeringAddress":"198.51.100.8"}"""
        val first = awgHarness()
        first.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, sent))
        first.network(NETWORK_ONE)
        waitUntil("connected") { first.state == TunnelState.CONNECTED }
        waitUntil("the record") { dependencies.record.text.contains("\"A\"") }
        first.destroy()

        val tunnel = awgService()
        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, sent), Service.START_FLAG_REDELIVERY)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(listOf("198.51.100.8", ""), awg.startConfigs.map { it.optString("answeringAddress") })
        assertEquals(listOf("vpn.example", "vpn.example"), awg.startConfigs.map { it.optString("hostName") })
        assertFalse("answeringAddress" in dependencies.record.text)
    }

    @Test
    fun `the config of a start is kept as it was written, less the address that answered`() {
        val spaced = """{ "protocol" : "awg", "description" : "A", "path" : "a/b" }"""
        val plain = awgHarness()
        plain.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, spaced))
        waitUntil("the record") { dependencies.record.text == spaced }
        plain.disconnect()
        plain.destroy()

        val answered = """{"protocol":"awg","answeringAddress":"198.51.100.8","description":"B","hostName":"vpn.example"}"""
        val tunnel = awgService()
        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, answered))

        waitUntil("the record") { dependencies.record.text == """{"protocol":"awg","description":"B","hostName":"vpn.example"}""" }
    }

    @Test
    fun `a start delivered again of another start looks the name up as well`() {
        val tunnel = awgService()
        tunnel.start(
            Intent(app, AwgService::class.java).putExtra(
                TunnelExtras.VPN_CONFIG,
                """{"protocol":"awg","description":"B","hostName":"vpn.example","answeringAddress":"198.51.100.8"}"""
            ),
            Service.START_FLAG_REDELIVERY
        )
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertFalse(awg.startConfigs.single().has("answeringAddress"))
    }

    @Test
    fun `the starts delivered again in order raise the last of them`() {
        val sentFirst = """{"protocol":"awg","description":"A"}"""
        val sentLast = """{"protocol":"awg","description":"B"}"""
        val first = awgHarness()
        first.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, sentFirst))
        first.network(NETWORK_ONE)
        waitUntil("connected") { first.state == TunnelState.CONNECTED }
        waitUntil("the record") { dependencies.record.text == sentFirst }
        first.destroy()

        val tunnel = awgService()
        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, sentFirst), Service.START_FLAG_REDELIVERY, startId = 1)
        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, sentLast), Service.START_FLAG_REDELIVERY, startId = 2)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED && awg.startNames.lastOrNull() == "B" }
        settle()
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals("B", awg.startNames.last())
        assertEquals(sentLast, dependencies.record.text)
    }

    @Test
    fun `a restart with no network yet keeps the tunnel down once the trusted one comes`() {
        val trusted = JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))
        val config = JSONObject(DEFAULT_CONFIG).put("trustedNetworks", trusted).toString()
        dependencies.record.text = config
        shadowOf(app.getSystemService(ConnectivityManager::class.java)).setActiveNetworkInfo(null)
        val tunnel = awgService()

        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, config), Service.START_FLAG_REDELIVERY)
        waitUntil("the start taken") { tunnel.state in setOf(TunnelState.CONNECTING, TunnelState.WAITING) }
        tunnel.network(NETWORK_ONE, link = linkProperties(gateway = "192.168.1.1"))

        waitUntil("down by the rule") {
            tunnel.state == TunnelState.DISCONNECTED &&
                tunnel.statuses().lastOrNull()?.getBoolean(ChannelKeys.DOWN_BY_RULE) == true
        }
        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", gateway = "10.0.0.1"))
        waitUntil("the tunnel back in another network") { tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a system event adopts the system's session and stops a service with nothing to keep`() {
        val ikev2 = Engines.ikev2
        ikev2.adopts = true
        dependencies.record.text = """{"protocol":"ikev2","description":"Profile"}"""
        val tunnel = keep(Harness(Ikev2Service::class.java, bind = false, register = false))
        assertEquals(1, ikev2.initializations.get())

        tunnel.start(Intent(VpnManager.ACTION_VPN_MANAGER_EVENT))

        assertEquals(1, ikev2.events.size)
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
        assertEquals(0, shadowOf(tunnel.service).lastForegroundNotificationId)
    }

    @Test
    fun `a stop with no system session to adopt stops the profile itself`() {
        Engines.ikev2.adopts = false
        dependencies.record.text = """{"protocol":"ikev2","description":"Profile"}"""
        val tunnel = keep(Harness(Ikev2Service::class.java, bind = false, register = false))

        tunnel.start(Intent(app, Ikev2Service::class.java).setAction(TunnelActions.STOP))

        assertEquals(1, dependencies.ikev2Stops.get())
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
    }

    @Test
    fun `a stop of an adopted system session goes through its engine`() {
        val ikev2 = Engines.ikev2
        ikev2.adopts = true
        ikev2.adoptsUp = true
        dependencies.record.text = """{"protocol":"ikev2","description":"Profile"}"""
        val tunnel = keep(Harness(Ikev2Service::class.java, bind = false, register = false))

        tunnel.start(Intent(app, Ikev2Service::class.java).setAction(TunnelActions.STOP))
        settle()

        assertEquals(1, ikev2.stops.get())
        assertEquals(0, dependencies.ikev2Stops.get())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
    }

    @Test
    fun `an adopted system session names the server of its config`() {
        val ikev2 = Engines.ikev2
        ikev2.adopts = true
        ikev2.adoptsUp = true
        dependencies.record.text = """{"protocol":"ikev2","description":"Profile","sessionServerId":"s1"}"""
        val tunnel = keep(Harness(Ikev2Service::class.java))

        tunnel.send(ServiceAction.REQUEST_STATUS)

        val status = tunnel.events(ServiceEvent.STATUS).last()
        assertEquals(TunnelState.CONNECTED, TunnelState.of(status))
        assertEquals("s1", status.getString(ChannelKeys.SESSION_SERVER_ID))
        assertEquals("Profile", status.getString(ChannelKeys.SESSION_NAME))
    }

    @Test
    fun `a raise of another protocol takes the IKEv2 profile away first`() {
        val tunnel = awgService()

        tunnel.connectAndWait()

        assertEquals(1, dependencies.ikev2Removals.get())
    }

    @Test
    fun `a missing consent opens the consent screen and a start after it raises the last config`() {
        ShadowVpnService.setPrepareResult(Intent("consent"))
        dependencies.record.text = DEFAULT_CONFIG
        val tunnel = awgService()

        tunnel.start(Intent(app, AwgService::class.java))
        settle()

        val consent = checkNotNull(shadowOf(app).nextStartedActivity)
        assertEquals(TunnelService.CONSENT_ACTIVITY, consent.component?.className)
        assertTrue(consent.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)
        assertEquals(TunnelFamily.AWG, consent.getSerializableExtra(TunnelExtras.PROTOCOL, TunnelFamily::class.java))
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(0, awg.starts.get())

        ShadowVpnService.setPrepareResult(null)
        tunnel.start(consent.consented(), startId = 2)
        tunnel.network(NETWORK_ONE)
        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(listOf("Test"), awg.startNames.toList())
    }

    /** What the consent screen starts the service with once the person agreed. */
    private fun Intent.consented(): Intent = Intent(app, AwgService::class.java)
        .putExtra(TunnelExtras.AFTER_PERMISSION_CHECK, true)
        .putExtra(TunnelExtras.CONSENT_ATTEMPT, getLongExtra(TunnelExtras.CONSENT_ATTEMPT, 0L))

    @Test
    fun `a consent given after a stop by hand does not raise the session`() {
        ShadowVpnService.setPrepareResult(Intent("consent"))
        dependencies.record.text = DEFAULT_CONFIG
        val tunnel = awgService()
        tunnel.start(Intent(app, AwgService::class.java))
        settle()
        val consent = checkNotNull(shadowOf(app).nextStartedActivity)

        tunnel.disconnect()
        ShadowVpnService.setPrepareResult(null)
        tunnel.start(consent.consented(), startId = 2)
        tunnel.network(NETWORK_ONE)
        settle()

        assertEquals(0, awg.starts.get())
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
    }

    @Test
    fun `a consent reaches the service that stopped itself while it was asked`() {
        ShadowVpnService.setPrepareResult(Intent("consent"))
        dependencies.record.text = DEFAULT_CONFIG
        awgService().start(Intent(app, AwgService::class.java))
        settle()
        val consent = checkNotNull(shadowOf(app).nextStartedActivity)

        ShadowVpnService.setPrepareResult(null)
        val again = awgService()
        again.start(consent.consented())
        again.network(NETWORK_ONE)

        waitUntil("connected") { again.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a consent the system delivers again to a new process raises the session again`() {
        ShadowVpnService.setPrepareResult(Intent("consent"))
        dependencies.record.text = DEFAULT_CONFIG
        awgService().start(Intent(app, AwgService::class.java))
        settle()
        val consent = checkNotNull(shadowOf(app).nextStartedActivity)
        ShadowVpnService.setPrepareResult(null)
        val first = awgService()
        first.start(consent.consented())
        first.network(NETWORK_ONE)
        waitUntil("connected") { first.state == TunnelState.CONNECTED }
        first.destroy()

        val again = awgService()
        again.start(consent.consented(), flags = Service.START_FLAG_REDELIVERY)
        again.network(NETWORK_ONE)

        waitUntil("connected again") { again.state == TunnelState.CONNECTED }
        assertEquals(2, awg.starts.get())
    }

    @Test
    fun `a consent the system delivers again after a stop by hand leaves the tunnel down`() {
        ShadowVpnService.setPrepareResult(Intent("consent"))
        dependencies.record.text = DEFAULT_CONFIG
        awgService().start(Intent(app, AwgService::class.java))
        settle()
        val consent = checkNotNull(shadowOf(app).nextStartedActivity)
        ShadowVpnService.setPrepareResult(null)
        val first = awgService()
        first.start(consent.consented())
        first.network(NETWORK_ONE)
        waitUntil("connected") { first.state == TunnelState.CONNECTED }
        first.disconnect()
        waitUntil("disconnected") { first.state == TunnelState.DISCONNECTED }
        first.destroy()

        val again = awgService()
        again.start(consent.consented(), flags = Service.START_FLAG_REDELIVERY)
        again.network(NETWORK_ONE)
        settle()

        assertEquals(1, awg.starts.get())
        assertFalse(again.state in setOf(TunnelState.CONNECTING, TunnelState.CONNECTED))
    }

    @Test
    fun `an accepted consent delivered anew rather than by the system is not taken twice`() {
        ShadowVpnService.setPrepareResult(Intent("consent"))
        dependencies.record.text = DEFAULT_CONFIG
        awgService().start(Intent(app, AwgService::class.java))
        settle()
        val consent = checkNotNull(shadowOf(app).nextStartedActivity)
        ShadowVpnService.setPrepareResult(null)
        val first = awgService()
        first.start(consent.consented())
        first.network(NETWORK_ONE)
        waitUntil("connected") { first.state == TunnelState.CONNECTED }
        first.destroy()

        val again = awgService()
        again.start(consent.consented())
        again.network(NETWORK_ONE)
        settle()

        assertEquals(1, awg.starts.get())
        assertFalse(again.state in setOf(TunnelState.CONNECTING, TunnelState.CONNECTED))
    }

    @Test
    fun `a proxy session starts without the VPN consent`() {
        ShadowVpnService.setPrepareResult(Intent("consent"))
        val tunnel = awgService()

        tunnel.connectAndWait(proxyConfig())

        assertNull(shadowOf(app).nextStartedActivity)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a service that stopped itself ends the process when the stop hangs`() {
        val tunnel = awgService(bind = false, register = false)
        dependencies.record.text = """{"protocol":"xray"}"""
        tunnel.start(Intent(app, AwgService::class.java), startId = 7)
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
        assertEquals(7, shadowOf(tunnel.service).stopSelfResultId)

        advance(4_000L)
        assertFalse(tunnel.killed)
        advance(1_500L)
        assertTrue(tunnel.killed)
    }

    @Test
    fun `a bind after the service asked to stop cancels the insurance`() {
        val tunnel = awgService(bind = false, register = false)
        dependencies.record.text = """{"protocol":"xray"}"""
        tunnel.start(Intent(app, AwgService::class.java), startId = 3)
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)

        tunnel.service.onBind(Intent())
        advance(10_000L)

        assertFalse(tunnel.killed)
    }

    @Test
    fun `a service created while a destroyed one still tears down keeps the process past the old insurance`() {
        val first = awgService(bind = false, register = false)
        dependencies.record.text = """{"protocol":"xray"}"""
        first.start(Intent(app, AwgService::class.java), startId = 2)
        assertTrue(shadowOf(first.service).isStoppedBySelf)
        settle()
        val writes = dependencies.externalGate.entered.get()
        dependencies.externalGate.close()
        first.destroy()
        waitUntil("the last write held") { dependencies.externalGate.entered.get() > writes }

        awgService()
        advance(10_000L)
        dependencies.externalGate.open()

        assertFalse(first.killed)
    }

    @Test
    fun `the stop names the newest start, so a newer one keeps the service`() {
        val tunnel = awgService(bind = false, register = false)
        dependencies.record.text = """{"protocol":"xray"}"""
        tunnel.start(Intent(app, AwgService::class.java), startId = 4)
        assertEquals(4, shadowOf(tunnel.service).stopSelfResultId)

        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, DEFAULT_CONFIG), startId = 5)
        tunnel.network(NETWORK_ONE)
        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
        app.sendBroadcast(Intent(TunnelActions.DISCONNECT).setPackage(app.packageName))
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        settle()

        assertEquals(5, shadowOf(tunnel.service).stopSelfResultId)
    }

    /** A process in the background, which Android 12 refuses a started service. */
    private class StartsRefused(base: Context) : ContextWrapper(base) {
        override fun startService(service: Intent?): ComponentName? = throw IllegalStateException("Not allowed to start service")
    }

    /** Whether the stop left an interface held. */
    private fun stopByBroadcast(switching: Boolean): Boolean {
        val tunnel = awgService()
        val holding = Holding()
        var held = false
        tunnel.service.holdingForTest = { holding.also { held = true } }
        tunnel.connectAndWait()

        assertFalse(stopTunnelService(StartsRefused(app), ServiceOwner.AWG, switching))
        idle()

        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        return held && !holding.closed
    }

    @Test
    fun `a switching stop that only the broadcast carried keeps the interface held`() {
        assertTrue(stopByBroadcast(switching = true))
    }

    @Test
    fun `a plain stop that only the broadcast carried holds no interface`() {
        assertFalse(stopByBroadcast(switching = false))
    }

    @Test
    fun `a broadcast stop meant for another engine leaves the session up`() {
        val tunnel = awgService()
        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, DEFAULT_CONFIG))
        tunnel.network(NETWORK_ONE)
        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }

        app.sendBroadcast(
            Intent(TunnelActions.DISCONNECT).setPackage(app.packageName).putExtra(TunnelExtras.OWNER, ServiceOwner.XRAY.className)
        )
        settle()

        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `the old service gives the session up to the new one`() {
        val old = awgService()
        old.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, DEFAULT_CONFIG))
        old.network(NETWORK_ONE)
        waitUntil("connected") { old.state == TunnelState.CONNECTED && old.lastStatus() == TunnelState.CONNECTED }
        // Both services share this process here, each with its own writer: the old one's write must land first.
        waitUntil("the old session written") {
            runBlocking { TunnelStateFile.read() }.let { it.state == TunnelState.CONNECTED && it.family == TunnelFamily.AWG }
        }
        startedServices()
        val successor = xrayService()
        val session = old.statuses().last().getLong(ChannelKeys.SESSION_ID)

        successor.start(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"xray","description":"X"}""")
                .putExtra(TunnelExtras.HAND_OVER_FROM, AwgService::class.java.name)
                .putExtra(TunnelExtras.HAND_OVER_SESSION, session)
        )
        successor.network(NETWORK_ONE)
        waitUntil("the successor connected") { successor.lastStatus() == TunnelState.CONNECTED }
        val handedOver = startedServices().single { it.action == TunnelActions.HANDED_OVER }
        assertEquals(AwgService::class.java.name, handedOver.component?.className)
        assertEquals(session, handedOver.getLongExtra(TunnelExtras.HAND_OVER_SESSION, 0L))
        assertEquals(XrayService::class.java.name, handedOver.getStringExtra(TunnelExtras.HANDED_TO))
        val heard = old.received.size

        old.start(handedOver, startId = 2)
        waitUntil("the old session lowered") { old.state == TunnelState.DISCONNECTED }
        settle()

        // Only its record of the session it gave up, which the window keeps from a process it left.
        assertEquals(listOf(ServiceEvent.SESSION_CLOSED), old.received.drop(heard).map { it.event })
        val adopt = startedServices().single { it.action == TunnelActions.ADOPT_SESSIONS }
        assertEquals(XrayService::class.java.name, adopt.component?.className)
        val handed = JSONArray(checkNotNull(adopt.getStringExtra(TunnelExtras.SESSIONS)))
        assertEquals("handedOver", handed.getJSONObject(handed.length() - 1).getString("end"))
        assertFalse(shadowOf(old.service).isLastForegroundNotificationAttached)
        assertFalse(shadowOf(old.service).notificationShouldRemoved)
        val written = runBlocking { TunnelStateFile.read() }
        assertEquals(TunnelState.CONNECTED, written.state)
        assertEquals(TunnelFamily.XRAY, written.family)
    }

    @Test
    fun `a hand-over of an earlier session leaves the session up now`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val earlier = tunnel.statuses().last().getLong(ChannelKeys.SESSION_ID)
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connectAndWait()
        assertTrue(tunnel.statuses().last().getLong(ChannelKeys.SESSION_ID) != earlier)

        tunnel.start(
            Intent(app, AwgService::class.java).setAction(TunnelActions.HANDED_OVER).putExtra(TunnelExtras.HAND_OVER_SESSION, earlier),
            startId = 2
        )
        settle()

        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(1, awg.stops.get())
    }

    @Test
    fun `a stop pressed for an earlier session leaves the session up now`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val earlier = tunnel.statuses().last().getLong(ChannelKeys.SESSION_ID)
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connectAndWait()

        tunnel.start(
            Intent(app, AwgService::class.java).setAction(TunnelActions.STOP).putExtra(TunnelExtras.STOP_SESSION, earlier),
            startId = 2
        )
        settle()

        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(1, awg.stops.get())
    }

    @Test
    fun `a stop pressed for the session up now lowers it`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val session = tunnel.statuses().last().getLong(ChannelKeys.SESSION_ID)
        waitUntil("the session written") { runBlocking { TunnelStateFile.read() }.session == session }

        tunnel.start(
            Intent(app, AwgService::class.java).setAction(TunnelActions.STOP).putExtra(TunnelExtras.STOP_SESSION, session),
            startId = 2
        )
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
    }

    @Test
    fun `a session taken over keeps the clock it came up with`() {
        val successor = xrayService()
        advance(120_000L)
        val since = SystemClock.elapsedRealtime() - 60_000L

        successor.start(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"xray","description":"X"}""")
                .putExtra(TunnelExtras.HAND_OVER_FROM, AwgService::class.java.name)
                .putExtra(TunnelExtras.CONNECTED_SINCE, since)
        )
        successor.network(NETWORK_ONE)
        waitUntil("the successor connected") { successor.lastStatus() == TunnelState.CONNECTED }

        successor.send(ServiceAction.REQUEST_STATUS)
        val status = successor.events(ServiceEvent.STATUS).single()
        assertTrue(status.getLong(ChannelKeys.CONNECTED_FOR) >= 60_000L)
    }

    @Test
    fun `the new service tells the one holding the switch to let go once it is up`() {
        val successor = xrayService()
        startedServices()

        successor.start(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"xray","description":"X"}""")
                .putExtra(TunnelExtras.HELD_BY, AwgService::class.java.name)
        )
        successor.network(NETWORK_ONE)
        waitUntil("connected") { successor.lastStatus() == TunnelState.CONNECTED }

        val released = startedServices().single { it.action == TunnelActions.RELEASE_HOLD }
        assertEquals(AwgService::class.java.name, released.component?.className)
    }

    @Test
    fun `a start refused before the raise lets the switch go as well`() {
        val successor = xrayService()
        startedServices()

        successor.start(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"awg"}""")
                .putExtra(TunnelExtras.HELD_BY, AwgService::class.java.name)
        )

        assertEquals(listOf("invalid_config"), successor.errors())
        assertEquals(AwgService::class.java.name, startedServices().single { it.action == TunnelActions.RELEASE_HOLD }.component?.className)
    }

    @Test
    fun `a switch by a network's rule hears back in place of the release of its hold`() {
        val successor = xrayService()
        startedServices()

        successor.start(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"xray","description":"X"}""")
                .putExtra(TunnelExtras.HELD_BY, AwgService::class.java.name)
                .putExtra(TunnelExtras.SWITCHED_FROM, AwgService::class.java.name)
                .putExtra(TunnelExtras.SWITCH_ATTEMPT, 7L)
        )
        successor.network(NETWORK_ONE)
        waitUntil("connected") { successor.lastStatus() == TunnelState.CONNECTED }

        val told = startedServices()
        val answer = told.single { it.action == TunnelActions.SWITCH_ANSWERED }
        assertEquals(AwgService::class.java.name, answer.component?.className)
        assertEquals(7L, answer.getLongExtra(TunnelExtras.SWITCH_ATTEMPT, 0L))
        assertEquals(false, answer.getBooleanExtra(TunnelExtras.SWITCH_FAILED, true))
        assertTrue(told.none { it.action == TunnelActions.RELEASE_HOLD })
    }

    @Test
    fun `a switch by a network's rule hears of a refused start`() {
        val successor = xrayService()
        startedServices()

        successor.start(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"awg"}""")
                .putExtra(TunnelExtras.SWITCHED_FROM, AwgService::class.java.name)
                .putExtra(TunnelExtras.SWITCH_ATTEMPT, 7L)
        )

        val answer = startedServices().single { it.action == TunnelActions.SWITCH_ANSWERED }
        assertEquals(true, answer.getBooleanExtra(TunnelExtras.SWITCH_FAILED, false))
    }

    @Test
    fun `a switch delivered while the last session still stops hears back once, about its own session`() {
        val successor = xrayService()
        successor.connectAndWait("""{"protocol":"xray","description":"Before"}""")
        xray.stopGate.close()
        successor.disconnect()
        waitUntil("the engine stopping") { xray.stops.get() == 1 }
        startedServices()

        successor.start(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"xray","description":"X"}""")
                .putExtra(TunnelExtras.HELD_BY, AwgService::class.java.name)
                .putExtra(TunnelExtras.SWITCHED_FROM, AwgService::class.java.name)
                .putExtra(TunnelExtras.SWITCH_ATTEMPT, 7L)
        )
        xray.stopGate.open()
        successor.network(NETWORK_ONE)
        waitUntil("connected") { successor.lastStatus() == TunnelState.CONNECTED && xray.starts.get() == 2 }
        settle()

        val told = startedServices()
        val answer = told.single { it.action == TunnelActions.SWITCH_ANSWERED }
        assertEquals(7L, answer.getLongExtra(TunnelExtras.SWITCH_ATTEMPT, 0L))
        assertEquals(false, answer.getBooleanExtra(TunnelExtras.SWITCH_FAILED, true))
        assertTrue(told.none { it.action == TunnelActions.RELEASE_HOLD })
    }

    @Test
    fun `a hand-over delivered while the last session still stops is told once its session is up`() {
        val successor = xrayService()
        successor.connectAndWait("""{"protocol":"xray","description":"Before"}""")
        xray.stopGate.close()
        successor.disconnect()
        waitUntil("the engine stopping") { xray.stops.get() == 1 }
        startedServices()

        successor.start(
            Intent(app, XrayService::class.java)
                .putExtra(TunnelExtras.VPN_CONFIG, """{"protocol":"xray","description":"X"}""")
                .putExtra(TunnelExtras.HAND_OVER_FROM, AwgService::class.java.name)
                .putExtra(TunnelExtras.HAND_OVER_SESSION, 11L)
        )
        xray.stopGate.open()
        successor.network(NETWORK_ONE)
        waitUntil("connected") { successor.lastStatus() == TunnelState.CONNECTED && xray.starts.get() == 2 }

        val handedOver = startedServices().single { it.action == TunnelActions.HANDED_OVER }
        assertEquals(AwgService::class.java.name, handedOver.component?.className)
        assertEquals(11L, handedOver.getLongExtra(TunnelExtras.HAND_OVER_SESSION, 0L))
    }

    @Test
    fun `the location is fed while connected and follows a live change`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"A","locationOverride":{"latitude":1.5,"longitude":2.5}}""")
        assertEquals(listOf("start 1.5,2.5"), dependencies.locations.toList())

        tunnel.send(ServiceAction.RECONFIGURE, android.os.Bundle().apply {
            putInt(ChannelKeys.RECONFIGURE_REQUEST, 1)
            putString(ChannelKeys.RECONFIGURE_CONFIG, """{"protocol":"awg","description":"B","locationOverride":{"latitude":3.0,"longitude":4.0}}""")
        })
        waitUntil("taken") { tunnel.events(ServiceEvent.RECONFIGURED).isNotEmpty() }
        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        idle()

        assertEquals(listOf("start 1.5,2.5", "stop", "start 3.0,4.0", "stop"), dependencies.locations.toList())
    }

    @Test
    fun `a destroyed service lowers its session and lets its hold go`() {
        val tunnel = awgService()
        val holding = Holding()
        tunnel.service.holdingForTest = { holding }
        tunnel.connectAndWait()
        tunnel.disconnect(switching = true)
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        assertFalse(holding.closed)

        tunnel.destroy()

        assertTrue(holding.closed)
        waitUntil("the last state written") { runBlocking { TunnelStateFile.read() }.state == TunnelState.DISCONNECTED }
    }

    /** A directory where the state file should be: no read of it succeeds. */
    private fun redeliveredUnread(alwaysOn: Boolean): Harness<*> {
        app.dataStoreFile("vpnState").apply { deleteRecursively() }.mkdirs()
        val tunnel = awgService()
        tunnel.service.alwaysOnForTest = alwaysOn
        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.VPN_CONFIG, DEFAULT_CONFIG), Service.START_FLAG_REDELIVERY)
        tunnel.network(NETWORK_ONE)
        return tunnel
    }

    @Test
    fun `a start delivered again with no state to read leaves the tunnel down`() {
        val tunnel = redeliveredUnread(alwaysOn = false)
        tunnel.service.onUnbind(Intent())

        waitUntil("the service gone") {
            advance(200)
            shadowOf(tunnel.service).isStoppedBySelf
        }
        assertEquals(0, awg.starts.get())
    }

    @Test
    fun `a start delivered again under always-on comes back with no state to read`() {
        val tunnel = redeliveredUnread(alwaysOn = true)

        waitUntil("connected") {
            advance(200)
            tunnel.state == TunnelState.CONNECTED
        }
    }

    private fun trusting(name: String): String = JSONObject()
        .put("protocol", "awg").put("description", name).put("sessionServerId", name.lowercase())
        .put("trustedNetworks", JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))).toString()

    private val homeLink = linkProperties(gateway = "192.168.1.1")

    private fun Harness<*>.leaveHome() = network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", gateway = "10.0.0.1"))

    @Test
    fun `a start nobody pressed for keeps the tunnel down in a trusted network, whatever process it finds`() {
        dependencies.record.text = trusting("A")
        deviceOn(capabilities(), homeLink)
        val before = TunnelStateDocument(TunnelState.CONNECTED, serverName = "A", family = TunnelFamily.AWG, session = 42L, upWanted = true)
        for ((flags, file) in listOf(
            0 to before.copy(state = TunnelState.CONNECTING, session = 0L),
            Service.START_FLAG_REDELIVERY to before
        )) {
            stateFile { TunnelStateFile.write(file) }
            awg.starts.set(0)
            val tunnel = awgHarness()
            tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.BY_ITSELF, true), flags)
            tunnel.network(NETWORK_ONE, link = homeLink)
            settle()

            assertEquals(0, awg.starts.get())
            assertTrue(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE))
            lateinit var written: TunnelStateDocument
            stateFile { written = TunnelStateFile.read() }
            assertEquals(TunnelState.DISCONNECTED, written.state)
            assertEquals(TunnelFamily.AWG, written.family)
            assertEquals("a", written.serverId)
            assertEquals(true, written.upWanted)

            tunnel.leaveHome()
            waitUntil("the tunnel back in another network") { tunnel.lastStatus() == TunnelState.CONNECTED }
            assertEquals(1, awg.starts.get())
            tunnel.disconnect()
            waitUntil("down") { tunnel.lastStatus() == TunnelState.DISCONNECTED }
            tunnel.destroy()
        }
    }

    private fun stateFile(block: suspend () -> Unit) {
        val thread = kotlin.concurrent.thread { runBlocking { block() } }
        waitUntil("the state file") { !thread.isAlive }
    }

    @Test
    fun `a start nobody pressed for with no network yet is judged on the first one`() {
        dependencies.record.text = trusting("A")
        shadowOf(app.getSystemService(ConnectivityManager::class.java)).setActiveNetworkInfo(null)
        val tunnel = awgService()

        tunnel.start(Intent(app, AwgService::class.java).putExtra(TunnelExtras.BY_ITSELF, true))
        tunnel.network(NETWORK_ONE, link = homeLink)

        waitUntil("down by the rule") {
            tunnel.lastStatus() == TunnelState.DISCONNECTED && tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE)
        }
    }

    @Test
    fun `a start pressed for raises the tunnel in a trusted network`() {
        dependencies.record.text = trusting("A")
        deviceOn(capabilities(), homeLink)
        val tunnel = awgService()

        tunnel.start(Intent(app, AwgService::class.java))
        tunnel.network(NETWORK_ONE, link = homeLink)

        waitUntil("connected") { tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `leaving the trusted network raises the config delivered again, not the one an earlier start left`() {
        deviceOn(capabilities(), homeLink)
        for (kept in listOf(ConfigDocument(KeptConfig(trusting("A"), "a")), ConfigDocument.NONE)) {
            dependencies.record.document = kept
            awg.startNames.clear()
            val tunnel = awgService()
            tunnel.start(
                Intent(app, AwgService::class.java)
                    .putExtra(TunnelExtras.VPN_CONFIG, trusting("B"))
                    .putExtra(TunnelExtras.CONFIG_ORIGIN, "b"),
                Service.START_FLAG_REDELIVERY
            )
            tunnel.network(NETWORK_ONE, link = homeLink)
            settle()

            tunnel.leaveHome()

            waitUntil("the tunnel back in another network") { tunnel.state == TunnelState.CONNECTED }
            assertEquals(listOf("B"), awg.startNames.toList())
            assertEquals("b", dependencies.record.document.accepted.origin)
        }
    }
}
