package io.verqis.client.xray

import java.io.File
import java.io.IOException
import java.nio.file.Files
import io.verqis.client.protocol.RaiseException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ConfigFileTest {

    private val file = File(Files.createTempDirectory("xray").toFile(), "config.json")

    @Test
    fun `the core reads the config and the file is gone after`() {
        val read = withConfigFile(file, "{\"keys\":1}") { path -> File(path).readText() }

        assertEquals("{\"keys\":1}", read)
        assertFalse(file.exists())
    }

    @Test
    fun `a write that fails halfway leaves nothing behind`() {
        val failure = assertThrows(RaiseException::class.java) {
            withConfigFile(file, "{\"keys\":1}", write = { into, text ->
                into.writeText(text.take(4))
                throw IOException("No space left on device")
            }) { error("the core was started without its config") }
        }

        assertFalse(file.exists())
        assertFalse(failure.message.orEmpty().contains("keys"))
    }

    @Test
    fun `a core that fails to start leaves nothing behind`() {
        assertThrows(RaiseException::class.java) {
            withConfigFile(file, "{}") { path ->
                assertTrue(File(path).exists())
                throw RaiseException("Failed to start xray: bad config")
            }
        }

        assertFalse(file.exists())
    }
}
