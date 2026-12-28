package io.verqis.client.awg

import android.net.Network
import android.os.ParcelFileDescriptor
import io.verqis.client.engines.awgrouter.MeteredBudget
import io.verqis.client.engines.awgrouter.Owner
import io.verqis.client.protocol.InterfaceBuilder
import io.verqis.client.protocol.TunnelStatistics
import java.io.File
import java.net.InetAddress
import org.json.JSONObject
import io.verqis.client.wireguard.RaisedHop

internal const val PRIVATE_KEY = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
internal const val PUBLIC_KEY = "ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8="

/** What the router was started with. */
internal class RouterStart(
    val descriptor: Int,
    val mtu: Int,
    val addresses: String,
    val configuration: String,
    val policy: String,
    val resolverAddresses: String,
    val resolverUpstream: String,
    val extraChannels: Int,
)

/** A router that notes each call into the [events] it shares with the builder and the door. */
internal class FakeRouter(
    private val number: Int,
    private val events: MutableList<String>,
    val protect: (Int) -> Boolean,
    val bind: (Int, Long) -> Boolean,
) : RouterLink {
    var handshake = 1L
    var handshakeFails = false
    var startFailure: Exception? = null
    var portRefused = false
    var refusesGuests = false
    val guests = mutableListOf<String>()
    var refusesChannels = false
    var channelCount = 1
    var measured: Int? = null
    val measuredTargets = mutableListOf<String>()
    var policyTaken = true
    var names = "blocked.example\n\nalso.example\n"
    var namesFail = false
    var started: RouterStart? = null
    var listened: String? = null
    var guard: Owner? = null
    var budget: MeteredBudget? = null
    val ceilings = mutableListOf<Long>()
    var metered = 0L
    var stopped = false
    val hops = mutableListOf<List<Int>>()
    val covers = mutableListOf<String>()
    val channels = mutableListOf<Long>()
    val policies = mutableListOf<String>()
    val entries = mutableListOf<String>()
    val calls = mutableListOf<String>()
    var noPathTo = 0
    var secondChannel = 0L

    private fun note(event: String) {
        events += "router $number $event"
        calls += event
    }

    override fun setOwner(owner: Owner) {
        guard = owner
        note("owner")
    }

    override fun setConnectedNetworks(text: String) = note("connected $text")

    override fun setNetworkResolvers(text: String) = note("resolvers $text")

    override fun setEntries(hops: List<RaisedHop>) {
        entries += hops.joinToString("") { it.configuration }
        note("entries" + hops.joinToString("") { " ${it.addresses} ${it.mtu}" + (if (it.stay.isEmpty()) "" else " keeps ${it.stay}") })
    }

    override fun setEntryDoor(address: String, user: String, password: String) = note("door $address $user $password")

    override fun start(
        descriptor: Int,
        mtu: Int,
        addresses: String,
        configuration: String,
        policy: String,
        resolverAddresses: String,
        resolverUpstream: String,
        extraChannels: Int,
    ) {
        note("start $descriptor")
        startFailure?.let { throw it }
        started = RouterStart(descriptor, mtu, addresses, configuration, policy, resolverAddresses, resolverUpstream, extraChannels)
    }

    override fun startProxy(
        listen: String,
        user: String,
        password: String,
        mtu: Int,
        addresses: String,
        configuration: String,
        policy: String,
        resolverUpstream: String,
    ) {
        note("proxy $listen $user $mtu")
        startFailure?.let { throw it }
        listened = listen
    }

    override fun proxyPortRefused(): Boolean = portRefused
    override fun proxyAddress(): String = listened.orEmpty()
    override fun proxyClients(): Long = 2

    override fun admitProxyGuest(id: String, user: String, password: String, until: Long, localNetwork: Boolean) {
        if (refusesGuests) throw IllegalStateException("already given")
        guests += id
    }

    override fun revokeProxyGuest(id: String): Boolean = guests.remove(id)

    override fun stop() {
        stopped = true
        note("stop")
    }

    override fun stopMeasuring() = note("stop measuring")
    override fun wake() = note("wake")
    override fun raiseAgain() = note("raise again")
    override fun refreshReach() = note("refresh reach")

    override fun sample() =
        RouterSample(
            TunnelStatistics(rxBytes = 4096, txBytes = 2048, hops = 3, meteredSecondChannelBytes = metered),
            noPathTo,
            channelCount,
            secondChannel,
        )

    override fun lastHandshakeSeconds(): Long {
        if (handshakeFails) throw IllegalStateException("router gone")
        return handshake
    }

    override fun setPortHopping(from: Int, to: Int, minPeriod: Int, maxPeriod: Int, settleFor: Int) {
        hops += listOf(from, to, minPeriod, maxPeriod, settleFor)
        note("hopping")
    }

    override fun setMeteredBudget(budget: MeteredBudget) {
        this.budget = budget
    }

    override fun useChannel(channel: Long, metered: Boolean, meteredCeiling: Long) {
        channels += channel
        ceilings += meteredCeiling
        if (refusesChannels && channel != 0L) throw IllegalStateException("no receive position")
    }

    override fun channels(): Int = channelCount

    override fun setTrafficCover(
        mode: String,
        minSize: Int,
        maxSize: Int,
        minPeriod: Int,
        maxPeriod: Int,
        quietFor: Int,
        targets: String,
    ) {
        covers += "$mode $targets"
        note("cover")
    }

    override fun setPostQuantum(address: String, port: Int) = note("post-quantum $address $port")

    override fun measureMtuAmong(targets: String): Int {
        measuredTargets += targets
        return measured ?: throw IllegalStateException("no target answered")
    }

    override fun explainRoute(name: String, addresses: String): String = """{"name": "$name", "addresses": "$addresses"}"""

    val forgotten = mutableListOf<String?>()

    override fun forgetAutoBypass(name: String?) {
        forgotten += name
    }

    override fun recentNames(): String {
        if (namesFail) throw IllegalStateException("not running")
        return names
    }

    override fun resolverAnswers(address: String, timeoutMillis: Int): Boolean {
        note("resolver $address $timeoutMillis")
        return true
    }

    override fun checkResolver(address: String, transport: String, timeoutMillis: Int): String {
        note("check $address $transport $timeoutMillis")
        return "{}"
    }

    override fun lookupInTunnel(name: String, resolver: String, timeoutMillis: Int): String {
        note("lookup $name $resolver $timeoutMillis")
        return "{}"
    }

    override fun setPolicy(policy: String): Boolean {
        policies += policy
        return policyTaken
    }
}

