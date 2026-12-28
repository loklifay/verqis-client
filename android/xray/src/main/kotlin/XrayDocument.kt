package io.verqis.client.xray

import io.verqis.client.protocol.BadConfigException
import io.verqis.client.util.Log
import io.verqis.client.util.canonicalText
import io.verqis.client.util.parseAddress
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.TreeMap
import java.util.concurrent.TimeoutException
import org.json.JSONArray
import org.json.JSONObject

private const val TAG = "XrayDocument"

internal sealed interface CoreInbound

/** Never the account a document brought. */
internal data class LocalInbound(
    val listen: String,
    val port: Int,
    val user: String,
    val password: String,
) : CoreInbound

/** No port: the core reads the descriptor handed to `RunXrayOnTun`. */
internal data object InterfaceInbound : CoreInbound

internal fun isAddress(host: String): Boolean = try {
    parseAddress(host)
    true
} catch (e: UnknownHostException) {
    false
}

/**
 * The same steps in the same order as `sanitize` in the desktop service, held to shared cases.
 * Removes what an import could use to open the tunnel to the local network (an `http` inbound on
 * `0.0.0.0`) or to download `geodata` past the tunnel.
 */
internal object XrayDocument {

    private const val SOCKS = "socks"
    private const val TUN = "tun"
    const val TUN_TAG = "tun-in"

    private const val LEGACY_FINGERPRINT = "Mozilla/5.0"
    private const val FINGERPRINT = "chrome"

    private val keptSections = setOf(
        "log", "dns", "fakeDns", "routing", "inbounds", "outbounds", "policy", "stats",
        "observatory", "burstObservatory"
    )

    /** The desktop service's: they end on this device, never at a server. */
    private val localProtocols = setOf("freedom", "blackhole", "dns", "loopback")

    /** Whether [outbound] ends on this device, whatever case its protocol is written in. */
    fun isLocal(outbound: JSONObject): Boolean = outbound.optString("protocol").lowercase() in localProtocols

    /** The certificate pair is sent to whatever server the document chose. */
    private val filePathKeys = listOf("certificateFile", "keyFile", "masterKeyLog")

    /** A null [inbound] leaves none: the probe dials the dispatcher of its core directly. */
    fun sanitize(document: JSONObject, inbound: CoreInbound?) {
        keepKnownSections(document)
        if (inbound == null) document.remove("inbounds") else replaceInbounds(document, inbound)
        quieten(document)
        walk(document) { node ->
            filePathKeys.forEach(node::remove)
            if (node.optString("fingerprint") == LEGACY_FINGERPRINT) {
                node.put("fingerprint", FINGERPRINT)
            }
        }
    }

    private fun keepKnownSections(document: JSONObject) {
        document.keys().asSequence().toList()
            .filterNot { it in keptSections }
            .forEach(document::remove)
    }

    /** The first SOCKS inbound, rebuilt. `tag` and `sniffing` stay because routing rules read them. */
    private fun replaceInbounds(document: JSONObject, inbound: CoreInbound) {
        val inbounds = document.optJSONArray("inbounds") ?: JSONArray()
        val source = (0 until inbounds.length())
            .mapNotNull { inbounds.optJSONObject(it) }
            .firstOrNull { it.optString("protocol").equals(SOCKS, ignoreCase = true) }
            ?: throw BadConfigException("socks inbound not found")

        val replacement = when (inbound) {
            is LocalInbound -> socksInbound(source, inbound)
            InterfaceInbound -> JSONObject().put("protocol", TUN)
        }
        source.optJSONObject("sniffing")?.let { replacement.put("sniffing", it) }
        source.optString("tag").takeIf { it.isNotEmpty() }?.let { replacement.put("tag", it) }
        if (inbound == InterfaceInbound) countApplications(document, replacement)
        document.put("inbounds", JSONArray().put(replacement))
    }

