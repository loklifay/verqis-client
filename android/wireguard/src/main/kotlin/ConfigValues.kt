package io.verqis.client.wireguard

import io.verqis.client.protocol.parsedField
import java.util.Base64
import org.json.JSONException
import org.json.JSONObject

/**
 * An integer written as a JSON number or a string, trimmed, null where it is absent, JSON `null` or
 * empty. Anything else that does not read as an integer is a bad config naming [field].
 */
fun JSONObject.optionalInt(name: String, field: String = name): Int? {
    if (isNull(name)) return null
    val text = opt(name)?.toString()?.trim()
    if (text.isNullOrEmpty()) return null
    return parsedField(field) { text.toInt() }
}

/** As [optionalInt], with a JSON error where the value is missing. */
fun JSONObject.requiredInt(name: String, field: String = name): Int =
    optionalInt(name, field) ?: throw JSONException("The config field $field is missing")

/** Standard base64 with line breaks and spaces allowed, as lower-case hex: the form the router's UAPI takes keys in. */
internal fun base64AsHex(field: String, text: String): String {
    val bytes = parsedField(field) { Base64.getDecoder().decode(text.filterNot(Char::isWhitespace)) }
    return bytes.joinToString("") { "%02x".format(it.toInt() and 0xff) }
}
