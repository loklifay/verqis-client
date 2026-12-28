package io.verqis.client.service

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
internal class TunnelDependenciesTest {

    @Test
    fun `a kept document reads back with its switch apart`() {
        val document = ConfigDocument(
            KeptConfig("""{"protocol":"awg","description":"A"}""", "a"),
            KeptSwitch(KeptConfig("""{"protocol":"xray","description":"X"}""", "x"), 7L)
        )

        assertEquals(document, ConfigDocument.decode(document.encode()))
    }

    @Test
    fun `a document leads to a server it raises, switches to or returns to`() {
        val on = { id: String -> KeptConfig("""{"protocol":"awg","sessionServerId":"$id"}""", "") }
        val back = KeptConfig("""{"protocol":"awg","sessionServerId":"b","networkBase":{"sessionServerId":"gone"}}""", "")

        assertTrue(ConfigDocument(on("gone")).leadsToAny(setOf("gone")))
        assertTrue(ConfigDocument(on("b"), KeptSwitch(on("gone"), 7L)).leadsToAny(setOf("gone")))
        assertTrue(ConfigDocument(back).leadsToAny(setOf("gone")))
        assertFalse(ConfigDocument(on("b")).leadsToAny(setOf("gone")))
        assertFalse(ConfigDocument(KeptConfig("""{"protocol":"awg"}""", "")).leadsToAny(setOf("")))
        assertFalse(ConfigDocument.NONE.leadsToAny(setOf("gone")))
    }

    @Test
    fun `a record written before the document is a config of no known start`() {
        val config = """{"protocol":"awg","description":"A"}"""

        assertEquals(ConfigDocument(KeptConfig(config, "")), ConfigDocument.decode(config))
    }

    @Test
    fun `a session kept before the flat XRay outbounds reads back flat`() {
        val nested = JSONObject().put("protocol", "xray").put(
            "xray_config_data",
            JSONObject().put(
                "config",
                """{"outbounds":[{"protocol":"trojan","settings":{"servers":[{"address":"a.example.org","port":443,"password":"p"}]}}]}"""
            )
        ).toString()

        val read = ConfigDocument.decode(
            ConfigDocument(KeptConfig(nested, "a"), KeptSwitch(KeptConfig(nested, "x"), 7L)).encode()
        )

        val flat = """{"outbounds":[{"protocol":"trojan","settings":{"address":"a.example.org","port":443,"password":"p"}}]}"""
        for (kept in listOf(read.accepted, read.switching?.config)) {
            val document = JSONObject(JSONObject(kept?.text.orEmpty()).getJSONObject("xray_config_data").getString("config"))
            assertEquals(JSONObject(flat).toString(), document.toString())
        }
    }
}
