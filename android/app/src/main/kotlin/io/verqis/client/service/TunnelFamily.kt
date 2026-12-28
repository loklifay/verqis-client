package io.verqis.client.service

import android.content.Context
import io.verqis.client.AwgService
import io.verqis.client.Ikev2Service
import io.verqis.client.XrayService
import io.verqis.client.awg.AwgEngine
import io.verqis.client.awg.XrayDoor
import io.verqis.client.protocol.EngineSlot
import io.verqis.client.protocol.TunnelEngine
import io.verqis.client.wireguard.WireGuardFamily
import io.verqis.client.xray.XrayEngine
import org.json.JSONException
import org.json.JSONObject

/** The service of one engine process. The simple class name also names the process's prefs file. */
enum class ServiceOwner(val processSuffix: String, val serviceClass: Class<out TunnelService>) {
    AWG(":verqisAwgService", AwgService::class.java),
    XRAY(":verqisXrayService", XrayService::class.java),
    IKEV2(":verqisIkev2Service", Ikev2Service::class.java);

    val className: String get() = serviceClass.name

    fun processName(context: Context): String = context.packageName + processSuffix

    companion object {
        /** Null for a name that is not one of the services. */
        fun ofClassName(name: String?): ServiceOwner? = entries.firstOrNull { it.className == name }

        /** Every service class once, to bind to all of them. */
        val serviceClasses: List<Class<out TunnelService>> get() = entries.map { it.serviceClass }.distinct()
    }
}

/**
 * The families a session config names. The order is a contract: the ordinal is the family's
 * number in the `vpnState` file.
 */
enum class TunnelFamily(val protocol: String, val label: String, val owner: ServiceOwner) {
    WIREGUARD("wireguard", "WireGuard", ServiceOwner.AWG),
    AWG("awg", "AmneziaWG", ServiceOwner.AWG),
    LOCAL("local", "Local", ServiceOwner.AWG),
    XRAY("xray", "XRay", ServiceOwner.XRAY),
    SSXRAY("ssxray", "SSXRay", ServiceOwner.XRAY),
    IKEV2("ikev2", "IKEv2", ServiceOwner.IKEV2);

    val engine: TunnelEngine
        get() = slot.get()

    val slot: EngineSlot<TunnelEngine>
        get() = when (this) {
            WIREGUARD -> EngineSlots.wireguard
            AWG -> EngineSlots.awg
            LOCAL -> EngineSlots.local
            XRAY, SSXRAY -> XrayEngine.shared
            IKEV2 -> EngineSlots.ikev2
        }

    companion object {
        /** Null for a word that names no family. The word has no case. */
        fun of(protocol: String?): TunnelFamily? =
            protocol?.trim()?.let { word -> entries.firstOrNull { it.protocol.equals(word, ignoreCase = true) } }

        /** Null for a config that does not parse or names no family. */
        fun ofConfig(config: String?): TunnelFamily? {
            if (config.isNullOrBlank()) return null
            return try {
                of(JSONObject(config).optString("protocol"))
            } catch (e: JSONException) {
                null
            }
        }
    }
}

/**
 * The engines this module creates itself, and the slots of those the dependencies make. XRay
 * keeps its own slot, which `xray` and `ssxray` share.
 */
object EngineSlots {
    /** Set by the first service of the process at its creation, before any start. */
    @Volatile
    private var door: XrayDoor? = null

    internal fun useDoor(chosen: XrayDoor) {
        if (door == null) door = chosen
    }

    private fun requireDoor(): XrayDoor =
        checkNotNull(door) { "The XRay door of the first hop is used before a service set it" }

    val wireguard = EngineSlot<TunnelEngine> { AwgEngine(WireGuardFamily.WIREGUARD, requireDoor()) }
    val awg = EngineSlot<TunnelEngine> { AwgEngine(WireGuardFamily.AWG, requireDoor()) }
    val local = EngineSlot { TunnelServices.dependencies.localEngine() }
    val ikev2 = EngineSlot { TunnelServices.dependencies.ikev2Engine() }
}
