package io.verqis.client

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.os.Build
import androidx.core.content.getSystemService
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.util.Failures
import io.verqis.client.util.Reachability
import io.verqis.client.util.canonicalText
import io.verqis.client.vpnConsentGiven
import java.net.NetworkInterface
import java.net.SocketException
import org.json.JSONArray
import org.json.JSONObject

/** Nothing below reads a config, a key or a path: the snapshot is made to be handed to somebody else. */
object Diagnostics {

    /**
     * Android hands out only the routes of the network in front of the application, the VPN under a session.
     * [connectivity] is that of the network under it, [sessions] the engine process's history, null where
     * none answered. A [vpnState] that could not be read leaves what only it knows unknown, not absent.
     */
    fun collect(
        context: Context,
        tunnel: Map<String, Any>,
        connectivity: Reachability,
        backing: String?,
        vpnState: TunnelStateDocument?,
        sessions: String? = null
    ): String {
        val permitted = vpnConsentGiven(context)
        val answer = JSONObject()
            .put("system", system())
            .put("service", service(context, tunnel, backing, vpnState, permitted))
            .put("tunnel", tunnel(tunnel, vpnState))
            .put("network", network(context, connectivity))
            .put("failures", failures())
        sessions?.let { answer.put("sessions", JSONArray(it)) }
        return answer.toString()
    }

    /** This process only: the engines' failures are in the log they share. */
    private fun failures(): JSONObject {
        val kept = JSONArray()
        for (failure in Failures.kept()) {
            kept.put(
                JSONObject()
                    .put("atMillis", failure.atMillis)
                    .put("scope", failure.scope)
                    .put("kind", failure.kind)
            )
        }
        return JSONObject().put("total", Failures.total()).put("kept", kept)
    }

    private fun system(): JSONObject = JSONObject()
        .put("release", "Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})")
        .put("device", "${Build.MANUFACTURER} ${Build.MODEL}")

    /**
     * The always-on pair comes from the store: only a running service can be asked. Without
     * the permission the app cannot be the always-on VPN at all.
     */
    private fun service(
        context: Context,
        tunnel: Map<String, Any>,
        backing: String?,
        vpnState: TunnelStateDocument?,
        permitted: Boolean
    ): JSONObject {
        val answer = JSONObject()
            .put("state", tunnel["state"] ?: "unknown")
            .put("permission", permitted)
            .put("backing", backing ?: JSONObject.NULL)
        if (!permitted) {
            return answer.put("alwaysOn", false).put("lockdown", false)
        }
        vpnState?.alwaysOn?.let { answer.put("alwaysOn", it) }
        vpnState?.lockdown?.let { answer.put("lockdown", it) }
        return answer
    }

    private fun tunnel(tunnel: Map<String, Any>, vpnState: TunnelStateDocument?): JSONObject = JSONObject()
        .put("state", tunnel["state"] ?: "unknown")
        .put("protocol", if (vpnState == null) "unknown" else vpnState.family?.protocol ?: JSONObject.NULL)
        .put("sessionMillis", tunnel["connectedForMillis"] ?: 0L)

    /** [adapters] stands in for the system's list in a test. */
    internal fun network(
        context: Context,
        connectivity: Reachability,
        adapters: () -> List<NetworkInterface> = { NetworkInterface.getNetworkInterfaces()?.toList().orEmpty() }
    ): JSONObject {
        val link = context.getSystemService<ConnectivityManager>()?.let { manager ->
            manager.activeNetwork?.let(manager::getLinkProperties)
        }
        val interfaces = interfaces(link, adapters)
        return JSONObject()
            .put("connectivity", connectivity.wireName)
            .put("interfaces", interfaces ?: JSONArray())
            .put("routes", routes(link))
            .put("unavailable", JSONArray().apply {
                if (interfaces == null) put("interfaces")
                if (link == null) put("routes")
            })
    }

    /**
     * Resolvers belong to a network, so they go against the one adapter whose network can be asked.
     * Null where the list could not be read, which is not a device without adapters.
     */
    private fun interfaces(link: LinkProperties?, list: () -> List<NetworkInterface>): JSONArray? {
        val adapters = try {
            list()
        } catch (_: SocketException) {
            return null
        }

        val listed = JSONArray()
        for (adapter in adapters.sortedBy(NetworkInterface::getName)) {
            val addresses = JSONArray()
            for (address in adapter.interfaceAddresses) {
                val host = address.address?.canonicalText() ?: continue
                addresses.put("$host/${address.networkPrefixLength}")
            }
            val up = try {
                adapter.isUp
            } catch (_: SocketException) {
                false
            }
            if (!up && addresses.length() == 0) continue

            val entry = JSONObject()
                .put("name", adapter.name)
                .put("state", if (up) "up" else "down")
                .put("mtu", runCatching { adapter.mtu }.getOrDefault(0))
                .put("addresses", addresses)
            if (link != null && link.interfaceName == adapter.name) {
                entry.put("resolvers", JSONArray().apply {
                    link.dnsServers.forEach { put(it.canonicalText()) }
                })
            }
            listed.put(entry)
        }
        return listed
    }

    /** No metric is available, and a column of zeroes would read as a decision nobody made. */
    private fun routes(link: LinkProperties?): JSONArray {
        val listed = JSONArray()
        val routes = link?.routes ?: return listed
        for (route in routes) {
            val entry = JSONObject()
                .put("destination", route.destination.toString())
                .put("interface", route.`interface` ?: link.interfaceName ?: "")
            val gateway = route.gateway
            if (gateway != null && !gateway.isAnyLocalAddress) {
                entry.put("nextHop", gateway.canonicalText())
            }
            listed.put(entry)
        }
        return listed
    }
}
