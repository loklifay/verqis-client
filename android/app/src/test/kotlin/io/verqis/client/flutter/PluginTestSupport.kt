package io.verqis.client.flutter

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.FlutterException
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.PluginRegistry
import io.flutter.plugin.common.StandardMethodCodec
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.ServiceAction
import io.verqis.client.service.ServiceEvent
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.capabilities
import io.verqis.client.service.idle
import java.nio.ByteBuffer
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment

/** One event a stream sent to Dart. */
internal sealed interface StreamEvent {
    data class Value(val value: Any?) : StreamEvent

    data class Failure(val code: String, val message: String?) : StreamEvent
}

/** The engine's side of the channels: decodes what the plugins send and plays Dart's listen and cancel. */
internal class FakeMessenger : BinaryMessenger {
    private val handlers = mutableMapOf<String, BinaryMessenger.BinaryMessageHandler>()
    private val sent = mutableMapOf<String, MutableList<StreamEvent>>()

    override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

    override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
        val envelope = message ?: return
        envelope.rewind()
        val event = try {
            StreamEvent.Value(StandardMethodCodec.INSTANCE.decodeEnvelope(envelope))
        } catch (e: FlutterException) {
            StreamEvent.Failure(e.code, e.message)
        }
        sent.getOrPut(channel) { mutableListOf() } += event
    }

    override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {
        if (handler == null) handlers.remove(channel) else handlers[channel] = handler
    }

    fun handles(channel: String): Boolean = channel in handlers

    fun listen(channel: String) = call(channel, "listen")

    fun cancel(channel: String) = call(channel, "cancel")

    private fun call(channel: String, method: String) {
        val handler = checkNotNull(handlers[channel]) { "Nothing handles $channel" }
        val message = StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall(method, null))
        message.rewind()
        handler.onMessage(message) {}
        idle()
    }

    fun events(channel: String): List<StreamEvent> = sent[channel].orEmpty().toList()

    fun clear(channel: String) {
        sent.remove(channel)
    }
}

/** One message a fake service got, copied: the framework recycles the original. */
internal class Sent(val action: ServiceAction?, val data: Bundle, val replyTo: Messenger?)

/** A service process: records what the channel sends and answers through the registered client. */
internal class FakeService(val owner: ServiceOwner) {
    val received = CopyOnWriteArrayList<Sent>()
    private val messenger = Messenger(Handler(Looper.getMainLooper()) { message ->
        received += Sent(ServiceAction.of(message.what), Bundle(message.data), message.replyTo)
        true
    })
    private val death = DyingBinder(messenger.binder)

    /** Through a proxy, as across processes, so the process can die under a sender. */
    val binder: IBinder get() = death

    fun dieUnderSenders() {
        death.dead = true
    }

    fun refuseParcelsOver(bytes: Int) {
        death.refusedOver = bytes
    }

    fun refuseNext(count: Int) {
        death.refusedNext = count
    }

    fun actions(): List<ServiceAction?> = received.map { it.action }

    fun sent(action: ServiceAction): List<Bundle> = received.filter { it.action == action }.map { it.data }

    val client: Messenger
        get() = checkNotNull(received.lastOrNull { it.action == ServiceAction.REGISTER_CLIENT }?.replyTo) { "Nobody registered" }

    fun reply(event: ServiceEvent, data: Bundle? = null, to: Messenger = client) {
        to.send(Message.obtain(null, event.ordinal).also { it.data = data })
        idle()
    }

    fun status(state: TunnelState, fill: Bundle.() -> Unit = {}) =
        reply(ServiceEvent.STATUS_CHANGED, Bundle().apply {
            state.putInto(this)
            fill()
        })

    fun error(code: String?, text: String = "It failed") =
        reply(ServiceEvent.ERROR, Bundle().apply {
            putString(ChannelKeys.ERROR, text)
            code?.let { putString(ChannelKeys.ERROR_CODE, it) }
        })

    fun clear() = received.clear()
}

/**
 * The system's bindings. A bind without auto-create to a service that does not run answers
 * nothing, which Robolectric's own `bindService` cannot express.
 */
internal class FakeServiceBinder : ServiceBinder {
    class Bound(val owner: ServiceOwner, val connection: ServiceConnection, val flags: Int)

    val bound = mutableListOf<Bound>()
    val history = mutableListOf<Bound>()
    val running = mutableMapOf<ServiceOwner, FakeService>()
    val refused = mutableSetOf<ServiceOwner>()

    override fun bind(owner: ServiceOwner, connection: ServiceConnection, flags: Int): Boolean {
        val binding = Bound(owner, connection, flags)
        history += binding
        if (owner in refused) return false
        bound += binding
        val service = running[owner]
        if (service != null) {
            Handler(Looper.getMainLooper()).post { connectIfBound(binding, service) }
        }
        return true
    }

    override fun unbind(connection: ServiceConnection) {
        if (!bound.removeAll { it.connection === connection }) throw IllegalArgumentException("Service not registered")
    }

    fun flagsOf(owner: ServiceOwner): Int? = bound.firstOrNull { it.owner == owner }?.flags

