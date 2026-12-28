package io.verqis.client.wireguard

import io.verqis.client.util.Log
import io.verqis.client.util.parseAddress
import java.net.InetAddress
import java.net.UnknownHostException
import org.json.JSONException
import org.json.JSONObject

/**
 * The address of the server's name that answered the client's probe, or the only one it has: the start
 * it is sent with dials it, and the session keeps the name, which every raise after the first looks up again.
 */
object AnsweringAddress {
    const val KEY = "answeringAddress"

    private const val TAG = "AnsweringAddress"

    fun of(config: JSONObject): InetAddress? {
        val text = config.optString(KEY).trim()
        if (text.isEmpty()) return null
        return try {
            parseAddress(text)
        } catch (e: UnknownHostException) {
            Log.w(TAG, "The address that answered is no address; the name is looked up")
            null
        }
    }

    fun without(config: JSONObject): JSONObject {
        if (!config.has(KEY)) return config
        val kept = config.keys().asSequence().filter { it != KEY }.toList()
        return JSONObject(config, kept.toTypedArray())
    }

    /** [text] as the session keeps it. One without the address, or that does not parse, as it was. */
    fun without(text: String): String = try {
        without(text, JSONObject(text))
    } catch (e: JSONException) {
        text
    }

    /** The same of a [text] already parsed as [config], which stays as it is. */
    fun without(text: String, config: JSONObject): String =
        if (config.has(KEY)) without(config).toString() else text
}
