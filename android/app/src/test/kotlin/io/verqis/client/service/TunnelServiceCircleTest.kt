package io.verqis.client.service

import android.Manifest
import android.content.Intent
import android.os.Bundle
import io.verqis.client.XrayService
import io.verqis.client.protocol.LiveAnswer
import io.verqis.client.protocol.TunnelState
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import kotlinx.coroutines.runBlocking
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
internal class TunnelServiceCircleTest : ServiceTest() {

    @Before
    fun allowNotifications() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
    }

    /** As the window builds every config of the circle: with the same parts as the session's own. */
    private fun server(id: String): JSONObject =
        JSONObject().put("protocol", "awg").put("description", id.uppercase()).put("sessionServerId", id)
            .put("notificationParts", JSONObject().put("speed", false).put("nextServer", true))

    private fun circleOf(vararg ids: String): JSONArray =
        JSONArray().apply { ids.forEach { put(JSONObject().put("config", server(it))) } }

    private fun circled(circle: JSONArray, parts: JSONObject = JSONObject().put("speed", false).put("nextServer", true)): String =
        server("a").put("notificationParts", parts).put("serverCircle", circle).toString()

    private fun Harness<*>.up(config: String) {
        connect(config)
        waitUntil("connected") { state == TunnelState.CONNECTED && lastStatus() == TunnelState.CONNECTED }
    }

    private fun Harness<*>.serverId(): String? = statuses().last().getString(ChannelKeys.SESSION_SERVER_ID)

    private fun switchStart(): Intent =
        generateSequence { shadowOf(app).nextStartedService }.toList().single { it.hasExtra(TunnelExtras.SWITCH_ATTEMPT) }

    private fun pressNextServer() {
        app.sendBroadcast(Intent(TunnelActions.NEXT_SERVER).setPackage(app.packageName))
        idle()
    }

    @Test
    fun `the stop after a server is the next one round the circle, and the first for a server outside it`() {
        val circle = checkNotNull(ServerCircle.of(circleOf("b", "c", "a")))

        assertEquals("b", circle.after("a")?.serverId)
        assertEquals("a", circle.after("c")?.serverId)
        assertEquals("b", circle.after("x")?.serverId)
        assertNull(checkNotNull(ServerCircle.of(circleOf("a"))).after("a"))
        assertNull(ServerCircle.of(JSONArray().put(JSONObject().put("config", JSONObject().put("protocol", "awg")))))
    }

    @Test
    fun `a server is raised from a copy of its own entry, past an entry skipped and one listed twice`() {
        val nameless = JSONObject().put("config", JSONObject().put("protocol", "awg"))
        val entries = JSONArray().put(nameless).put(JSONObject().put("config", server("b")))
            .put(JSONObject().put("config", server("c"))).put(JSONObject().put("config", server("b").put("description", "Second")))
        val given = entries.toString()
        val circle = checkNotNull(ServerCircle.of(entries))

        val raised = circle.raise(checkNotNull(circle.stop("b")), null)
        assertEquals("B", raised.getString("description"))
        raised.getJSONObject("notificationParts").put("speed", true)
        raised.put("sessionServerId", "changed")

        assertEquals(given, entries.toString())
        assertEquals("b", circle.raise(checkNotNull(circle.stop("b")), null).getString("sessionServerId"))
        assertEquals("C", circle.raise(checkNotNull(circle.after("b")), null).getString("description"))
    }

    @Test
    fun `a base carries neither rules nor the address that answered, of a config and of its text alike`() {
        val text = """{"protocol":"awg","networkServers":[{"transport":"wifi"}],"mtu":1.0,"hostName":"a/b","answeringAddress":"198.51.100.8",""" +
            """"networkBase":{"config":"{}"},"dns1":null,"serverCircle":[]}"""
        val config = JSONObject(text)
        val alone = """{"protocol":"awg","mtu":1,"hostName":"a\/b","dns1":null,"serverCircle":[]}"""

        assertEquals(alone, networkBaseOf(text))
        assertEquals(alone, networkBaseOf(config))
        assertEquals(JSONObject(text).toString(), config.toString())
        assertEquals("{broken", networkBaseOf("{broken"))
    }

    @Test
    fun `the notification's change of server takes the next server live and carries the circle on`() {
        val tunnel = awgService()
        awg.restartFails = false
        val circle = circleOf("b", "a")
        tunnel.up(circled(circle))
        waitUntil("the button") { tunnel.service.postedNotificationTexts?.actions?.contains(NotificationAction.NEXT_SERVER) == true }

        pressNextServer()

        waitUntil("the next server") { tunnel.serverId() == "b" }
        assertEquals(1, awg.applies.get())
        waitUntil("the record") { JSONObject(dependencies.record.text).optString("sessionServerId") == "b" }
        assertEquals(circle.toString(), JSONObject(dependencies.record.text).getJSONArray("serverCircle").toString())

        pressNextServer()

        waitUntil("round to the first") { tunnel.serverId() == "a" }
        assertEquals(1, awg.starts.get())
    }

    @Test
    fun `a server changed by hand is where the rules of networks return to`() {
        val tunnel = awgService()
        awg.restartFails = false
        val rules = JSONArray().put(JSONObject().put("transport", "wifi").put("config", server("w")))
        tunnel.up(JSONObject(circled(circleOf("b", "a"))).put("networkServers", rules).toString())

        pressNextServer()

        waitUntil("the record") { JSONObject(dependencies.record.text).optString("sessionServerId") == "b" }
        val last = JSONObject(dependencies.record.text)
        assertEquals(rules.toString(), last.getJSONArray("networkServers").toString())
        assertEquals("b", last.getJSONObject("networkBase").getString("sessionServerId"))
    }

    @Test
    fun `a next server run by another process is handed over to it as a choice by hand`() {
        val tunnel = awgService()
        val xray = server("x").put("protocol", "xray")
        tunnel.up(circled(JSONArray().put(JSONObject().put("config", xray)).put(JSONObject().put("config", server("a")))))
        shadowOf(app).clearStartedServices()

        pressNextServer()
        waitUntil("the session lowered") { tunnel.state == TunnelState.DISCONNECTED }

        val started = switchStart()
        assertEquals(XrayService::class.java.name, started.component?.className)
        assertTrue(started.getBooleanExtra(TunnelExtras.BY_HAND, false))
        val handed = JSONObject(checkNotNull(dependencies.handoff.read(checkNotNull(started.getStringExtra(ChannelKeys.CONFIG_NAME)))))
        assertEquals("x", handed.getString("sessionServerId"))
        assertEquals(2, handed.getJSONArray("serverCircle").length())
        val sessions = JSONArray(checkNotNull(started.getStringExtra(TunnelExtras.SESSIONS)))
        assertEquals("switched", sessions.getJSONObject(sessions.length() - 1).getString("end"))
    }

    @Test
    fun `a circle given under the session replaces the one it was raised with`() {
        val tunnel = awgService()
        tunnel.up(circled(circleOf("a")))
        assertFalse(checkNotNull(tunnel.service.postedNotificationTexts).actions.contains(NotificationAction.NEXT_SERVER))

        tunnel.send(ServiceAction.SERVER_CIRCLE, Bundle().apply {
            putInt(ChannelKeys.SERVER_CIRCLE_REQUEST, 7)
            putString(ChannelKeys.SERVER_CIRCLE, circleOf("c", "a").toString())
        })

        waitUntil("the answer") { tunnel.events(ServiceEvent.SERVER_CIRCLE_TAKEN).isNotEmpty() }
        val answer = tunnel.events(ServiceEvent.SERVER_CIRCLE_TAKEN).single()
        assertTrue(answer.getBoolean(ChannelKeys.SERVER_CIRCLE_TAKEN))
        assertEquals(7, answer.getInt(ChannelKeys.SERVER_CIRCLE_REQUEST))
        waitUntil("the button") { tunnel.service.postedNotificationTexts?.actions?.contains(NotificationAction.NEXT_SERVER) == true }
        waitUntil("the record") { JSONObject(dependencies.record.text).getJSONArray("serverCircle").length() == 2 }
    }

    @Test
    fun `the button stays away while its part is off`() {
        val tunnel = awgService()
        tunnel.up(circled(circleOf("b", "a"), JSONObject().put("speed", false)))

        pressNextServer()
        settle()

        assertEquals("a", tunnel.serverId())
        assertFalse(checkNotNull(tunnel.service.postedNotificationTexts).actions.contains(NotificationAction.NEXT_SERVER))
    }

    private fun pressServer(id: String) {
        app.sendBroadcast(Intent(TunnelActions.STEP_TO).setPackage(app.packageName).putExtra(TunnelExtras.SERVER_ID, id))
        idle()
    }

    @Test
    fun `the widget steps to the server it names, with the notification's button off`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.up(circled(circleOf("b", "c", "a"), JSONObject().put("speed", false)))

        pressServer("c")

        waitUntil("the named server") { tunnel.serverId() == "c" }
        waitUntil("the record") { JSONObject(dependencies.record.text).optString("sessionServerId") == "c" }
    }

    @Test
    fun `a server outside the circle is not stepped to`() {
        val tunnel = awgService()
        tunnel.up(circled(circleOf("b", "a")))

        pressServer("x")
        settle()

        assertEquals("a", tunnel.serverId())
    }

    @Test
    fun `the state file lists the raised server first and the rest of its group`() {
        val tunnel = awgService()
        tunnel.up(JSONObject(circled(circleOf("b", "c", "a"))).put("sessionCountry", "nl").toString())

        // The list is written from «connecting» on, the clock only once up.
        waitUntil("the file") { runBlocking { TunnelStateFile.read() }.let { it.state == TunnelState.CONNECTED && it.servers.size == 3 } }
        val written = runBlocking { TunnelStateFile.read() }
        assertEquals(listOf("a", "b", "c"), written.servers.map { it.id })
        assertEquals("A", written.servers.first().name)
        assertEquals("a", written.serverId)
        assertEquals("nl", written.country)
        assertTrue(written.connectedSince > 0L)
    }

    @Test
    fun `the widget's second row walks the whole circle and starts it over`() {
        val tunnel = awgService()
        awg.restartFails = false
        tunnel.up(circled(circleOf("b", "c", "d", "a")))

        val walked = (1..5).map {
            val next = runBlocking { TunnelStateFile.read() }.servers[1].id
            pressServer(next)
            waitUntil("the file on $next") {
                runBlocking { TunnelStateFile.read() }.let { it.state == TunnelState.CONNECTED && it.serverId == next }
            }
            next
        }

        assertEquals(listOf("b", "c", "d", "a", "b"), walked)
    }

    private fun Harness<*>.give(circle: JSONArray) =
        send(ServiceAction.SERVER_CIRCLE, Bundle().apply { putString(ChannelKeys.SERVER_CIRCLE, circle.toString()) })

    private fun recordedCircle(): String? = JSONObject(dependencies.record.text).optJSONArray("serverCircle")?.toString()

    @Test
    fun `a circle given while a live change is taken outlives the one the change carried`() {
        val tunnel = awgService()
        tunnel.up(circled(circleOf("a", "b")))
        awg.applyGate.close()
        tunnel.send(ServiceAction.RECONFIGURE, Bundle().apply {
            putString(ChannelKeys.RECONFIGURE_CONFIG, JSONObject(circled(circleOf("a", "b"))).put("description", "Edited").toString())
        })
        waitUntil("the change at the engine") { awg.applyGate.entered.get() == 1 }

        tunnel.give(circleOf("a", "c"))
        awg.applyGate.open()

        waitUntil("the change taken") { tunnel.statuses().last().getString(ChannelKeys.SESSION_NAME) == "Edited" }
        waitUntil("the record") { JSONObject(dependencies.record.text).getString("description") == "Edited" }
        assertEquals(circleOf("a", "c").toString(), recordedCircle())
        pressNextServer()
        waitUntil("the next server of the new circle") { tunnel.serverId() == "c" }
    }

    @Test
    fun `a circle given while a step is refused live goes with the session raised for it`() {
        val tunnel = awgService()
        tunnel.up(circled(circleOf("a", "b")))
        awg.applyAnswer = LiveAnswer.UNKNOWN
        awg.applyGate.close()
        pressNextServer()
        waitUntil("the step at the engine") { awg.applyGate.entered.get() == 1 }

        tunnel.give(circleOf("a", "b", "c"))
        awg.applyGate.open()

        waitUntil("the next server raised") { tunnel.serverId() == "b" && tunnel.lastStatus() == TunnelState.CONNECTED }
        waitUntil("the record") { JSONObject(dependencies.record.text).getString("sessionServerId") == "b" }
        assertEquals(circleOf("a", "b", "c").toString(), recordedCircle())
    }
}
