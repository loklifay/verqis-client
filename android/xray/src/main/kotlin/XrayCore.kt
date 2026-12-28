package io.verqis.client.xray

import io.verqis.client.engines.awgrouter.Awgrouter
import io.verqis.client.engines.awgrouter.Protector
import io.verqis.client.engines.libXray.DialerController
import io.verqis.client.engines.libXray.FlowOwner
import io.verqis.client.engines.libXray.LibXray
import io.verqis.client.engines.libXray.Logger
import io.verqis.client.engines.libXray.ProcessNamer
import io.verqis.client.wireguard.RaisedHop

/** The wrapper's `OutboundsDiffer`, word for word. */
internal const val OUTBOUNDS_DIFFER = "the documents differ beyond their outbounds"

/** The wrapper's `FlowsDropped`, word for word. */
internal const val FLOWS_DROPPED = "replaced, and the flows of a shared connection ended"

/** The core's calls the engine makes, apart so the engine runs against a fake. A string answer is an error. */
internal interface XrayCore {
    fun registerDialerController(controller: DialerController): String
    fun registerListenerController(controller: DialerController): String
    fun initLogger(logger: Logger): String
    fun runXray(directory: String, configPath: String, maxMemory: Long): String
    fun runXrayOnTun(
        directory: String,
        configPath: String,
        maxMemory: Long,
        descriptor: Int,
        mtu: Int,
        owner: FlowOwner?,
        namer: ProcessNamer?,
    ): String
    fun stopXray(): String
    /**
     * Empty when swapped, [FLOWS_DROPPED] when swapped ending flows, [OUTBOUNDS_DIFFER] when only a restart
     * takes the document, else an error that changed nothing.
     */
    fun swapOutbounds(document: ByteArray): String
    fun listenRefused(): Boolean
    fun version(): String
    fun uplink(tag: String): Long
    fun downlink(tag: String): Long
    fun inboundUplink(tag: String): Long
    fun keyShare(): Int
    fun answers(tags: String, timeoutMillis: Int): Boolean
    fun resolverAnswers(tags: String, address: String, timeoutMillis: Int, datagram: Boolean): Boolean
    fun lookup(tags: String, name: String, address: String, timeoutMillis: Int): String
    fun explainRoute(name: String, addresses: String): String
    fun setConnectedSubnets(list: String): String
    /** What the DPI bypass did to the session's handshakes, as the wrapper's JSON. */
    fun bypassCounts(): String
    fun forgetBypassCounts()
}

internal object LibXrayCore : XrayCore {
    override fun registerDialerController(controller: DialerController): String = LibXray.registerDialerController(controller)
    override fun registerListenerController(controller: DialerController): String =
        LibXray.registerListenerController(controller)
    override fun initLogger(logger: Logger): String = LibXray.initLogger(logger)
    override fun runXray(directory: String, configPath: String, maxMemory: Long): String =
        LibXray.runXray(directory, configPath, maxMemory)
    override fun runXrayOnTun(
        directory: String,
        configPath: String,
        maxMemory: Long,
        descriptor: Int,
        mtu: Int,
        owner: FlowOwner?,
        namer: ProcessNamer?,
    ): String = LibXray.runXrayOnTun(directory, configPath, maxMemory, descriptor, mtu, owner, namer)
    override fun stopXray(): String = LibXray.stopXray()
    override fun swapOutbounds(document: ByteArray): String = LibXray.swapOutbounds(document)
    override fun listenRefused(): Boolean = LibXray.xrayListenRefused()
    override fun version(): String = LibXray.xrayVersion()
    override fun uplink(tag: String): Long = LibXray.xrayUplink(tag)
    override fun downlink(tag: String): Long = LibXray.xrayDownlink(tag)
    override fun inboundUplink(tag: String): Long = LibXray.xrayInboundUplink(tag)
    override fun keyShare(): Int = LibXray.xrayKeyShare()
    override fun answers(tags: String, timeoutMillis: Int): Boolean = LibXray.xrayAnswers(tags, timeoutMillis)
    override fun resolverAnswers(tags: String, address: String, timeoutMillis: Int, datagram: Boolean): Boolean =
        LibXray.xrayResolverAnswers(tags, address, timeoutMillis, datagram)
    override fun lookup(tags: String, name: String, address: String, timeoutMillis: Int): String =
        LibXray.xrayLookup(tags, name, address, timeoutMillis)
    override fun explainRoute(name: String, addresses: String): String = LibXray.explainRoute(name, addresses)
    override fun setConnectedSubnets(list: String): String = LibXray.setConnectedSubnets(list)
    override fun bypassCounts(): String = LibXray.xrayBypassCounts()
    override fun forgetBypassCounts() = LibXray.forgetXrayBypassCounts()
}

/** The WireGuard-family servers a core of this process is reached through, closed after it. */
internal fun interface EntryStarter {
    fun start(servers: List<RaisedHop>, protect: (Int) -> Boolean): AutoCloseable
}

internal object RouterEntryStarter : EntryStarter {
    override fun start(servers: List<RaisedHop>, protect: (Int) -> Boolean): AutoCloseable {
        val entry = Awgrouter.newChainEntry()
        for (server in servers) {
            val door = server.door
            entry.add(
                server.configuration, server.addresses, server.mtu,
                door?.port ?: 0, door?.user.orEmpty(), door?.password.orEmpty(),
            )
        }
        entry.start(Protector(protect))
        return AutoCloseable { entry.close() }
    }
}
