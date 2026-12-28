package io.verqis.client.xray

import android.content.Context
import io.verqis.client.util.Log
import java.io.File
import io.verqis.client.protocol.RaiseException
import io.verqis.client.engines.libXray.LibXray
import io.verqis.client.wireguard.RaisedHop
import java.net.InetAddress
import org.json.JSONObject
import io.verqis.client.xray.XrayProtection
import io.verqis.client.xray.withConfigFile

private const val TAG = "XrayChainEntry"

/**
 * [document] of a chain's entry with each server's name replaced by the address [resolve] finds. The name of
 * [hostName] must resolve, another that does not in time stays a name for the core.
 */
fun entryDocumentAt(document: String, hostName: String, resolve: (String) -> InetAddress): String {
    val source = JSONObject(document)
    val names = XrayDocument.serverAddresses(source).filterNot(::isAddress).sortedByDescending { it.equals(hostName, ignoreCase = true) }
    if (names.isEmpty()) return document
    return XrayDocument.withServersAt(source, names, eachWithin(names, lookup = resolve) { _, found, _ -> found }).toString()
}

/**
 * An XRay first hop of a WireGuard-family session in another engine's process: the core runs
 * headless, its only inbound the loopback door the session's datagrams go through, and its
 * sockets protected as the session's own are. The servers before it rise first and go down last.
 */
class XrayChainEntry private constructor(private val beneath: AutoCloseable?) {

    fun stop() {
        LibXray.stopXray().takeIf { it.isNotBlank() }?.let { Log.w(TAG, "The XRay entry did not stop: $it") }
        beneath?.close()
    }

    companion object {
        fun start(context: Context, document: String, beneath: List<RaisedHop>, protect: (Int) -> Boolean): XrayChainEntry {
            XrayProtection.install(protect)
            val servers = beneath.takeIf { it.isNotEmpty() }?.let { RouterEntryStarter.start(it, protect) }
            try {
                runCore(context, document)
            } catch (e: Exception) {
                servers?.close()
                throw e
            }
            return XrayChainEntry(servers)
        }

        private fun runCore(context: Context, document: String) {
            withConfigFile(File(context.cacheDir, "chain-entry.json"), document) { path ->
                LibXray.runXray(context.cacheDir.absolutePath, path, 0L)
                    .takeIf { it.isNotBlank() }
                    ?.let { throw RaiseException("The XRay entry did not start: $it") }
            }
        }
    }
}
