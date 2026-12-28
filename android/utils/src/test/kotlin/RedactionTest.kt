package io.verqis.client.util

import java.io.File
import java.nio.file.Files
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The corpus is shared with the other halves of the product, and the key is process-wide state. */
@RunWith(RobolectricTestRunner::class)
class RedactionTest {

    private val corpus = JSONObject(File(System.getProperty("verqis.redactionCorpus").orEmpty()).readText())
    private val directory = Files.createTempDirectory("alias").toFile()

    @After
    fun tearDown() {
        LogAliases.use(null)
        directory.deleteRecursively()
    }

    private fun strings(array: JSONArray?): List<String> =
        array?.asSequenceOf<String>()?.toList().orEmpty()

    private fun redactedAddress(): String = redact("from 198.51.100.7")

    @Test
    fun `every corpus case holds without a key`() {
        LogAliases.use(null)
        val cases = corpus.getJSONArray("cases")

        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val line = case.getString("line")
            val result = redact(line)
            if (case.has("output")) assertEquals(line, case.getString("output"), result)
            strings(case.optJSONArray("hidden")).forEach { assertFalse("$it in $result", result.contains(it)) }
            strings(case.optJSONArray("kept")).forEach { assertTrue("$it not in $result", result.contains(it)) }
        }
    }

    @Test
    fun `every aliased corpus case holds with the corpus key`() {
        LogAliases.use(ByteArray(32) { it.toByte() })
        val cases = corpus.getJSONObject("aliased").getJSONArray("cases")

        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            assertEquals(case.getString("output"), redact(case.getString("line")))
        }
    }

    @Test
    fun `a key replacement changes the alias and tells the follower both times`() {
        LogAliases.init(directory)
        var told = 0
        Log.followAliasKey { told++ }
        val before = redactedAddress()

        LogAliases.rotate()

        val after = redactedAddress()
        assertTrue(after, Regex("""from <ip:[0-9a-f]{6}>""").matches(after))
        assertNotEquals(before, after)
        assertEquals(2, told)
    }

    @Test
    fun `a new process over the same directory gets the same alias`() {
        LogAliases.init(directory)
        val before = redactedAddress()

        LogAliases.init(directory)

        assertEquals(before, redactedAddress())
    }

    @Test
    fun `a key file of the wrong size is replaced`() {
        val file = File(directory, "log-alias.key")
        file.writeBytes(ByteArray(3))

        LogAliases.init(directory)

        assertEquals(32L, file.length())
        assertNotEquals("from <redacted>", redactedAddress())
    }

    @Test
    fun `without a key every category becomes the plain label`() {
        LogAliases.use(null)

        assertEquals("<redacted>", redact("10.0.0.1"))
        assertEquals("<redacted>", redact("550e8400-e29b-41d4-a716-446655440000"))
    }

    @Test
    fun `a token is taken as a whole before a key inside it could match`() {
        LogAliases.use(ByteArray(32) { it.toByte() })

        val token = "GOCSPX-" + "a".repeat(43) + "="

        assertTrue(redact(token).startsWith("<redacted>"))
    }

    @Test
    fun `a link takes everything up to whitespace`() {
        LogAliases.use(null)

        assertEquals("x <redacted> y", redact("x ss://user@1.2.3.4:443?q=1 y"))
    }
}
