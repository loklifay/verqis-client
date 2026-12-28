package io.verqis.client.util

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

class FailuresTest {

    /** The ring belongs to the process and outlives a test. */
    @Before
    fun setUp() = Failures.clear()

    @After
    fun tearDown() = Failures.clear()

    @Test
    fun `a failure is kept with its part and what happened to it`() {
        Failures.record(Unexpected.BINDING_DIED)

        val kept = Failures.kept()
        assertEquals(1, kept.size)
        assertEquals("tunnel", kept[0].scope)
        assertEquals("binding.died", kept[0].kind)
        assertEquals(1, Failures.total())
    }

    @Test
    fun `the tail is kept and the count goes on past it`() {
        repeat(63) { Failures.record(Unexpected.WIDGET_UNPAINTED) }

        assertEquals(50, Failures.kept().size)
        assertEquals(63, Failures.total())
    }

    @Test
    fun `the oldest goes first`() {
        Failures.record(Unexpected.BIND_REFUSED)
        repeat(50) { Failures.record(Unexpected.WIDGET_UNPAINTED) }

        assertEquals("widget", Failures.kept().first().scope)
    }

    @Test
    fun `clearing takes the count with it`() {
        Failures.record(Unexpected.BINDING_DIED)

        Failures.clear()

        assertEquals(0, Failures.kept().size)
        assertEquals(0, Failures.total())
    }
}
