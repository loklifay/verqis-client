package io.verqis.client.service

import android.content.Context
import io.verqis.client.awg.XrayDoor
import io.verqis.client.awg.lookupPastTunnel as lookupOnNetwork
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.protocol.TunnelState
import io.verqis.client.util.ConfigHandoff
import io.verqis.client.util.Prefs
import io.verqis.client.util.RecordRevision
import io.verqis.client.xray.CancellableProbe
import io.verqis.client.xray.XrayProbe
import io.verqis.client.xray.XrayProxies
import org.json.JSONException
import org.json.JSONObject

/** The point a session feeds as the device's location, from `locationOverride` of the config. */
data class LocationPoint(val latitude: Double, val longitude: Double)

/** A config and the start it comes from: [startOrigin] of the config that start was delivered with. */
data class KeptConfig(val text: String, val origin: String)

/** A switch by a network's rule that its new owner has not yet confirmed. [attempt] is the one it was handed with. */
data class KeptSwitch(val config: KeptConfig, val attempt: Long)

/** What a new process is raised from: the accepted config and, apart from it, a switch still unconfirmed. */
data class ConfigDocument(val accepted: KeptConfig, val switching: KeptSwitch? = null) {
    fun encode(): String = JSONObject().put(
        DOCUMENT_KEY,
        JSONObject().put(ACCEPTED_KEY, accepted.json()).apply {
            switching?.let { put(SWITCHING_KEY, it.config.json().put(ATTEMPT_KEY, it.attempt)) }
        }
    ).toString()

    fun hidingServerName(hidden: Boolean): ConfigDocument {
        fun KeptConfig.hiding() = copy(text = hidingServerName(text, hidden))
        return copy(accepted = accepted.hiding(), switching = switching?.let { it.copy(config = it.config.hiding()) })
    }

    /** Whether it raises one of [serverIds], by its accepted config or its switch, or returns to one. */
    fun leadsToAny(serverIds: Set<String>): Boolean =
        listOfNotNull(accepted, switching?.config).any { serversOf(it.text).any(serverIds::contains) }

    companion object {
        val NONE = ConfigDocument(KeptConfig("", ""))

        private const val DOCUMENT_KEY = "verqisLastConfig"
        private const val ACCEPTED_KEY = "accepted"
        private const val SWITCHING_KEY = "switching"
        private const val CONFIG_KEY = "config"
        private const val ORIGIN_KEY = "origin"
        private const val ATTEMPT_KEY = "attempt"

        /**
         * A bare config of no known start is an older record. One written before the XRay core read only flat
         * outbounds comes back in the form it reads now.
         */
        fun decode(text: String): ConfigDocument {
            val document = try {
                JSONObject(text).optJSONObject(DOCUMENT_KEY)
            } catch (e: JSONException) {
                null
            } ?: return ConfigDocument(KeptConfig(XrayProxies.sessionWithCurrentProxies(text), ""))
            val accepted = document.optJSONObject(ACCEPTED_KEY)?.let(::keptOf) ?: return NONE
            val switching = document.optJSONObject(SWITCHING_KEY)?.let { KeptSwitch(keptOf(it), it.optLong(ATTEMPT_KEY)) }
            return ConfigDocument(accepted, switching)
        }

        private fun serversOf(text: String): List<String> {
            val config = try {
                JSONObject(text)
            } catch (e: JSONException) {
                return emptyList()
            }
            val base = config.optJSONObject("networkBase")?.optString("sessionServerId")
            return listOfNotNull(config.optString("sessionServerId"), base).filter { it.isNotEmpty() }
        }

        private fun KeptConfig.json(): JSONObject = JSONObject().put(CONFIG_KEY, text).put(ORIGIN_KEY, origin)

        private fun keptOf(json: JSONObject) =
            KeptConfig(XrayProxies.sessionWithCurrentProxies(json.optString(CONFIG_KEY)), json.optString(ORIGIN_KEY))
    }
}

/** Where the last accepted config lives between processes. Every engine process writes it. */
interface ConfigRecord {
    /** [ConfigDocument.NONE] when there is none. Throws for one that is there but cannot be opened now. */
    fun read(): ConfigDocument

    /** Read when a config is offered. A later offer in any process reads a later one. */
    fun revision(): RecordRevision

    /** False when nothing could be written. True too when a config offered later is already kept. */
    fun write(document: ConfigDocument, revision: RecordRevision): Boolean
}

/** The sealed record of [Prefs]. */
object SealedConfigRecord : ConfigRecord {
    override fun read(): ConfigDocument = Prefs.openLastConfig().takeIf { it.isNotEmpty() }?.let(ConfigDocument::decode) ?: ConfigDocument.NONE

    override fun revision(): RecordRevision = Prefs.lastConfigRevision()

    override fun write(document: ConfigDocument, revision: RecordRevision): Boolean = Prefs.saveLastConfig(document.encode(), revision)
}

/**
 * What the tunnel services need from code that lives outside this module. Installed once per
 * process through [TunnelServices.install], before the first service is created.
 */
interface TunnelDependencies {
    /** The engine of `local` sessions, called once per process. */
    fun localEngine(): TunnelEngine

    /** The engine of `ikev2` sessions, called once per process. */
    fun ikev2Engine(): TunnelEngine

    /** The XRay core a WireGuard-family session runs inside as its first hop, asked for at a service's creation. */
    fun xrayDoor(context: Context): XrayDoor

    fun startLocation(context: Context, point: LocationPoint)

    fun stopLocation(context: Context)

    /** After every successful write of the state file: the home screen widget redraws from it. */
    fun stateWritten(context: Context)

    /** After the service wrote [state]. Tells outside apps only where external control is on. */
    fun externalState(context: Context, state: TunnelState)

    /** Always-on prefers the provisioned profile to the app's service, so any other session takes it away. */
    fun removeIkev2Profile(context: Context)

    /** A stop for a system session no process followed. The profile outlives the process that watched it. */
    fun stopIkev2Profile(context: Context)

    val lastConfig: ConfigRecord get() = SealedConfigRecord

    val configHandoff: ConfigHandoff get() = Prefs.configHandoff

    /** What the network's own resolver says about [name], as the JSON of one side. Blocks. */
    fun lookupPastTunnel(name: String, resolver: String, protect: (Int) -> Boolean): String =
        lookupOnNetwork(name, resolver, protect)

    /** A probe of XRay entrances the session cancels when it ends. Opened before it is run. */
    fun xrayProbe(context: Context): CancellableProbe = XrayProbe.open(context)

    /** The notification's ping, closed when its meter stops. */
    fun pinger(route: PingRoute): Pinger = TunnelPing(route)
}

object TunnelServices {
    @Volatile
    private var installed: TunnelDependencies? = null

    fun install(dependencies: TunnelDependencies) {
        installed = dependencies
    }

    val dependencies: TunnelDependencies
        get() = checkNotNull(installed) { "The tunnel services are used before their dependencies are installed" }

    /** For the code every process runs, which goes on without them. */
    val installedDependencies: TunnelDependencies? get() = installed
}
