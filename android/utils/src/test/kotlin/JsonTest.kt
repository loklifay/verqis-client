package io.verqis.client.util

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class JsonTest {

    @Test
    fun `a field is read as a string or as nothing`() {
        assertEquals("1280", JSONObject("""{"mtu":"1280"}""").optionalString("mtu"))
        assertNull(JSONObject("""{"mtu":""}""").optionalString("mtu"))
        assertNull(JSONObject("{}").optionalString("mtu"))
        assertEquals("1280", JSONObject("""{"mtu":1280}""").optionalString("mtu"))
        assertEquals("true", JSONObject("""{"on":true}""").optionalString("on"))
    }

    @Test
    fun `json null is no value`() {
        assertNull(JSONObject("""{"mtu":null}""").optionalString("mtu"))
    }

    @Test
    fun `whitespace is left for the caller`() {
        assertEquals(" x ", JSONObject("""{"a":" x "}""").optionalString("a"))
    }

    @Test
    fun `an array is walked in order`() {
        val array = JSONArray("""["10.0.0.0/8","::/0"]""")

        assertEquals(listOf("10.0.0.0/8", "::/0"), array.asSequenceOf<String>().toList())
    }

    @Test
    fun `an element of another type fails when it is reached`() {
        val sequence = JSONArray("""["a",1]""").asSequenceOf<String>()

        assertEquals("a", sequence.first())
        assertThrows(ClassCastException::class.java) { sequence.forEach { _ -> } }
    }
}
