package io.verqis.client.xray

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Cases shared with the desktop service: both raise a kept session without the app. */
@RunWith(RobolectricTestRunner::class)
class XrayProxiesTest {

    @Test
    fun `every document of the shared cases comes out the same way`() {
        val cases = file().getJSONArray("documents")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val testCase = cases.getJSONObject(index)
            val name = testCase.getString("name")
            val document = JSONObject(text(testCase.get("document")))

            val changed = XrayProxies.currentProxies(document)

            if (testCase.optBoolean("unchanged")) {
                assertFalse("$name: $document", changed)
                continue
            }
            assertEquals(name, plain(JSONObject(text(testCase.get("expected")))), plain(document))
        }
    }

    @Test
    fun `every session of the shared cases is read the same way`() {
        val cases = file().getJSONArray("sessions")
        assertTrue("no cases in the file", cases.length() > 0)

        for (index in 0 until cases.length()) {
            val testCase = cases.getJSONObject(index)
            val name = testCase.getString("name")
            val session = text(testCase.get("session"))

            val read = XrayProxies.sessionWithCurrentProxies(session)

            if (testCase.optBoolean("unchanged")) {
                assertEquals(name, session, read)
                continue
            }
            assertEquals(name, plain(JSONObject(text(testCase.get("expected")))), plain(JSONObject(read)))
        }
    }

    private fun file(): JSONObject = JSONObject(
        checkNotNull(javaClass.classLoader?.getResource("xray_stored_session_cases.json")) {
            "the cases are not on the test classpath"
        }.readText()
    )

    /** [value] as JSON, each {"$json": inner} written as the text of inner. */
    private fun text(value: Any?): String = withTexts(value).toString()

    private fun withTexts(value: Any?): Any? = when (value) {
        is JSONObject -> if (value.length() == 1 && value.has("\$json")) {
            text(value.get("\$json"))
        } else {
            JSONObject().apply { for (key in value.keys()) put(key, withTexts(value.opt(key))) }
        }
        is JSONArray -> JSONArray().apply { for (index in 0 until value.length()) put(withTexts(value.opt(index))) }
        else -> value
    }

    /** Texts holding an object read as that object, numbers as doubles, so documents in a session compare by value. */
    private fun plain(value: Any?): Any? = when (value) {
        is JSONObject -> value.keys().asSequence().associateWith { plain(value.opt(it)) }
        is JSONArray -> (0 until value.length()).map { plain(value.opt(it)) }
        is Number -> value.toDouble()
        is String -> try {
            plain(JSONObject(value))
        } catch (e: JSONException) {
            value
        }
        else -> value
    }
}