    fun owners(): Set<ServiceOwner> = bound.map { it.owner }.toSet()

    /** The service starts: whoever is bound to it hears it. */
    fun run(service: FakeService) {
        running[service.owner] = service
        bound.filter { it.owner == service.owner }.forEach { connectIfBound(it, service) }
        idle()
    }

    /** Its process dies. */
    fun kill(owner: ServiceOwner) {
        running.remove(owner)
        bound.filter { it.owner == owner }.forEach { it.connection.onServiceDisconnected(component(owner)) }
        idle()
    }

    fun bindingDied(owner: ServiceOwner) {
        bound.filter { it.owner == owner }.forEach { it.connection.onBindingDied(component(owner)) }
        idle()
    }

    private fun connectIfBound(binding: Bound, service: FakeService) {
        if (binding in bound) binding.connection.onServiceConnected(component(binding.owner), service.binder)
    }

    private fun component(owner: ServiceOwner) = ComponentName(RuntimeEnvironment.getApplication(), owner.serviceClass)
}

/** A window of the embedding: hands results to the listeners the plugins added. */
internal class FakeWindow(private val window: Activity) : ActivityPluginBinding {
    val resultListeners = mutableListOf<PluginRegistry.ActivityResultListener>()
    val permissionListeners = mutableListOf<PluginRegistry.RequestPermissionsResultListener>()

    override fun getActivity(): Activity = window

    override fun getLifecycle(): Any = Any()

    override fun addRequestPermissionsResultListener(listener: PluginRegistry.RequestPermissionsResultListener) {
        permissionListeners += listener
    }

    override fun removeRequestPermissionsResultListener(listener: PluginRegistry.RequestPermissionsResultListener) {
        permissionListeners -= listener
    }

    override fun addActivityResultListener(listener: PluginRegistry.ActivityResultListener) {
        resultListeners += listener
    }

    override fun removeActivityResultListener(listener: PluginRegistry.ActivityResultListener) {
        resultListeners -= listener
    }

    override fun addOnNewIntentListener(listener: PluginRegistry.NewIntentListener) = Unit

    override fun removeOnNewIntentListener(listener: PluginRegistry.NewIntentListener) = Unit

    override fun addOnUserLeaveHintListener(listener: PluginRegistry.UserLeaveHintListener) = Unit

    override fun removeOnUserLeaveHintListener(listener: PluginRegistry.UserLeaveHintListener) = Unit

    override fun addOnWindowFocusChangedListener(listener: PluginRegistry.WindowFocusChangedListener) = Unit

    override fun removeOnWindowFocusChangedListener(listener: PluginRegistry.WindowFocusChangedListener) = Unit

    override fun addOnSaveStateListener(listener: ActivityPluginBinding.OnSaveInstanceStateListener) = Unit

    override fun removeOnSaveStateListener(listener: ActivityPluginBinding.OnSaveInstanceStateListener) = Unit

    /** Whether a listener took the result. */
    fun result(requestCode: Int, resultCode: Int): Boolean {
        val taken = resultListeners.toList().any { it.onActivityResult(requestCode, resultCode, null) }
        idle()
        return taken
    }

    fun permissions(requestCode: Int, permissions: Array<String>, results: IntArray): Boolean {
        val taken = permissionListeners.toList().any { it.onRequestPermissionsResult(requestCode, permissions, results) }
        idle()
        return taken
    }

    companion object {
        fun create(): FakeWindow = FakeWindow(Robolectric.buildActivity(Activity::class.java).setup().get())
    }
}

/** A suspend call made as the pigeon handler makes it: on the main dispatcher, never cancelled. */
internal class Call<T>(block: suspend () -> T) {
    @Volatile
    var outcome: Result<T>? = null
        private set

    val job: Job = CoroutineScope(Dispatchers.Main).launch { outcome = runCatching { block() } }

    init {
        idle()
    }

    val done: Boolean get() = outcome != null

    val value: T get() = checkNotNull(outcome) { "The call has not ended" }.getOrThrow()

    /** The code of the [io.verqis.client.flutter.pigeon.FlutterError] it failed with. */
    val errorCode: String?
        get() = (checkNotNull(outcome) { "The call has not ended" }.exceptionOrNull() as? io.verqis.client.flutter.pigeon.FlutterError)?.code

    val errorMessage: String?
        get() = checkNotNull(outcome) { "The call has not ended" }.exceptionOrNull()?.message
}

/** Holds what is sent to it until [release], as a slow keystore holds the seal. */
internal class HeldDispatcher : CoroutineDispatcher() {
    private val held = mutableListOf<Runnable>()

    override fun dispatch(context: CoroutineContext, block: Runnable) {
        held += block
    }

    fun release() {
        val waiting = held.toList()
        held.clear()
        waiting.forEach(Runnable::run)
    }
}

/** Wi-Fi or the mobile network, metered either way. */
internal fun capabilities(validated: Boolean = true, portal: Boolean = false, wifi: Boolean = true): NetworkCapabilities =
    capabilities(validated, portal, wifi, cellular = !wifi, metered = true)

internal fun Context.connectivity(): ConnectivityManager = getSystemService(ConnectivityManager::class.java)
