package io.verqis.client.xray

import io.verqis.client.util.Log
import org.json.JSONException
import org.json.JSONObject

private const val TAG = "XrayBypass"

/** The wrapper's answer about the DPI bypass, read into the fields a sample carries. */
internal data class BypassCounts(
    val treated: Long = 0,
    val short: Long = 0,
    val lastShort: String = "",
    /** The stages as the router writes them, so one reader serves both engines. */
    val stages: String = "",
) {
    companion object {
        /** An unreadable answer is none: the snapshot then says nothing rather than something wrong. */
        fun of(answer: String): BypassCounts {
            if (answer.isEmpty()) return BypassCounts()
            return try {
                val json = JSONObject(answer)
                BypassCounts(
                    treated = json.optLong("treated"),
                    short = json.optLong("short"),
                    lastShort = json.optString("lastShort"),
                    stages = json.optJSONArray("stages")?.takeIf { it.length() > 0 }?.toString().orEmpty(),
                )
            } catch (e: JSONException) {
                Log.w(TAG, "The bypass counts were unreadable: ${e.message}")
                BypassCounts()
            }
        }
    }
}
