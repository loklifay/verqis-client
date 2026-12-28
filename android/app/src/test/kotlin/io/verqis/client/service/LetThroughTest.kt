package io.verqis.client.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
internal class LetThroughTest {
    private var now = 1_000L
    private var stored = ""

    private fun letThrough() = LetThrough(read = { stored }, write = { stored = it }, now = { now })

    @Test
    fun `a pause given is kept for the client and survives a new process`() {
        letThrough().grant("com.example.game", 5_000L)

        val again = letThrough()
        assertEquals(mapOf("com.example.game" to 5_000L), again.untaken())
        assertEquals(mapOf("com.example.game" to 5_000L), again.current())
    }

    @Test
    fun `a pause the client took is held until its config carries it`() {
        val letThrough = letThrough()
        letThrough.grant("com.example.game", 5_000L)

        letThrough.taken(mapOf("com.example.game" to 5_000L))
        assertTrue(letThrough.untaken().isEmpty())
        assertEquals(mapOf("com.example.game" to 5_000L), letThrough.current())
        assertTrue(letThrough().untaken().isEmpty())

        letThrough.configTaken()
        assertTrue(letThrough.current().isEmpty())
    }

    @Test
    fun `an earlier pause taken leaves a later one given meanwhile with the service`() {
        val letThrough = letThrough()
        letThrough.grant("com.example.game", 5_000L)
        letThrough.grant("com.example.game", 9_000L)

        letThrough.taken(mapOf("com.example.game" to 5_000L))
        letThrough.configTaken()

        assertEquals(mapOf("com.example.game" to 9_000L), letThrough.untaken())
        assertEquals(mapOf("com.example.game" to 9_000L), letThrough.current())
    }

    @Test
    fun `a pause over is gone, and an unreadable record is none`() {
        val letThrough = letThrough()
        letThrough.grant("com.example.game", 5_000L)
        now = 5_000L

        assertTrue(letThrough.untaken().isEmpty())
        assertTrue(letThrough.current().isEmpty())
        stored = "{"
        assertTrue(letThrough().untaken().isEmpty())
    }
}
