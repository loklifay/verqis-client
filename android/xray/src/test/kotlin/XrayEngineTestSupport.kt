package io.verqis.client.xray

import android.net.Network
import android.os.ParcelFileDescriptor
import io.verqis.client.engines.libXray.DialerController
import io.verqis.client.engines.libXray.FlowOwner
import io.verqis.client.engines.libXray.Logger
import io.verqis.client.engines.libXray.ProcessNamer
import io.verqis.client.protocol.InterfaceBuilder
import java.io.File
import java.net.InetAddress
import org.json.JSONObject

/** One start of the core as the engine asked for it. */
internal class CoreRun(
    val document: JSONObject,
    val path: String,
    val descriptor: Int?,
    val mtu: Int,
    val owner: FlowOwner?,
    val namer: ProcessNamer?,
)

/** A core that remembers what it was asked and answers from maps. */
internal class FakeCore : XrayCore {
    val controllers = mutableListOf<DialerController>()
    var registrationError = ""
    val loggers = mutableListOf<Logger>()
    var loggerError = ""
    val runs = mutableListOf<CoreRun>()
    var runError = ""
    /** Answered by the next starts before [runError]. */
    val runErrors = ArrayDeque<String>()
    /** What a swap is weighed against, as the wrapper keeps it. */
    private var running: JSONObject? = null
    val swaps = mutableListOf<JSONObject>()
    var swapsAsked = 0
    /** Answers every swap when set, in place of weighing the documents. */
    var swapAnswer: String? = null
    var listenRefused = false
    var stops = 0
    val uplinks = mutableMapOf<String, Long>()
    val downlinks = mutableMapOf<String, Long>()
    val inboundUplinks = mutableMapOf<String, Long>()
    var keyShare = 0
    val connected = mutableListOf<String>()
    val asked = mutableListOf<String>()
    var routeAnswer = """{"route": "tunnel"}"""
    var bypassAnswer = ""
    var bypassForgotten = 0

    override fun registerDialerController(controller: DialerController): String {
        if (registrationError.isEmpty()) controllers += controller
        return registrationError
    }

    override fun registerListenerController(controller: DialerController): String {
        if (registrationError.isEmpty()) controllers += controller
        return registrationError
    }

    override fun initLogger(logger: Logger): String {
        loggers += logger
        return loggerError
    }

    override fun runXray(directory: String, configPath: String, maxMemory: Long): String =
        run(configPath, null, 0, null, null, maxMemory)

    override fun runXrayOnTun(
        directory: String,
        configPath: String,
        maxMemory: Long,
        descriptor: Int,
        mtu: Int,
        owner: FlowOwner?,
        namer: ProcessNamer?,
    ): String = run(configPath, descriptor, mtu, owner, namer, maxMemory)

    private fun run(path: String, descriptor: Int?, mtu: Int, owner: FlowOwner?, namer: ProcessNamer?, memory: Long): String {
        check(memory == 52_428_800L)
        val document = JSONObject(File(path).readText())
        runs += CoreRun(document, path, descriptor, mtu, owner, namer)
        val error = runErrors.removeFirstOrNull() ?: runError
        running = document.takeIf { error.isEmpty() }
        return error
    }

    override fun swapOutbounds(document: ByteArray): String {
        swapsAsked++
        val next = JSONObject(String(document))
        val answer = swapAnswer ?: running?.takeIf { outsideOutbounds(it) == outsideOutbounds(next) && tagsOf(it) == tagsOf(next) }
            ?.let { "" } ?: OUTBOUNDS_DIFFER
        if (answer.isEmpty() || answer == FLOWS_DROPPED) {
            swaps += next
            running = next
        }
        return answer
    }

    private fun outsideOutbounds(document: JSONObject): String = JSONObject(document.toString()).apply { remove("outbounds") }.toString()

    private fun tagsOf(document: JSONObject): List<String> {
        val outbounds = document.getJSONArray("outbounds")
        return (0 until outbounds.length()).map { outbounds.getJSONObject(it).optString("tag") }
    }

