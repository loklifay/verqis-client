package io.verqis.client.service

import android.Manifest
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import io.verqis.client.Ikev2Service
import io.verqis.client.protocol.HopBand
import io.verqis.client.protocol.TunnelState
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import kotlinx.coroutines.runBlocking
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

private const val HOUR_MILLIS = 60 * 60 * 1000L

@RunWith(RobolectricTestRunner::class)
internal class TunnelServicePauseTest : ServiceTest() {

    private fun Harness<*>.pause(untilWall: Long = System.currentTimeMillis() + HOUR_MILLIS) =
        send(ServiceAction.PAUSE, Bundle().apply { putLong(ChannelKeys.PAUSED_UNTIL, untilWall) })

    private fun Harness<*>.endPause() {
        send(ServiceAction.RESUME)
        settle()
    }

    private fun pausedSession(): Harness<*> {
        val tunnel = awgService()
        tunnel.connectAndWait()
        tunnel.pause()
        waitUntil("the pause lowering the session") { tunnel.state == TunnelState.DISCONNECTED }
        return tunnel
    }

    private fun Harness<*>.forgetServers(vararg serverIds: String) {
        send(ServiceAction.FORGET_SERVERS, Bundle().apply { putStringArrayList(ChannelKeys.SERVER_IDS, arrayListOf(*serverIds)) })
        settle()
    }