    /**
     * What applications put into the interface, counted by the core: the outbound counters stay
     * at zero until the server has been dialled, so a dead server would read as an idle session.
     */
    private fun countApplications(document: JSONObject, inbound: JSONObject) {
        if (inbound.optString("tag").isEmpty()) inbound.put("tag", TUN_TAG)
        val policy = document.optJSONObject("policy") ?: JSONObject().also { document.put("policy", it) }
        val system = policy.optJSONObject("system") ?: JSONObject().also { policy.put("system", it) }
        system.put("statsInboundUplink", true)
    }

    private fun socksInbound(source: JSONObject, inbound: LocalInbound): JSONObject {
        val settings = source.optJSONObject("settings") ?: JSONObject()
        settings.put("auth", "password")
        settings.put(
            "accounts",
            JSONArray().put(JSONObject().put("user", inbound.user).put("pass", inbound.password))
        )
        settings.put("udp", true)
        return JSONObject()
            .put("protocol", SOCKS)
            .put("listen", inbound.listen)
            .put("port", inbound.port)
            .put("settings", settings)
    }

    /**
     * The port of each server by its address as written. The first proxy outbound naming it decides, null
     * when that one does not reach it directly over TCP. Hysteria and MASQUE are passed over, as a TCP
     * handshake says nothing of them.
     */
    fun tcpPorts(document: JSONObject): Map<String, Int?> {
        val ports = mutableMapOf<String, Int?>()
        for ((outbound, settings) in outboundSettings(document)) {
            if (outbound.optString("protocol").lowercase() !in proxyProtocols) continue
            val address = settings.optString("address")
            if (address in ports) continue
            ports[address] = settings.optInt("port").takeIf { overTcp(outbound) && it in 1..65535 }
        }
        return ports
    }

    /** The outbounds that kept their server in `vnext` or `servers` before the core read it from the settings. */
    private val proxyProtocols = setOf("vless", "vmess", "trojan", "shadowsocks", "socks", "http")

    /** mKCP, Hysteria and XHTTP over HTTP/3 are UDP, and a chained outbound reaches its server through another. */
    fun overTcp(outbound: JSONObject): Boolean {
        if (outbound.optString("protocol").lowercase() !in tcpProtocols) return false
        if (outbound.optJSONObject("proxySettings") != null) return false
        val stream = outbound.optJSONObject("streamSettings")
        if (stream?.optJSONObject("sockopt")?.optString("dialerProxy").orEmpty().isNotEmpty()) return false
        return when (stream?.optString("network").orEmpty().lowercase()) {
            "", "raw", "tcp", "ws", "websocket", "httpupgrade", "grpc" -> true
            "xhttp", "splithttp" -> {
                val alpn = stream?.optJSONObject("tlsSettings")?.optJSONArray("alpn")
                (0 until (alpn?.length() ?: 0)).none { alpn?.optString(it).equals("h3", ignoreCase = true) }
            }
            else -> false
        }
    }

    private val tcpProtocols = setOf("vless", "vmess", "trojan", "shadowsocks")

    /** The servers' addresses [withServerAddresses] would read, each once. */
    fun serverAddresses(document: JSONObject): Set<String> {
        val addresses = linkedSetOf<String>()
        for ((outbound, settings) in outboundSettings(document)) {
            if (isLocal(outbound)) continue
            settings.optString("address").takeIf { it.isNotEmpty() }?.let { addresses += it }
        }
        return addresses
    }

    /** [hostName] first, then each other server once: a host name has no case. */
    fun namesToResolve(document: JSONObject, hostName: String): List<String> {
        val names = mutableListOf(hostName)
        for (address in serverAddresses(document)) {
            if (names.none { it.equals(address, ignoreCase = true) }) names += address
        }
        return names
    }

    /** [answers] are for each of [names]. The first must have resolved, another that did not in time stays a name for the core. */
    fun withServersAt(document: JSONObject, names: List<String>, answers: List<Result<InetAddress>>): JSONObject {
        val addresses = mutableMapOf<String, String>()
        answers.forEachIndexed { index, answer ->
            answer.onSuccess { addresses[names[index]] = it.canonicalText() }
            answer.onFailure { failure ->
                if (index == 0 || (failure !is UnknownHostException && failure !is TimeoutException)) throw failure
                Log.w(TAG, "A server of the document did not resolve in time and stays a name for the core")
            }
        }
        return withServerAddresses(document, addresses)
    }