/** A door that notes its core going up and down. */
internal class FakeDoor(private val events: MutableList<String>) : XrayDoor {
    var open = false
    var failure: Exception? = null

    var beneath: List<RaisedHop> = emptyList()

    override fun open(document: String, beneath: List<RaisedHop>, protect: (Int) -> Boolean) {
        failure?.let { throw it }
        open = true
        this.beneath = beneath
        events += "door open $document"
    }

    override fun close() {
        open = false
        events += "door close"
    }
}

/** Robolectric's descriptors cannot be detached, so this one hands out [number]. */
internal class Descriptor(private val number: Int) : ParcelFileDescriptor(
    open(File.createTempFile("interface", ".fd").apply { deleteOnExit() }, MODE_READ_ONLY)
) {
    var detached = false

    override fun detachFd(): Int {
        detached = true
        return number
    }
}

internal class FakeBuilder(private val events: MutableList<String>) : InterfaceBuilder {
    var consent = true
    var established = 0
    var mtu: Int? = null
    val resolvers = mutableListOf<InetAddress>()
    val descriptors = mutableListOf<Descriptor>()
    private var next = 41

    override fun setSession(name: String) {}
    override fun addAddress(address: InetAddress, prefix: Int) {}
    override fun addDnsServer(address: InetAddress) {
        resolvers += address
    }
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
        events += "establish ${next + 1}"
        return Descriptor(++next).also { descriptors += it }
    }
}

internal fun serverData(extra: String = "", clientIp: String = "10.8.1.2", host: String = "server.example") = """{
    "client_ip": "$clientIp", "allowed_ips": ["0.0.0.0/0"], "hostName": "$host", "port": 51820,
    "client_priv_key": "$PRIVATE_KEY", "server_pub_key": "$PUBLIC_KEY"$extra
}"""

internal fun awgConfig(extra: String = "", data: String = serverData()) =
    JSONObject("""{"protocol": "wireguard", "hostName": "server.example", "dns1": "1.1.1.1", "wireguard_config_data": $data$extra}""")
