package io.verqis.client.protocol

import io.verqis.client.protocol.PortBusyException
import io.verqis.client.protocol.ProxyProfile
import io.verqis.client.protocol.RaiseException
import java.io.IOException
import java.net.InetSocketAddress
import java.net.ServerSocket
import org.json.JSONObject

const val PROXY = "proxy"

/** Mirrors the client's default: a random port is one nobody could type into a browser. */
private const val DEFAULT_PORT = 1080

internal const val EVERY_INTERFACE = "0.0.0.0"
private const val MODE_LOOPBACK = "loopback"
private const val MODE_SHARE = "share"

/**
 * Checked before any engine is raised: each reports a busy port in its own words, and the app
 * would blame a server that is fine.
 */
fun ProxyProfile.ensureListenable() {
    try {
        ServerSocket().use { it.bind(InetSocketAddress(host, port)) }
    } catch (e: IOException) {
        throw PortBusyException("The proxy port $port cannot be listened on", e)
    }
}

/** Sharing binds all interfaces: which network the other machine is on is not knowable here. */
fun proxyProfileOf(config: JSONObject): ProxyProfile? {
    val block = config.optJSONObject(PROXY) ?: return null
    val mode = block.optString("mode")
    if (mode != MODE_LOOPBACK && mode != MODE_SHARE) return null
    val port = block.optInt("port").takeIf { it in 1..65535 } ?: DEFAULT_PORT
    return ProxyProfile(
        host = if (mode == MODE_SHARE) EVERY_INTERFACE else "127.0.0.1",
        port = port,
        user = block.optString("user"),
        password = block.optString("password")
    )
}

/** Without both every app on the device could use the session as an open proxy. */
fun requireProxyProfile(config: JSONObject): ProxyProfile {
    val profile = proxyProfileOf(config) ?: throw RaiseException("The session was asked for a port and given none")
    if (profile.user.isEmpty() || profile.password.isEmpty()) {
        throw RaiseException("The proxy port needs both a user and a password")
    }
    return profile
}