    /**
     * [document] with the address each host name of [addresses] was found at, sharing with it all that stays. Only the
     * settings' address field is matched, without case: a short name also occurs in a UUID, an SNI or a path.
     */
    fun withServerAddresses(document: JSONObject, addresses: Map<String, String>): JSONObject {
        val byName = addresses.entries.associateByTo(TreeMap(String.CASE_INSENSITIVE_ORDER)) { it.key }
        val changed = mutableMapOf<JSONObject, JSONObject>()
        for ((outbound, settings) in outboundSettings(document)) {
            val (hostName, address) = byName[settings.optString("address")] ?: continue
            if (hostName == address) continue
            val copy = JSONObject(outbound.toString())
            copy.getJSONObject("settings").put("address", address)
            keepServerName(copy, hostName)
            changed[outbound] = copy
        }
        val outbounds = document.optJSONArray("outbounds")
        if (changed.isEmpty() || outbounds == null) return document
        val replaced = JSONArray()
        for (index in 0 until outbounds.length()) outbounds.opt(index).let { replaced.put(changed[it] ?: it) }
        return JSONObject().apply {
            document.keys().forEach { put(it, document.opt(it)) }
            put("outbounds", replaced)
        }
    }

    /**
     * Each outbound with its settings, where every one names its server by `address`: Dart flattens
     * `vnext` and `servers` before a document gets here.
     */
    private fun outboundSettings(document: JSONObject): Sequence<Pair<JSONObject, JSONObject>> =
        sequence {
            val outbounds = document.optJSONArray("outbounds") ?: return@sequence
            for (index in 0 until outbounds.length()) {
                val outbound = outbounds.optJSONObject(index) ?: continue
                val settings = outbound.optJSONObject("settings") ?: continue
                yield(outbound to settings)
            }
        }

    /** Transports that send the server's name without TLS, by the section and field that carry it. */
    private val plainNames = mapOf(
        "ws" to ("wsSettings" to "host"),
        "websocket" to ("wsSettings" to "host"),
        "httpupgrade" to ("httpupgradeSettings" to "host"),
        "xhttp" to ("xhttpSettings" to "host"),
        "splithttp" to ("splithttpSettings" to "host"),
        "grpc" to ("grpcSettings" to "authority"),
    )

    /**
     * The core takes an empty TLS or Reality serverName, Host or gRPC authority from the
     * destination, which after the rewrite is an address a server behind a CDN does not answer for
     * and an SNI Reality omits.
     */
    private fun keepServerName(outbound: JSONObject, hostName: String) {
        val stream = outbound.optJSONObject("streamSettings") ?: return
        when (stream.optString("security")) {
            "tls" -> fillName(stream, "tlsSettings", "serverName", hostName)
            "reality" -> fillName(stream, "realitySettings", "serverName", hostName)
            "", "none" -> plainNames[stream.optString("network")]?.let { (section, field) ->
                fillName(stream, section, field, hostName)
            }
        }
    }

    private fun fillName(stream: JSONObject, section: String, field: String, hostName: String) {
        val settings = stream.optJSONObject(section) ?: JSONObject().also { stream.put(section, it) }
        if (settings.optString(field).isEmpty()) settings.put(field, hostName)
    }

    /** The access log names every destination, and both are paths the core creates. */
    private fun quieten(document: JSONObject) {
        (document.optJSONObject("log") ?: JSONObject().also { document.put("log", it) })
            .put("access", "none")
            .put("error", "none")
    }

    private fun walk(value: Any?, visit: (JSONObject) -> Unit) {
        when (value) {
            is JSONObject -> {
                visit(value)
                value.keys().asSequence().toList().forEach { walk(value.opt(it), visit) }
            }
            is JSONArray -> for (index in 0 until value.length()) walk(value.opt(index), visit)
        }
    }
}
