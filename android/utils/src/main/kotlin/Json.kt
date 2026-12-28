package io.verqis.client.util

import org.json.JSONArray
import org.json.JSONObject

/** Lazy and in order, an element of another type fails when it is reached. */
inline fun <reified T> JSONArray.asSequenceOf(): Sequence<T> =
    (0 until length()).asSequence().map { get(it) as T }

/** The field's string form, or null when it is absent, JSON `null`, or empty. Not trimmed. */
fun JSONObject.optionalString(name: String): String? =
    if (isNull(name)) null else optString(name).ifEmpty { null }