    @Test
    fun `a pause on a deleted server ends without coming back`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"Gone","sessionServerId":"gone"}""")
        tunnel.pause()
        waitUntil("the pause lowering the session") { tunnel.state == TunnelState.DISCONNECTED }

        tunnel.forgetServers("gone")
        tunnel.endPause()

        assertEquals(0L, tunnel.statuses().last().getLong(ChannelKeys.PAUSE_LEFT))
        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
        waitUntil("the record forgotten") { dependencies.record.text.isEmpty() }
        waitUntil("the state forgotten") { runBlocking { TunnelStateFile.read() }.let { it.family == null && it.upWanted == false } }
        val found = runBlocking { TunnelStateFile.read() }
        assertNull(found.serverName)
        assertNull(found.serverId)
        assertTrue(found.servers.isEmpty())

        tunnel.connectAndWait("""{"protocol":"awg","description":"New","sessionServerId":"new"}""")
        waitUntil("the new session written") { runBlocking { TunnelStateFile.read() }.serverId == "new" }
    }

    private fun Harness<*>.hideServerName(hidden: Boolean) {
        send(ServiceAction.HIDE_SERVER_NAME, Bundle().apply { putBoolean(ChannelKeys.SERVER_NAME_HIDDEN, hidden) })
        settle()
    }

    @Test
    fun `the streamer mode switched in a pause hides the server in the notification`() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val tunnel = pausedSession()
        waitUntil("the notification") { tunnel.service.postedNotificationTexts?.subText != null }

        tunnel.hideServerName(true)
        assertNull(tunnel.service.postedNotificationTexts?.subText)

        tunnel.hideServerName(false)
        assertNotNull(tunnel.service.postedNotificationTexts?.subText)
    }

    @Test
    fun `the streamer mode reaches the file and the record past a service that holds another choice`() {
        val last = TunnelStateDocument(serverName = "Server", family = TunnelFamily.XRAY, session = 7L, serverId = "a", anonymous = true)
        runBlocking { TunnelStateFile.write(last) }
        val written = runBlocking { TunnelStateFile.read() }
        val tunnel = awgService()
        dependencies.record.text = """{"protocol":"xray","anonymousNotification":true}"""

        tunnel.hideServerName(false)
        waitUntil("the name shown") { !runBlocking { TunnelStateFile.read() }.anonymous }
        waitUntil("the record") { dependencies.record.text == """{"protocol":"xray","anonymousNotification":false}""" }
        assertEquals(written.copy(anonymous = false), runBlocking { TunnelStateFile.read() })

        tunnel.hideServerName(true)
        waitUntil("the name hidden") { runBlocking { TunnelStateFile.read() }.anonymous }
        waitUntil("the record again") { dependencies.record.text == """{"protocol":"xray","anonymousNotification":true}""" }
        assertEquals(written, runBlocking { TunnelStateFile.read() })
    }

    @Test
    fun `with notifications allowed a pause ends in the session it held`() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val tunnel = pausedSession()

        tunnel.send(ServiceAction.RESUME)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected again") { tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `the streamer mode switched in a pause holds for every config the session comes back from`() {
        val tunnel = awgService()
        tunnel.connectAndWait(
            """{"protocol":"awg","description":"Server","sessionServerId":"a","anonymousNotification":false,""" +
                """"networkBase":{"sessionServerId":"a","config":""" +
                """"{\"protocol\":\"awg\",\"sessionServerId\":\"a\",\"anonymousNotification\":false}"},""" +
                """"serverCircle":[{"config":{"protocol":"awg","sessionServerId":"b","anonymousNotification":false}}]}"""
        )
        tunnel.pause()
        waitUntil("the pause lowering the session") { tunnel.state == TunnelState.DISCONNECTED }

        tunnel.hideServerName(true)
        waitUntil("the file") { runBlocking { TunnelStateFile.read() }.anonymous }
        waitUntil("the record") { !dependencies.record.text.contains("false") }

        tunnel.send(ServiceAction.RESUME)
        tunnel.network(NETWORK_ONE)
        waitUntil("connected again") { tunnel.state == TunnelState.CONNECTED }
        waitUntil("the file of the session") { runBlocking { TunnelStateFile.read() }.state == TunnelState.CONNECTED }
        assertTrue(runBlocking { TunnelStateFile.read() }.anonymous)

        tunnel.hideServerName(false)
        waitUntil("the name back") { !runBlocking { TunnelStateFile.read() }.anonymous }
    }

    @Test
    fun `the way back pressed twice raises the paused session once`() {
        val tunnel = pausedSession()

        repeat(2) { app.sendBroadcast(Intent(TunnelActions.RESUME).setPackage(app.packageName)) }
        tunnel.network(NETWORK_ONE)
        waitUntil("connected again") { tunnel.state == TunnelState.CONNECTED }
        app.sendBroadcast(Intent(TunnelActions.RESUME).setPackage(app.packageName))
        settle()

        assertEquals(2, awg.starts.get())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
    }

    @Test
    fun `a pause on another server still comes back`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"Kept","sessionServerId":"kept"}""")
        tunnel.pause()
        waitUntil("the pause lowering the session") { tunnel.state == TunnelState.DISCONNECTED }

        tunnel.forgetServers("gone")
        tunnel.send(ServiceAction.RESUME)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected again") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(2, awg.starts.get())
    }

    /** Paused on [serverId] while the record does not open, and told the server "gone" is deleted. */
    private fun deletedUnderShutRecord(serverId: String): Harness<*> {
        val tunnel = awgService()
        tunnel.connectAndWait(JSONObject(DEFAULT_CONFIG).put("sessionServerId", serverId).toString())
        tunnel.pause()
        waitUntil("the pause lowering the session") { tunnel.state == TunnelState.DISCONNECTED }
        settle()
        dependencies.record.unreadable = true
        tunnel.forgetServers("gone")
        return tunnel
    }

    @Test
    fun `a return whose record opens again does not raise the server deleted meanwhile`() {
        val tunnel = deletedUnderShutRecord("gone")
        tunnel.endPause()

        dependencies.record.unreadable = false
        advance(5_000L)
        tunnel.network(NETWORK_ONE)
        settle()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
        waitUntil("the record forgotten") { dependencies.record.text.isEmpty() }
    }

    @Test
    fun `a pause ended as the record opens forgets the deleted server without an error`() {
        val tunnel = deletedUnderShutRecord("gone")
        dependencies.record.unreadable = false

        tunnel.endPause()

        assertEquals(1, awg.starts.get())
        assertEquals(emptyList<String>(), tunnel.errors())
        waitUntil("the record forgotten") { dependencies.record.text.isEmpty() }
    }

    @Test
    fun `a deleted server is forgotten once the record opens, with the window gone`() {
        val tunnel = awgService()
        dependencies.record.text = JSONObject(DEFAULT_CONFIG).put("sessionServerId", "gone").toString()
        dependencies.record.unreadable = true
        tunnel.forgetServers("gone")
        tunnel.service.onUnbind(Intent())
        idle()
        assertFalse("the deletion owed keeps the service", shadowOf(tunnel.service).isStoppedBySelf)
        dependencies.record.unreadable = false

        advance(5_000L)

        waitUntil("the record forgotten") { dependencies.record.text.isEmpty() }
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
    }

    @Test
    fun `a return to another server comes back once the record opens`() {
        val tunnel = deletedUnderShutRecord("kept")
        tunnel.endPause()

        dependencies.record.unreadable = false
        advance(5_000L)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected again") { tunnel.state == TunnelState.CONNECTED }
        assertEquals("kept", JSONObject(dependencies.record.text).optString("sessionServerId"))
    }

    @Test
    fun `a session up on a deleted server keeps its record`() {
        val tunnel = awgService()
        tunnel.connectAndWait("""{"protocol":"awg","description":"Gone","sessionServerId":"gone"}""")

        tunnel.forgetServers("gone")

        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals("gone", JSONObject(dependencies.record.text).optString("sessionServerId"))
    }

    @Test
    fun `a stop during a pause cancels the promise to come back`() {
        val tunnel = pausedSession()

        tunnel.disconnect()
        tunnel.endPause()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a stop from outside during a pause cancels the promise`() {
        val tunnel = pausedSession()

        app.sendBroadcast(Intent(TunnelActions.DISCONNECT).setPackage(app.packageName))
        idle()
        tunnel.endPause()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a return from a pause that failed is tried again`() {
        val tunnel = pausedSession()
        awg.startFailure = java.net.UnknownHostException("No resolver answers yet")

        tunnel.send(ServiceAction.RESUME)
        waitUntil("the return failed") { awg.starts.get() == 2 && tunnel.state == TunnelState.DISCONNECTED }
        awg.startFailure = null
        advance(5_000L)

        waitUntil("the tunnel back") { awg.starts.get() == 3 && tunnel.state == TunnelState.CONNECTED }
    }

    /** The record stays shut through the stop, so the start deferred behind it is refused as well. */
    private fun returnDuringStopFindsRecordShut(): Harness<*> {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()
        tunnel.pause()
        waitUntil("the engine stopping") { awg.stopGate.entered.get() == 1 }
        settle()
        dependencies.record.unreadable = true

        tunnel.send(ServiceAction.RESUME)
        awg.stopGate.open()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        settle()
        assertEquals(1, awg.starts.get())
        dependencies.record.unreadable = false
        return tunnel
    }

    @Test
    fun `a return asked during the stop that found the record shut is tried again`() {
        val tunnel = returnDuringStopFindsRecordShut()

        advance(5_000L)
        tunnel.network(NETWORK_ONE)

        waitUntil("the tunnel back") { awg.starts.get() == 2 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a stop by hand ends the return asked during the stop`() {
        val tunnel = returnDuringStopFindsRecordShut()

        tunnel.disconnect()
        advance(120_000L)
        settle()

        assertEquals(TunnelState.DISCONNECTED, tunnel.state)
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `an ignored start is not the one the pause comes back to`() {
        val tunnel = awgService()
        tunnel.connectAndWait()

        tunnel.connect("""{"protocol":"awg","description":"Ignored"}""")
        assertEquals(1, awg.starts.get())
        tunnel.pause()
        waitUntil("paused") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.send(ServiceAction.RESUME)
        tunnel.network(NETWORK_ONE)

        waitUntil("connected again") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(2, awg.starts.get())
        assertEquals("Test", awg.startNames.last())
    }

    @Test
    fun `a pause under always-on is refused`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        tunnel.service.alwaysOnForTest = true

        tunnel.pause()
        settle()

        assertEquals(listOf("pause_unavailable"), tunnel.errors())
        assertEquals(TunnelState.CONNECTED, tunnel.state)
        waitUntil("no pause offered by the widget") { runBlocking { TunnelStateFile.read() }.alwaysOn == true }
    }

    @Test
    fun `a pause in the past does nothing`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val before = tunnel.received.size

        tunnel.pause(System.currentTimeMillis())
        settle()

        assertEquals(TunnelState.CONNECTED, tunnel.state)
        assertEquals(before, tunnel.received.size)
    }

    @Test
    fun `the status of a pause comes before the disconnect`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        awg.stopGate.close()
        val until = System.currentTimeMillis() + HOUR_MILLIS
        val before = tunnel.statuses().size

        tunnel.pause(until)
        waitUntil("disconnecting") { tunnel.statuses().any { TunnelState.of(it) == TunnelState.DISCONNECTING } }
        awg.stopGate.open()
        waitUntil("disconnected") { tunnel.statuses().any { TunnelState.of(it) == TunnelState.DISCONNECTED } }

        val after = tunnel.statuses().drop(before)
        assertEquals(
            listOf(TunnelState.CONNECTED, TunnelState.DISCONNECTING, TunnelState.DISCONNECTED),
            after.map { TunnelState.of(it) }
        )
        after.forEach { assertTrue(it.getLong(ChannelKeys.PAUSE_LEFT) in 1..HOUR_MILLIS) }
        tunnel.service.onUnbind(Intent())
        idle()
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)
    }

    @Test
    fun `the pause sets an inexact alarm that comes back once the time is up`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        val deadline = SystemClock.elapsedRealtime() + 15 * 60_000L
        tunnel.pause(System.currentTimeMillis() + 15 * 60_000L)
        waitUntil("paused") { tunnel.state == TunnelState.DISCONNECTED }

        val alarms = shadowOf(app.getSystemService(AlarmManager::class.java))
        val alarm = checkNotNull(alarms.peekNextScheduledAlarm())
        assertEquals(AlarmManager.ELAPSED_REALTIME_WAKEUP, alarm.getType())
        assertTrue(alarm.isAllowWhileIdle)
        assertTrue("the alarm is at ${alarm.getTriggerAtMs()}, not $deadline", kotlin.math.abs(alarm.getTriggerAtMs() - deadline) <= 10L)
        val pauseOver = Intent(TunnelActions.PAUSE_OVER).setPackage(app.packageName)
        val flags = PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        assertNotNull("the alarm broadcasts the end of the pause", PendingIntent.getBroadcast(app, 0, pauseOver, flags))

        app.sendBroadcast(Intent(TunnelActions.PAUSE_OVER).setPackage(app.packageName))
        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_ON))
        settle()
        assertEquals("nothing comes back before the time", 1, awg.starts.get())

        advance(15 * 60_000L)
        tunnel.network(NETWORK_ONE)
        waitUntil("the session back") { tunnel.state == TunnelState.CONNECTED }
        assertEquals(2, awg.starts.get())
        assertEquals("Test", awg.startNames.last())
    }

    @Test
    fun `the status tells what is left by the clock the timer runs on`() {
        val tunnel = awgService()
        tunnel.connectAndWait()
        tunnel.pause(System.currentTimeMillis() + 15 * 60_000L)
        waitUntil("paused") { tunnel.state == TunnelState.DISCONNECTED }

        advance(5 * 60_000L)
        tunnel.send(ServiceAction.REQUEST_STATUS)

        val left = tunnel.events(ServiceEvent.STATUS).last().getLong(ChannelKeys.PAUSE_LEFT)
        assertTrue("$left ms left, not ten minutes", kotlin.math.abs(left - 10 * 60_000L) <= 10L)
    }

    @Test
    fun `the paused notification counts the minutes left`() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val tunnel = awgService()
        tunnel.connectAndWait()

        tunnel.pause(System.currentTimeMillis() + 125_000L)
        waitUntil("paused") { tunnel.state == TunnelState.DISCONNECTED }
        val paused = tunnel.service.postedNotificationTexts
        assertEquals("Paused", paused?.title)
        assertEquals("3 minutes left", paused?.text)
        assertEquals(listOf(NotificationAction.RESUME), paused?.actions)

        advance(5_000L)
        assertEquals("2 minutes left", tunnel.service.postedNotificationTexts?.text)
        advance(60_000L)
        assertEquals("1 minute left", tunnel.service.postedNotificationTexts?.text)
        advance(1_000L)
        assertEquals("the notification waits for the next minute", "1 minute left", tunnel.service.postedNotificationTexts?.text)
    }

    @Test
    fun `a revoke during a pause ends it as a stop by the person`() {
        val tunnel = pausedSession()
        tunnel.service.onUnbind(Intent())
        idle()
        assertFalse(shadowOf(tunnel.service).isStoppedBySelf)

        tunnel.service.onRevoke()
        idle()
        tunnel.endPause()
        tunnel.send(ServiceAction.REQUEST_STATUS)

        val last = tunnel.events(ServiceEvent.STATUS).last()
        assertEquals(TunnelState.DISCONNECTED, TunnelState.of(last))
        assertTrue(last.getBoolean(ChannelKeys.STOP_ASKED))
        assertEquals(0L, last.getLong(ChannelKeys.PAUSE_LEFT))
        assertEquals(1, awg.starts.get())
        assertTrue(shadowOf(tunnel.service).isStoppedBySelf)
    }

    @Test
    fun `the widget pauses a session the system holds and brings it back`() {
        val ikev2 = Engines.ikev2
        val tunnel = keep(Harness(Ikev2Service::class.java))
        tunnel.connectAndWait("""{"protocol":"ikev2","description":"Profile"}""")

        app.sendBroadcast(
            Intent(TunnelActions.PAUSE).setPackage(app.packageName)
                .putExtra(TunnelExtras.PAUSED_UNTIL, System.currentTimeMillis() + HOUR_MILLIS)
        )
        idle()
        waitUntil("the pause lowering the session") { ikev2.stops.get() == 1 && tunnel.state == TunnelState.DISCONNECTED }

        app.sendBroadcast(Intent(TunnelActions.RESUME).setPackage(app.packageName))
        idle()
        waitUntil("the tunnel back") { ikev2.starts.get() == 2 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `the widget pauses a raised session, the file says until when, and a second press brings it back`() {
        val tunnel = awgService()
        tunnel.connectAndWait()

        app.sendBroadcast(
            Intent(TunnelActions.PAUSE).setPackage(app.packageName)
                .putExtra(TunnelExtras.PAUSED_UNTIL, System.currentTimeMillis() + HOUR_MILLIS)
        )
        idle()

        waitUntil("the pause lowering the session") { tunnel.state == TunnelState.DISCONNECTED }
        waitUntil("the file") { runBlocking { TunnelStateFile.read() }.pausedUntil > SystemClock.elapsedRealtime() }

        app.sendBroadcast(Intent(TunnelActions.RESUME).setPackage(app.packageName))
        idle()

        waitUntil("the tunnel back") { awg.starts.get() == 2 && tunnel.state == TunnelState.CONNECTED }
        waitUntil("the file") { runBlocking { TunnelStateFile.read() }.pausedUntil == 0L }
    }

    private val hopping = HopBand(40_000, 40_100, 30, 60, 5)

    private fun hoppingConfig(id: String = "a"): JSONObject =
        JSONObject().put("protocol", "awg").put("description", id.uppercase()).put("sessionServerId", id)
            .put(HopBand.CONFIG_KEY, hopping.toJson())

    private fun Harness<*>.hop(band: HopBand) =
        send(ServiceAction.PORT_HOPPING, Bundle().apply { putIntArray(ChannelKeys.PORT_HOPPING, band.packed()) })

    private fun Harness<*>.hoppingAfterPause(): String? {
        pause()
        waitUntil("the pause lowering the session") { state == TunnelState.DISCONNECTED }
        endPause()
        waitUntil("back") { awg.starts.get() == 2 }
        return awg.startConfigs.last().optJSONObject(HopBand.CONFIG_KEY)?.toString()
    }

    @Test
    fun `hopping switched off in a session stays off after a pause`() {
        val tunnel = awgService()
        tunnel.connectAndWait(hoppingConfig().toString())

        tunnel.hop(HopBand.NONE)

        assertNull(tunnel.hoppingAfterPause())
    }

    @Test
    fun `a new period of hopping goes with the session after a pause`() {
        val tunnel = awgService()
        tunnel.connectAndWait(hoppingConfig().toString())
        val slower = hopping.copy(minPeriod = 300, maxPeriod = 600)

        tunnel.hop(slower)

        assertEquals(slower.toJson().toString(), tunnel.hoppingAfterPause())
    }

    @Test
    fun `hopping switched off while a live change is taken stays off`() {
        val tunnel = awgService()
        tunnel.connectAndWait(hoppingConfig().toString())
        awg.applyGate.close()
        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putString(ChannelKeys.RECONFIGURE_CONFIG, hoppingConfig().put("description", "Edited").toString())
        })
        waitUntil("the change at the engine") { awg.applyGate.entered.get() == 1 }

        tunnel.hop(HopBand.NONE)
        waitUntil("the band at the engine") { "setHopBand(0-0)" in awg.calls }
        awg.calls.clear()
        awg.applyGate.open()

        waitUntil("the change taken") { tunnel.statuses().last().getString(ChannelKeys.SESSION_NAME) == "Edited" }
        waitUntil("the band told over the one of the change") { "setHopBand(0-0)" in awg.calls }
        assertNull(tunnel.hoppingAfterPause())
    }

    @Test
    fun `hopping switched off is off in the base the rules of networks return to`() {
        val rules = JSONArray().put(JSONObject().put("transport", "cellular").put("config", hoppingConfig("b")))
        val tunnel = awgService()
        tunnel.connectAndWait(hoppingConfig().put("networkServers", rules).toString())

        tunnel.hop(HopBand.NONE)

        waitUntil("the record") { JSONObject(dependencies.record.text).has("networkBase") }
        val base = JSONObject(JSONObject(dependencies.record.text).getJSONObject("networkBase").getString("config"))
        assertFalse(base.has(HopBand.CONFIG_KEY))
        assertEquals("a", base.getString("sessionServerId"))
    }

    private fun dualPathConfig(mode: String): JSONObject =
        JSONObject().put("protocol", "awg").put("description", "A").put("sessionServerId", "a").put("dualPath", mode)

    private fun Harness<*>.dualPath(mode: String) =
        send(ServiceAction.DUAL_PATH, Bundle().apply { putString(ChannelKeys.DUAL_PATH, mode) })

    @Test
    fun `the use of the second link chosen in a session goes with it after a pause`() {
        val rules = JSONArray().put(JSONObject().put("transport", "cellular").put("config", dualPathConfig("handover").put("sessionServerId", "b")))
        val tunnel = awgService()
        tunnel.connectAndWait(dualPathConfig("handover").put("networkServers", rules).toString())

        tunnel.dualPath("always")
        tunnel.pause()
        waitUntil("the pause lowering the session") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.endPause()

        waitUntil("back") { awg.starts.get() == 2 }
        assertEquals("always", awg.startConfigs.last().getString("dualPath"))
        val base = awg.startConfigs.last().getJSONObject("networkBase").getString("config")
        assertEquals("always", JSONObject(base).getString("dualPath"))
    }

    @Test
    fun `the use of the second link chosen while a live change is taken outlives the one it carried`() {
        val tunnel = awgService()
        tunnel.connectAndWait(dualPathConfig("handover").toString())
        awg.applyGate.close()
        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putString(ChannelKeys.RECONFIGURE_CONFIG, dualPathConfig("handover").put("description", "Edited").toString())
        })
        waitUntil("the change at the engine") { awg.applyGate.entered.get() == 1 }

        tunnel.dualPath("always")
        awg.applyGate.open()

        waitUntil("the record of the change") { JSONObject(dependencies.record.text).getString("description") == "Edited" }
        settle()
        assertEquals("always", JSONObject(dependencies.record.text).getString("dualPath"))
    }

    private val home = linkProperties(gateway = "192.168.1.1")
    private val trustingHome = JSONObject(DEFAULT_CONFIG)
        .put("trustedNetworks", JSONArray().put(fingerprintEntry(wifiFingerprint(gateway = "192.168.1.1")))).toString()

    private fun Harness<*>.pausedOn(link: android.net.LinkProperties) {
        connectAndWait(trustingHome, link = link)
        pause()
        waitUntil("the pause lowering the session") { lastStatus() == TunnelState.DISCONNECTED }
    }

    private fun Harness<*>.timeIsUp() {
        advance(HOUR_MILLIS + 1_000L)
        settle()
    }

    @Test
    fun `a pause that ends after coming to a trusted network leaves the tunnel to the rule`() {
        val tunnel = awgService()
        tunnel.pausedOn(linkProperties(address = "10.0.0.5/24", gateway = "10.0.0.1"))
        deviceOn(capabilities(), home)

        tunnel.timeIsUp()

        assertEquals(1, awg.starts.get())
        assertTrue(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE))
        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", gateway = "10.0.0.1"))
        waitUntil("back in another network") { awg.starts.get() == 2 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a pause of a session raised by hand in a trusted network brings it back there, tries after a failure included`() {
        val tunnel = awgService()
        tunnel.pausedOn(home)
        deviceOn(capabilities(), home)
        awg.startFailure = java.net.UnknownHostException("No resolver answers yet")

        tunnel.timeIsUp()
        waitUntil("the return failed") { awg.starts.get() == 2 && tunnel.lastStatus() == TunnelState.DISCONNECTED }
        awg.startFailure = null
        advance(5_000L)

        waitUntil("the tunnel back") { awg.starts.get() == 3 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a trusted network left during the pause is under the rule again once back`() {
        val tunnel = awgService()
        tunnel.pausedOn(home)

        tunnel.network(NETWORK_TWO, link = linkProperties(address = "10.0.0.5/24", gateway = "10.0.0.1"))
        tunnel.network(NETWORK_THREE, link = home)
        deviceOn(capabilities(), home)
        tunnel.timeIsUp()

        assertEquals(1, awg.starts.get())
        assertTrue(tunnel.statuses().last().getBoolean(ChannelKeys.DOWN_BY_RULE))
    }

    @Test
    fun `a return asked by hand raises the tunnel in a trusted network`() {
        val tunnel = awgService()
        tunnel.pausedOn(linkProperties(address = "10.0.0.5/24", gateway = "10.0.0.1"))
        deviceOn(capabilities(), home)

        tunnel.send(ServiceAction.RESUME)
        tunnel.network(NETWORK_TWO, link = home)

        waitUntil("the tunnel back") { awg.starts.get() == 2 && tunnel.state == TunnelState.CONNECTED }
    }

    @Test
    fun `a learned name forgotten in a session or a pause does not come back with it`() {
        fun named(vararg names: String) = JSONArray(names.map { JSONObject().put("name", it) })
        val config = JSONObject(DEFAULT_CONFIG).put("dpiAutoList", named("a.example", "b.example", "c.example"))
            .put("dpiNetworkRungs", JSONArray().put(JSONObject().put("transport", "wifi").put("names", named("a.example", "b.example"))))
        val tunnel = awgService()
        fun forget(name: String) =
            tunnel.send(ServiceAction.FORGET_AUTO_BYPASS, Bundle().apply { putString(ChannelKeys.AUTO_BYPASS_NAME, name) })
        tunnel.connectAndWait(config.toString())

        forget("a.example")
        tunnel.pause()
        waitUntil("the pause lowering the session") { tunnel.state == TunnelState.DISCONNECTED }
        forget("b.example")
        tunnel.endPause()
        waitUntil("back") { awg.starts.get() == 2 }

        val back = awg.startConfigs.last()
        assertEquals(named("c.example").toString(), back.getJSONArray("dpiAutoList").toString())
        assertEquals("[]", back.getJSONArray("dpiNetworkRungs").getJSONObject(0).getJSONArray("names").toString())
    }
}
