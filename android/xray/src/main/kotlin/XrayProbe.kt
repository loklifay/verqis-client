package io.verqis.client.xray

import android.content.Context
import io.verqis.client.util.Log
import io.verqis.client.engines.libXray.LibXray
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

private const val TAG = "XrayProbe"

/**
 * A probe another thread can end through [cancel], before [run] too. Closed once over, run or not,
 * so the core forgets its number.
 */
interface CancellableProbe : AutoCloseable {
    /**
     * Blocks, throws once cancelled. The JSON array of answers, one per document in order, [atOnce]
     * cores together. A document that is not JSON goes as empty. A non-empty [freezeHost] asks that
     * host past the freeze threshold in place of the page.
     */
    fun run(documents: List<String>, timeoutMillis: Int, atOnce: Int, freezeHost: String): String

    /**
     * Blocks, throws once cancelled. How far a connection to a server gets, as JSON: whether each of
     * [doors], host and port, opens, and what came back to the greeting of the entrance of [document]
     * unless it is empty. Each step has [timeoutMillis].
     */
    fun reach(doors: List<String>, document: String, timeoutMillis: Int): String

    fun cancel()
}

/**
 * Asks entrances for a page through their outbounds on cores nothing listens on, and checks a
 * document builds before import. Sanitized with no inbound: the core is dialled from inside.
 */
object XrayProbe {

    fun open(context: Context): CancellableProbe {
        loadCore(context)
        return Opened(LibXray.openXrayProbe())
    }

    private class Opened(private val id: Long) : CancellableProbe {
        override fun run(documents: List<String>, timeoutMillis: Int, atOnce: Int, freezeHost: String): String {
            val sanitized = JSONArray()
            documents.forEach { document ->
                sanitized.put(
                    try {
                        sanitized(document)
                    } catch (e: JSONException) {
                        Log.w(TAG, "A document to probe is not JSON: ${e.javaClass.simpleName}")
                        ""
                    }
                )
            }
            return LibXray.probeXray(id, sanitized.toString(), timeoutMillis, atOnce, freezeHost)
        }

        override fun reach(doors: List<String>, document: String, timeoutMillis: Int): String =
            LibXray.reachServer(id, JSONArray(doors).toString(), if (document.isEmpty()) "" else sanitized(document), timeoutMillis)

        override fun cancel() = LibXray.cancelXrayProbe(id)

        override fun close() = LibXray.cancelXrayProbe(id)
    }

    /** The refused part as JSON the client reads, or null. Nothing is started. */
    fun validate(context: Context, document: String): String? {
        loadCore(context)
        return LibXray.validateXray(sanitized(document)).ifEmpty { null }
    }

    private fun sanitized(document: String): String =
        JSONObject(document).also { XrayDocument.sanitize(it, null) }.toString()
}