    override fun bypassCounts(): String = bypassAnswer

    override fun forgetBypassCounts() {
        bypassForgotten++
    }

    override fun stopXray(): String {
        stops++
        running = null
        uplinks.clear()
        downlinks.clear()
        inboundUplinks.clear()
        return ""
    }

    override fun listenRefused(): Boolean = listenRefused
    override fun version(): String = "test"
    override fun uplink(tag: String): Long = uplinks[tag] ?: 0
    override fun downlink(tag: String): Long = downlinks[tag] ?: 0
    override fun inboundUplink(tag: String): Long = inboundUplinks[tag] ?: 0
    override fun keyShare(): Int = keyShare

    override fun answers(tags: String, timeoutMillis: Int): Boolean {
        asked += "answers $tags $timeoutMillis"
        return true
    }

    override fun resolverAnswers(tags: String, address: String, timeoutMillis: Int, datagram: Boolean): Boolean {
        asked += "resolver $tags $address $timeoutMillis" + if (datagram) " udp" else ""
        return true
    }

    override fun lookup(tags: String, name: String, address: String, timeoutMillis: Int): String {
        asked += "lookup $tags $name $address $timeoutMillis"
        return "{}"
    }

    override fun explainRoute(name: String, addresses: String): String {
        asked += "route $name $addresses"
        return routeAnswer
    }

    override fun setConnectedSubnets(list: String): String {
        connected += list
        return ""
    }
}

/** Robolectric's descriptors cannot be detached, so this one hands out [number]. */
internal class Descriptor(private val number: Int) : ParcelFileDescriptor(
    open(File.createTempFile("interface", ".fd").apply { deleteOnExit() }, MODE_READ_ONLY)
) {
    override fun detachFd(): Int = number
}

/** Hands out a new descriptor at each establish, or none while [consent] is withheld. */
internal class FakeBuilder(private val next: () -> Int) : InterfaceBuilder {
    var consent = true
    var established = 0
    var mtu: Int? = null

    override fun setSession(name: String) {}
    override fun addAddress(address: InetAddress, prefix: Int) {}
    override fun addDnsServer(address: InetAddress) {}
    override fun addRoute(address: InetAddress, prefix: Int) {}
    override fun excludeRoute(address: InetAddress, prefix: Int) {}
    override fun addAllowedApplication(packageName: String) {}
    override fun addDisallowedApplication(packageName: String) {}
    override fun setMtu(mtu: Int) {
        this.mtu = mtu
    }
    override fun allowFamily(family: Int) {}
    override fun setBlocking(blocking: Boolean) {}
    override fun setUnderlyingNetworks(networks: Array<Network>?) {}
    override fun setMetered(metered: Boolean) {}
    override fun establish(): ParcelFileDescriptor? {
        if (!consent) return null
        established++
        return Descriptor(next())
    }
}

internal const val SERVER = "server.example"

/** A VLESS server over TCP and TLS, a second one for a balancer, and the local outbounds. */
internal fun document(second: String? = null) = JSONObject(
    """{
        "inbounds": [{"protocol": "socks", "tag": "socks-in", "port": 10808, "sniffing": {"enabled": true}}],
        "outbounds": [
            {"tag": "proxy", "protocol": "vless", "settings": {"address": "$SERVER", "port": 443},
             "streamSettings": {"network": "tcp", "security": "tls"}},
            ${second?.let { """{"tag": "spare", "protocol": "vless", "settings": {"address": "$it", "port": 443}},""" } ?: ""}
            {"tag": "direct", "protocol": "freedom"},
            {"tag": "block", "protocol": "blackhole"}
        ]
    }"""
)

internal fun xrayConfig(document: JSONObject = document(), extra: String = ""): JSONObject =
    JSONObject("""{"protocol": "xray", "hostName": "$SERVER", "dns1": "1.1.1.1"$extra}""")
        .put("xray_config_data", JSONObject().put("config", document.toString()))
