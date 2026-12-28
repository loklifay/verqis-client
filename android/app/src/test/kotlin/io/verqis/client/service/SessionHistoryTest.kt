package io.verqis.client.service

import android.os.Bundle
import android.os.SystemClock
import io.verqis.client.protocol.ErrorCode
import io.verqis.client.protocol.SessionStep
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.TunnelStatistics
import java.net.UnknownHostException
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
internal class SessionHistoryTest : ServiceTest() {

    private val config = """{"protocol":"awg","description":"Test","sessionServerId":"s1","sessionContainer":"amnezia-awg"}"""

    @Before
    fun forgetSessions() = SessionHistory.clear()

    private fun records(): List<JSONObject> {
        val listed = JSONArray(SessionHistory.toJson())
        return (0 until listed.length()).map(listed::getJSONObject)
    }

    private fun Harness<*>.askSessions(): List<JSONObject> {
        send(ServiceAction.RECENT_SESSIONS, Bundle().apply { putInt(ChannelKeys.SESSIONS_REQUEST, 7) })
        val answer = events(ServiceEvent.SESSIONS_READ).last()
        assertEquals(7, answer.getInt(ChannelKeys.SESSIONS_REQUEST))
        val listed = JSONArray(answer.getString(ChannelKeys.SESSIONS))
        return (0 until listed.length()).map(listed::getJSONObject)
    }

    @Test
    fun `only the last ten sessions are kept`() {
        repeat(12) { index ->
            SessionHistory.begin("s$index", "", "awg")
            SessionHistory.close()
        }

        val kept = records()
        assertEquals(SessionHistory.KEPT, kept.size)
        assertEquals("s2", kept.first().getString("serverId"))
        assertEquals("s11", kept.last().getString("serverId"))
    }

    @Test
    fun `a session handed on ends as it was told it would, the open one left open here`() {
        SessionHistory.begin("a", "amnezia-awg", "awg")
        SessionHistory.cause(SessionEnd.MOVED)

        val handed = JSONArray(SessionHistory.handedOn()).getJSONObject(0)

        assertEquals("moved", handed.getString("end"))
        assertFalse(records().single().has("end"))
    }

    @Test
    fun `the next process keeps the sessions handed to it before its own, and each once`() {
        SessionHistory.begin("a", "amnezia-awg", "awg")
        SessionHistory.cause(SessionEnd.MOVED)
        val handed = SessionHistory.handedOn()
        SessionHistory.clear()

        SessionHistory.begin("x", "amnezia-xray", "xray")
        SessionHistory.adopt(handed)
        SessionHistory.adopt(handed)

        val kept = records()
        assertEquals(listOf("a", "x"), kept.map { it.getString("serverId") })
        assertEquals("moved", kept.first().getString("end"))
        assertFalse("its own session is still open", kept.last().has("end"))
        SessionHistory.cause(SessionEnd.STOPPED)
        SessionHistory.close()
        assertEquals("stopped", records().last().getString("end"))
    }

    @Test
    fun `lists of several processes merge by start, a record named twice taken from the first`() {
        val older = (0 until SessionHistory.KEPT).joinToString(",", "[", "]") {
            """{"startedMillis":$it,"serverId":"old$it","end":"stopped"}"""
        }
        val bound = """[{"startedMillis":500,"serverId":"x","durationMillis":9}]"""
        val left = """[{"startedMillis":500,"serverId":"x","durationMillis":1,"end":"dropped"}]"""

        val merged = JSONArray(SessionHistory.merged(listOf(bound, left, older, "not a list")))

        val listed = (0 until merged.length()).map(merged::getJSONObject)
        assertEquals(SessionHistory.KEPT, listed.size)
        assertEquals("old1", listed.first().getString("serverId"))
        assertEquals(9L, listed.last().getLong("durationMillis"))
        assertFalse(listed.last().has("end"))
    }

    @Test
    fun `a failure told late names a drop but not a stop`() {
        SessionHistory.begin("s1", "", "awg")
        SessionHistory.close()
        SessionHistory.cause(SessionEnd.FAILED, SessionFailure("engine_stopped"))
        SessionHistory.begin("s2", "", "awg")
        SessionHistory.cause(SessionEnd.STOPPED)
        SessionHistory.close()
        SessionHistory.cause(SessionEnd.FAILED, SessionFailure("engine_stopped"))

        val (dropped, stopped) = records()
        assertEquals("failed", dropped.getString("end"))
        assertEquals("engine_stopped", dropped.getString("failure"))
        assertEquals("stopped", stopped.getString("end"))
        assertFalse(stopped.has("failure"))
    }

