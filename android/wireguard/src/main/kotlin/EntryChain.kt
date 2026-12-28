package io.verqis.client.wireguard

import java.net.InetAddress
import org.json.JSONException

/**
 * One WireGuard-family server of a chain as the router raises it: what leaves from it instead of going on,
 * packed, and the loopback door an XRay core of the process goes through it by.
 */
data class RaisedHop(val configuration: String, val addresses: String, val mtu: Int, val stay: String, val door: Door?)

/** A server of a chain read for one raise. */
class ChainServer(val config: WireGuardConfig, val stay: String, val door: Door?)

/** Each server of the list with its size out of [mtus], which is as long. */
fun List<ChainServer>.raisedAt(mtus: List<Int>): List<RaisedHop> =
    zip(mtus) { server, mtu -> RaisedHop(server.config.uapi, server.config.addressList, mtu, server.stay, server.door) }

/**
 * The servers a session goes through before its own, read for one raise and listed from the first to
 * be reached: [nested] run one inside another right under the session, [core] is before them, and
 * [beneath] before the core.
 */
class EntryChain private constructor(
    val nested: List<ChainServer>,
    val core: ClientEntry.Xray?,
    val beneath: List<ChainServer>,
) {
    companion object {
        val NONE = EntryChain(emptyList(), null, emptyList())

        /** Throws [JSONException] where the chain holds a second core: a process runs one. */
        fun of(nearest: ClientEntry?, resolve: (String) -> InetAddress): EntryChain {
            val servers = generateSequence(nearest) { it.before }.toList()
            val nested = servers.takeWhile { it is ClientEntry.WireGuard }
            val core = servers.getOrNull(nested.size) as? ClientEntry.Xray
            val beneath = if (core == null) emptyList() else servers.drop(nested.size + 1)
            if (beneath.any { it is ClientEntry.Xray }) throw JSONException("The chain holds two XRay cores")
            val nearest = beneath.firstOrNull() as? ClientEntry.WireGuard
            if (nearest != null && nearest.door == null) throw JSONException("The server before XRay names no door")
            return EntryChain(read(nested, resolve), core, read(beneath, resolve))
        }

        private fun read(servers: List<ClientEntry>, resolve: (String) -> InetAddress) =
            servers.filterIsInstance<ClientEntry.WireGuard>().asReversed()
                .map { ChainServer(WireGuardConfig.ofFirstHop(it, resolve), it.stay, it.door) }
    }
}
