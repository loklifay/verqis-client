package io.verqis.client.flutter

import android.app.Application
import android.content.Intent
import android.os.Bundle
import android.os.DeadObjectException
import android.os.IBinder
import android.os.IInterface
import android.os.Parcel
import android.os.TransactionTooLargeException
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.idle
import java.io.FileDescriptor
import kotlinx.coroutines.Dispatchers
import org.junit.After
import org.junit.Before
import org.robolectric.RuntimeEnvironment
import org.robolectric.shadows.ShadowLog
import org.robolectric.shadows.ShadowVpnService

internal const val AWG_CONFIG = """{"protocol":"awg","description":"Test"}"""
internal const val XRAY_CONFIG = """{"protocol":"xray","description":"Test"}"""
internal const val PORT_CONFIG = """{"protocol":"awg","description":"Test","proxy":{"mode":"loopback","port":1080}}"""

/**
 * A service binder that starts throwing [DeadObjectException] once its process is declared dead,
 * and [TransactionTooLargeException] for a parcel over [refusedOver], as a live process does.
 */
internal class DyingBinder(private val alive: IBinder) : IBinder {
    @Volatile
    var dead = false

    @Volatile
    var refusedOver = Int.MAX_VALUE

    /** Transactions refused from now on, whatever their size. */
    @Volatile
    var refusedNext = 0

    override fun getInterfaceDescriptor(): String? = alive.interfaceDescriptor
    override fun pingBinder(): Boolean = !dead
    override fun isBinderAlive(): Boolean = !dead
    override fun queryLocalInterface(descriptor: String): IInterface? = null
    override fun dump(fd: FileDescriptor, args: Array<out String>?) {}
    override fun dumpAsync(fd: FileDescriptor, args: Array<out String>?) {}

    override fun transact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
        if (dead) throw DeadObjectException()
        if (data.dataSize() > refusedOver) throw TransactionTooLargeException()
        if (refusedNext > 0) {
            refusedNext--
            throw TransactionTooLargeException()
        }
        return alive.transact(code, data, reply, flags)
    }

    override fun linkToDeath(recipient: IBinder.DeathRecipient, flags: Int) {}
    override fun unlinkToDeath(recipient: IBinder.DeathRecipient, flags: Int): Boolean = false
}

/** The tunnel channel attached to fake services, a fake engine and, where asked, a fake window. */
internal class TunnelHarness {
    val app: Application = RuntimeEnvironment.getApplication()
    val messenger = FakeMessenger()
    val system = FakeServiceBinder()
    val services = ServiceOwner.entries.associateWith(::FakeService)
    val starts = mutableListOf<Pair<ServiceOwner, Intent>>()

    /** Services told to stop by intent, with whether the stop was a switch. */
    val stops = mutableListOf<Pair<ServiceOwner, Boolean>>()

    /** Robolectric's `startForegroundService` never refuses. */
    var startRefused = false

    /** A started service creates itself and connects, off a test lets it connect when it wants. */
    var startConnects = true
    var now = 1_000_000L
    private var engine: FlutterPlugin.FlutterPluginBinding? = null

    val plugin = TunnelPlugin().also { plugin ->
        plugin.binder = system
        plugin.startOwner = { _, owner, extras ->
            starts += owner to Intent().apply(extras)
            if (!startRefused && startConnects) system.running[owner] = services.getValue(owner)
            !startRefused
        }
        plugin.stopOwner = { _, owner, switching -> stops += owner to switching }
        plugin.wallClock = { now }
        plugin.sealing = Dispatchers.Unconfined
    }

    val awg: FakeService get() = services.getValue(ServiceOwner.AWG)
    val xray: FakeService get() = services.getValue(ServiceOwner.XRAY)

    /** Without [connect], a running service's connection waits on the main looper. */
    fun attach(connect: Boolean = true) {
        val binding = PluginBindings.of(app, messenger)
        engine = binding
        plugin.onAttachedToEngine(binding)
        if (connect) idle()
    }

    fun detach() {
        val binding = engine ?: return
        engine = null
        plugin.onDetachedFromEngine(binding)
        idle()
    }

    fun window(): FakeWindow = FakeWindow.create().also {
        plugin.onAttachedToActivity(it)
        idle()
    }

    /** The channel open with [service] running, which it attaches to. */
    fun attachedTo(service: FakeService) {
        system.running[service.owner] = service
        attach()
    }

    fun listen() = messenger.listen(STATE_CHANNEL)

    fun events(): List<StreamEvent> = messenger.events(STATE_CHANNEL)

    fun statuses(): List<Map<*, *>> = events().mapNotNull { (it as? StreamEvent.Value)?.value as? Map<*, *> }

    fun lastStatus(): Map<*, *> = statuses().last()

    fun <T> call(block: suspend TunnelPlugin.() -> T): Call<T> = Call { plugin.block() }
}

internal fun TunnelState.status(connectedFor: Long = 0L, fill: Bundle.() -> Unit = {}): Bundle = Bundle().apply {
    putInto(this)
    putLong(ChannelKeys.CONNECTED_FOR, connectedFor)
    fill()
}

internal abstract class TunnelPluginTest {
    protected lateinit var harness: TunnelHarness

    @Before
    fun setUpChannel() {
        ShadowLog.stream = System.out
        ShadowVpnService.setPrepareResult(null)
        harness = TunnelHarness()
    }

    @After
    fun tearDownChannel() {
        harness.detach()
        ShadowVpnService.setPrepareResult(null)
    }

    protected fun needConsent() = ShadowVpnService.setPrepareResult(Intent("android.net.vpn.SETUP_VPN"))
}
