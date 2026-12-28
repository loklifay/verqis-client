package io.verqis.client.protocol

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EngineSessionTest {

    private class Engine {
        val stopped = CountDownLatch(1)
        var stops = 0

        fun stop() {
            stops++
            stopped.countDown()
        }
    }

    @Test
    fun `a stop during a raise stops the engine being raised`() {
        val session = EngineSession<Engine> { it.stop() }
        val engine = Engine()
        val entered = CountDownLatch(1)
        var raised: Boolean? = null

        val raise = thread {
            synchronized(session.gate) {
                raised = session.raising(engine, session.ticket()) {
                    entered.countDown()
                    engine.stopped.await(5, TimeUnit.SECONDS)
                }
            }
        }
        assertTrue(entered.await(5, TimeUnit.SECONDS))

        assertTrue(session.stop())
        raise.join(5000)

        assertEquals(false, raised)
        assertNull(session.running)
        assertTrue(engine.stops >= 1)
    }

    @Test
    fun `a raise nobody stopped leaves the engine running`() {
        val session = EngineSession<Engine> { it.stop() }
        val engine = Engine()

        assertTrue(synchronized(session.gate) { session.raising(engine, session.ticket()) {} })

        assertEquals(engine, session.running)
        assertTrue(session.stop())
        assertNull(session.running)
        assertEquals(1, engine.stops)
    }

    @Test
    fun `a stop before the raise began leaves nothing up`() {
        val session = EngineSession<Engine> { it.stop() }
        val engine = Engine()
        val ticket = session.ticket()
        var started = false

        assertFalse(session.stop())
        val raised = synchronized(session.gate) { session.raising(engine, ticket) { started = true } }

        assertFalse(raised)
        assertFalse(started)
        assertNull(session.running)
    }

    @Test
    fun `a stop with nothing up says so`() {
        val session = EngineSession<Engine> { it.stop() }

        assertFalse(session.stop())
    }
}