    @Test
    fun `a failure keeps its stage and number past a handover, and a bare one has neither`() {
        SessionHistory.begin("a", "amnezia-awg", "awg")
        SessionHistory.cause(SessionEnd.FAILED, SessionFailure("tunnel_error", "engine", 13))
        SessionHistory.close()
        SessionHistory.begin("b", "amnezia-awg", "awg")
        SessionHistory.cause(SessionEnd.FAILED, SessionFailure("handshake_timeout"))
        SessionHistory.close()
        val handed = SessionHistory.handedOn()
        SessionHistory.clear()

        SessionHistory.adopt(handed)

        val (staged, bare) = records()
        assertEquals("tunnel_error", staged.getString("failure"))
        assertEquals("engine", staged.getString("failureStage"))
        assertEquals(13, staged.getInt("systemError"))
        assertEquals("handshake_timeout", bare.getString("failure"))
        assertFalse(bare.has("failureStage"))
        assertFalse(bare.has("systemError"))
    }

    private fun JSONObject.stages(): Map<String, Long> {
        val listed = optJSONArray("stages") ?: JSONArray()
        return (0 until listed.length()).map(listed::getJSONObject).associate { it.getString("name") to it.getLong("afterMillis") }
    }

    @Test
    fun `a step counts from the first time it was reached and goes over with the session`() {
        SessionHistory.begin("a", "amnezia-awg", "awg")
        val began = SystemClock.elapsedRealtime()
        SessionHistory.reached(SessionStep.ANSWERED, began + 900)
        SessionHistory.reached(SessionStep.INTERFACE, began + 400)
        SessionHistory.reached(SessionStep.ANSWERED, began + 5000)
        SessionHistory.cause(SessionEnd.HANDED_OVER)
        val handed = SessionHistory.handedOn()
        SessionHistory.clear()

        SessionHistory.adopt(handed)
        SessionHistory.reached(SessionStep.RESOLVED, began + 100)

        assertEquals(mapOf("interface" to 400L, "answered" to 900L), records().single().stages())
    }

    @Test
    fun `a session keeps what its engine reached, but not what a replaced one says late`() {
        val tunnel = awgService()
        tunnel.connectAndWait(config)
        val late = awg.inputs.reached
        late(SessionStep.INTERFACE)
        waitUntil("the interface noted") { "interface" in tunnel.askSessions().last().stages() }
        assertTrue("answered" in tunnel.askSessions().last().stages())

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }
        tunnel.connectAndWait(config)
        late(SessionStep.RESOLVED)
        settle()

        assertEquals(setOf("answered"), tunnel.askSessions().last().stages().keys)
    }

    @Test
    fun `an engine that is up without a handshake claims no answer`() {
        awg.handshake = false
        val tunnel = awgService()
        tunnel.connectAndWait(config)

        assertTrue(tunnel.askSessions().last().stages().isEmpty())
    }

    @Test
    fun `a stop by hand ends the session with what it carried`() {
        awg.sample = TunnelStatistics(rxBytes = 300, txBytes = 200)
        val tunnel = awgService()
        tunnel.connectAndWait(config)

        val running = tunnel.askSessions().single()
        assertFalse(running.has("end"))
        assertTrue(running.getBoolean("connected"))

        tunnel.disconnect()
        waitUntil("disconnected") { tunnel.state == TunnelState.DISCONNECTED }

        val ended = tunnel.askSessions().last()
        assertEquals("stopped", ended.getString("end"))
        assertEquals("s1", ended.getString("serverId"))
        assertEquals("amnezia-awg", ended.getString("container"))
        assertEquals("awg", ended.getString("protocol"))
        assertEquals(300L, ended.getLong("receivedBytes"))
        assertEquals(200L, ended.getLong("sentBytes"))
        val told = JSONArray(tunnel.events(ServiceEvent.SESSION_CLOSED).single().getString(ChannelKeys.SESSIONS))
        assertEquals("stopped", told.getJSONObject(told.length() - 1).getString("end"))
    }

    @Test
    fun `a raise the engine refused ends as failed with its code`() {
        val refusal = UnknownHostException("No resolver answers yet")
        awg.startFailure = refusal
        val tunnel = awgService()

        tunnel.connect(config)
        tunnel.network(NETWORK_ONE)
        waitUntil("refused") { tunnel.errors().isNotEmpty() && tunnel.state == TunnelState.DISCONNECTED }

        val ended = tunnel.askSessions().single()
        assertEquals("failed", ended.getString("end"))
        assertEquals(ErrorCode.of(refusal).wire, ended.getString("failure"))
        assertFalse(ended.getBoolean("connected"))
    }
}
