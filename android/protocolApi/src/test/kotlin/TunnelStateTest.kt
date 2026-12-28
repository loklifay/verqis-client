package io.verqis.client.protocol

import android.os.Bundle
import io.verqis.client.util.Log
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.shadows.ShadowLog

@RunWith(RobolectricTestRunner::class)
class TunnelStateTest {

    private fun engineAt(state: TunnelState): FakeEngine = FakeEngine().apply {
        initialize(RuntimeEnvironment.getApplication(), SessionState(state)) { }
    }

    @Test
    fun `a raise under way takes the announcement`() {
        for (from in listOf(TunnelState.CONNECTING, TunnelState.RECONNECTING, TunnelState.CONNECTED)) {
            val engine = engineAt(from)

            assertTrue("from $from", engine.up())
            assertEquals("from $from", TunnelState.CONNECTED, engine.cell.value)
        }
    }

    @Test
    fun `an announcement outside a raise changes nothing`() {
        for (from in listOf(TunnelState.DISCONNECTING, TunnelState.DISCONNECTED, TunnelState.UNKNOWN)) {
            val engine = engineAt(from)

            assertFalse("from $from", engine.up())
            assertEquals("from $from", from, engine.cell.value)
        }
    }

    @Test
    fun `a late announcement says in which state it came`() {
        ShadowLog.clear()
        engineAt(TunnelState.DISCONNECTING).up()
        Log.flush()

        assertTrue(ShadowLog.getLogsForTag("TunnelState").any { "disconnecting" in it.msg })
    }

    @Test
    fun `a state written over itself is not published again`() = runBlocking {
        val state = SessionState(TunnelState.CONNECTING)
        val seen = mutableListOf<TunnelState>()
        val collector = launch { state.flow.collect { seen += it } }
        yield()

        state.set(TunnelState.DISCONNECTED)
        yield()
        state.set(TunnelState.DISCONNECTED)
        yield()
        collector.cancel()

        assertEquals(listOf(TunnelState.CONNECTING, TunnelState.DISCONNECTED), seen)
    }

    @Test
    fun `the states keep their numbers and words`() {
        assertEquals(
            listOf("disconnected", "connected", "connecting", "disconnecting", "reconnecting", "unknown", "waiting"),
            TunnelState.entries.sortedBy { it.ordinal }.map { it.wire }
        )
        for (state in TunnelState.entries) {
            val status = Bundle().also(state::putInto)
            assertEquals(state.ordinal, status.getInt(TunnelState.STATUS_KEY))
            assertEquals(state, TunnelState.of(status))
        }
    }

    @Test
    fun `a status without a state reads as disconnected`() {
        assertEquals(TunnelState.DISCONNECTED, TunnelState.of(Bundle()))
    }

    @Test
    fun `an unknown number reads as unknown with a warning`() {
        ShadowLog.clear()

        assertEquals(TunnelState.UNKNOWN, TunnelState.of(Bundle().apply { putInt(TunnelState.STATUS_KEY, 7) }))
        assertEquals(TunnelState.UNKNOWN, TunnelState.ofNumber(-1))
        Log.flush()
        assertTrue(ShadowLog.getLogsForTag("TunnelState").isNotEmpty())
    }
}
