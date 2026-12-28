package io.verqis.client.service

import android.os.Bundle
import android.os.DeadObjectException
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import io.verqis.client.util.Log
import io.verqis.client.xray.CancellableProbe
import java.util.concurrent.CopyOnWriteArrayList

private const val TAG = "TunnelChannel"

/**
 * From the screen to the service. The ordinal is the number in `Message.what`: the order is a
 * contract shared with the screen's process, and new actions go at the end only.
 */
enum class ServiceAction {
    REGISTER_CLIENT,
    UNREGISTER_CLIENT,
    CONNECT,
    DISCONNECT,
    REQUEST_STATUS,
    NOTIFICATION_PERMISSION_GRANTED,
    SET_SAVE_LOGS,
    SEND_STATISTICS,
    PAUSE,
    PORT_HOPPING,
    DUAL_PATH,
    TRAFFIC_COVER,
    FORGET_AUTO_BYPASS,
    RETRY_SECOND_CHANNEL,
    EXPLAIN_ROUTE,
    RESUME,
    PROBE_XRAY,
    PROBE_RESOLVER,
    RECONFIGURE,
    COMPARE_RESOLVERS,
    RECENT_NAMES,
    HOLD_NETWORK_RULES,
    NETWORK_SERVERS,
    RECENT_SESSIONS,
    FORGET_APPS_LET_THROUGH,

    /** The [ServiceQuestion.XRAY] of [ChannelKeys.PROBE_REQUEST] its asker no longer waits for. */
    CANCEL_XRAY_PROBE,
    SERVER_CIRCLE,

    /** [ChannelKeys.SERVER_IDS] the window deleted: a session down that would come back to one forgets it. */
    FORGET_SERVERS,
    CHECK_RESOLVER,
    ADMIT_PROXY_GUEST,
    REVOKE_PROXY_GUEST,

    /** [ChannelKeys.SERVER_NAME_HIDDEN] as the streamer mode has it now. */
    HIDE_SERVER_NAME;

    companion object {
        fun of(what: Int): ServiceAction? = entries.getOrNull(what)
    }
}

/** From the service to the screen, numbered as [ServiceAction]. */
enum class ServiceEvent {
    STATUS_CHANGED,
    STATUS,
    STATISTICS,
    ERROR,
    ROUTE_EXPLAINED,
    XRAY_PROBED,
    RESOLVER_PROBED,
    RECONFIGURED,
    RESOLVERS_COMPARED,
    NAMES_READ,
    SESSIONS_READ,

    /** [ChannelKeys.SESSIONS] once a session closed, to every client: the window keeps it past this process. */
    SESSION_CLOSED,
    NETWORK_SERVERS_TAKEN,
    SERVER_CIRCLE_TAKEN,
    RESOLVER_CHECKED,
    PROXY_GUEST_ADMITTED,
    PROXY_GUEST_REVOKED;

    companion object {
        fun of(what: Int): ServiceEvent? = entries.getOrNull(what)
    }
}

/** A question the service answers by number. [requestKey] carries it there and back, the answer comes as [answer]. */
enum class ServiceQuestion(
    val action: ServiceAction,
    val answer: ServiceEvent,
    val requestKey: String
) {
    ROUTE(ServiceAction.EXPLAIN_ROUTE, ServiceEvent.ROUTE_EXPLAINED, ChannelKeys.ROUTE_REQUEST),
    XRAY(ServiceAction.PROBE_XRAY, ServiceEvent.XRAY_PROBED, ChannelKeys.PROBE_REQUEST),
    RESOLVER(ServiceAction.PROBE_RESOLVER, ServiceEvent.RESOLVER_PROBED, ChannelKeys.RESOLVER_REQUEST),
    RESOLVER_CHECK(ServiceAction.CHECK_RESOLVER, ServiceEvent.RESOLVER_CHECKED, ChannelKeys.RESOLVER_CHECK_REQUEST),
    NAMES(ServiceAction.RECENT_NAMES, ServiceEvent.NAMES_READ, ChannelKeys.NAMES_REQUEST),
    COMPARE(ServiceAction.COMPARE_RESOLVERS, ServiceEvent.RESOLVERS_COMPARED, ChannelKeys.COMPARE_REQUEST),
    RECONFIGURE(ServiceAction.RECONFIGURE, ServiceEvent.RECONFIGURED, ChannelKeys.RECONFIGURE_REQUEST),
    SESSIONS(ServiceAction.RECENT_SESSIONS, ServiceEvent.SESSIONS_READ, ChannelKeys.SESSIONS_REQUEST),
    NETWORK_SERVERS(ServiceAction.NETWORK_SERVERS, ServiceEvent.NETWORK_SERVERS_TAKEN, ChannelKeys.NETWORK_SERVERS_REQUEST),
    SERVER_CIRCLE(ServiceAction.SERVER_CIRCLE, ServiceEvent.SERVER_CIRCLE_TAKEN, ChannelKeys.SERVER_CIRCLE_REQUEST),
    PROXY_GUEST(ServiceAction.ADMIT_PROXY_GUEST, ServiceEvent.PROXY_GUEST_ADMITTED, ChannelKeys.PROXY_GUEST_REQUEST),
    PROXY_GUEST_END(ServiceAction.REVOKE_PROXY_GUEST, ServiceEvent.PROXY_GUEST_REVOKED, ChannelKeys.PROXY_GUEST_REQUEST);

    /** An answer with nothing in it yet but the number [asked] came with. */
    fun reply(asked: Bundle): Bundle = Bundle().apply { putInt(requestKey, asked.getInt(requestKey)) }

    companion object {
        fun answeredBy(event: ServiceEvent): ServiceQuestion? = entries.firstOrNull { it.answer == event }
    }
}

/** The `Bundle` keys of both directions. The probe keys and [ERROR] are shared with the XRay probe process. */
object ChannelKeys {
    const val CLIENT_NAME = "CLIENT_NAME"
    const val VPN_CONFIG = "VPN_CONFIG"

    /** Of a config sealed for the receiver. The start intent names it under the same key. */
    const val CONFIG_NAME = "CONFIG_NAME"
    const val BY_HAND = "BY_HAND"
    const val SWITCHING = "SWITCHING"
    const val NETWORK_SERVERS = "NETWORK_SERVERS"
    const val NETWORK_SERVERS_REQUEST = "networkServersRequest"

    /** False where no session up here took the servers: the window hands them to the session's owner again. */
    const val NETWORK_SERVERS_TAKEN = "networkServersTaken"
    const val SERVER_CIRCLE = "SERVER_CIRCLE"
    const val SERVER_CIRCLE_REQUEST = "serverCircleRequest"
    const val SERVER_CIRCLE_TAKEN = "serverCircleTaken"
    const val SERVER_IDS = "SERVER_IDS"
    const val SERVER_NAME_HIDDEN = "SERVER_NAME_HIDDEN"
    const val SAVE_LOGS = "SAVE_LOGS"
    const val SAVE_LOGS_UNTIL = "SAVE_LOGS_UNTIL"
    const val SAVE_LOGS_LIMIT = "SAVE_LOGS_LIMIT"
    const val SEND_STATISTICS = "SEND_STATISTICS"
    const val PAUSED_UNTIL = "PAUSED_UNTIL"

    /** What remains of a pause in a status: at least 1 while one holds, 0 without one. */
    const val PAUSE_LEFT = "PAUSE_LEFT"
    const val PORT_HOPPING = "PORT_HOPPING"
    const val DUAL_PATH = "dualPath"
    const val TRAFFIC_COVER_MODE = "TRAFFIC_COVER_MODE"
    const val TRAFFIC_COVER = "TRAFFIC_COVER"
    const val TRAFFIC_COVER_TARGETS = "TRAFFIC_COVER_TARGETS"
    const val AUTO_BYPASS_NAME = "AUTO_BYPASS_NAME"

    /** Blocked apps to the end of the pause the service gave them: untaken in a status, taken from the screen. */
    const val APPS_LET_THROUGH = "APPS_LET_THROUGH"

    const val ROUTE_REQUEST = "routeRequest"
    const val ROUTE_NAME = "routeName"
    const val ROUTE_ADDRESSES = "routeAddresses"
    const val ROUTE_APP = "routeApp"
    const val ROUTE_ANSWER = "routeAnswer"

    const val PROBE_REQUEST = "probeRequest"
    const val PROBE_DOCUMENTS = "probeDocuments"
    const val PROBE_TIMEOUT = "probeTimeout"
    const val PROBE_AT_ONCE = "probeAtOnce"
    const val PROBE_FREEZE_HOST = "probeFreezeHost"
    const val PROBE_DOORS = "probeDoors"
    const val PROBE_ANSWERS = "probeAnswers"

    const val RESOLVER_REQUEST = "resolverRequest"
    const val RESOLVER_ADDRESS = "resolverAddress"
    const val RESOLVER_DATAGRAM = "resolverDatagram"
    const val RESOLVER_ANSWERED = "resolverAnswered"

    const val RESOLVER_CHECK_REQUEST = "resolverCheckRequest"
    const val RESOLVER_CHECK_ADDRESS = "resolverCheckAddress"
    const val RESOLVER_CHECK_TRANSPORT = "resolverCheckTransport"
    const val RESOLVER_VERDICT = "resolverVerdict"

    const val NAMES_REQUEST = "namesRequest"
    const val NAMES = "names"

    const val COMPARE_REQUEST = "compareRequest"
    const val COMPARE_NAME = "compareName"
    const val COMPARE_RESOLVER = "compareResolver"
    const val COMPARE_ANSWER = "compareAnswer"

    const val RECONFIGURE_REQUEST = "reconfigureRequest"
    const val RECONFIGURE_CONFIG = "reconfigureConfig"
    const val RECONFIGURED = "reconfigured"
    const val RECONFIGURE_FLOWS_DROPPED = "reconfigureFlowsDropped"
    const val RECONFIGURE_WAITS_FOR = "reconfigureWaitsFor"

    const val SESSIONS_REQUEST = "sessionsRequest"

    /** [SessionHistory] as JSON, in the shape the desktop service sends. */
    const val SESSIONS = "sessions"

    const val ERROR = "ERROR"
    const val ERROR_CODE = "ERROR_CODE"

    const val CONNECTED_FOR = "CONNECTED_FOR"
    const val PROXY_LISTENING = "PROXY_LISTENING"
    const val PROXY_CLIENTS = "PROXY_CLIENTS"

    /** The invitations in force as three arrays of one length, absent where the port takes none. */
    const val PROXY_GUEST_IDS = "PROXY_GUEST_IDS"
    const val PROXY_GUEST_ENDS = "PROXY_GUEST_ENDS"
    const val PROXY_GUEST_LOCAL = "PROXY_GUEST_LOCAL"

    const val PROXY_GUEST_REQUEST = "proxyGuestRequest"
    const val PROXY_GUEST_ID = "proxyGuestId"
    const val PROXY_GUEST_USER = "proxyGuestUser"
    const val PROXY_GUEST_PASSWORD = "proxyGuestPassword"
    const val PROXY_GUEST_MILLIS = "proxyGuestMillis"
    const val PROXY_GUEST_LOCAL_NETWORK = "proxyGuestLocalNetwork"
    const val PROXY_GUEST_TAKEN = "proxyGuestTaken"
    const val ALWAYS_ON = "ALWAYS_ON"
    const val LOCKDOWN = "LOCKDOWN"
    const val DOWN_BY_RULE = "DOWN_BY_RULE"
    const val DOWN_FOR_PORTAL = "DOWN_FOR_PORTAL"
    const val STOP_ASKED = "STOP_ASKED"
    const val UNANSWERED = "UNANSWERED"
    const val STARVED = "STARVED"
    const val LOCAL_NETWORKS_BEHIND = "LOCAL_NETWORKS_BEHIND"
    const val APPS_BEHIND = "APPS_BEHIND"
    const val SESSION_SERVER_ID = "SESSION_SERVER_ID"
    const val SESSION_NAME = "SESSION_NAME"

    /** The server a network's rule moved the session from, empty while it stands there. */
    const val SESSION_BASE_SERVER_ID = "SESSION_BASE_SERVER_ID"

    /** The container of that server, which may be the session's own server entered another way. */
    const val SESSION_BASE_CONTAINER = "SESSION_BASE_CONTAINER"
    const val SESSION_MOVED_BY_NETWORK = "SESSION_MOVED_BY_NETWORK"
    const val SESSION_CONTAINER = "SESSION_CONTAINER"

    /** The config's `sessionTerms` as it stands there, for the window alone. */
    const val SESSION_TERMS = "SESSION_TERMS"
    const val SESSION_VARIANT = "SESSION_VARIANT"
    const val SESSION_PROTOCOL = "SESSION_PROTOCOL"
    const val SESSION_IPV6 = "SESSION_IPV6"
    const val SESSION_RESOLVER_ADDRESS = "SESSION_RESOLVER_ADDRESS"
    const val SESSION_RESOLVER_TRANSPORT = "SESSION_RESOLVER_TRANSPORT"
    const val SESSION_SYSTEM_DNS = "SESSION_SYSTEM_DNS"

    /** The session's name is its server's host or an address. A service older than the key sends nothing, read as no. */
    const val SESSION_NAME_IS_ADDRESS = "SESSION_NAME_IS_ADDRESS"
    const val CONFIG_DIGEST = "CONFIG_DIGEST"

    /** Tells one session from the next, across processes too. A hand-over names the one it takes over. */
    const val SESSION_ID = "SESSION_ID"

    /** The service a network's rule moved the session to: the screen talks to that one now. */
    const val SESSION_MOVED_TO = "SESSION_MOVED_TO"

    const val SCREEN_CLIENT = "Activity"
}

/**
 * What an XRay probe asks, for the session's process and the probes' own alike. An empty [freezeHost] asks no freeze.
 * With [doors] it asks how far a connection gets instead of a page, and the one document is greeted.
 */
data class XrayProbeRequest(
    val documents: List<String>,
    val timeoutMillis: Int,
    val atOnce: Int,
    val freezeHost: String,
    val doors: List<String>? = null
) {
    fun ask(probe: CancellableProbe): String =
        if (doors != null) probe.reach(doors, documents.firstOrNull().orEmpty(), timeoutMillis)
        else probe.run(documents, timeoutMillis, atOnce, freezeHost)

    fun putInto(bundle: Bundle): Bundle = bundle.apply {
        putStringArrayList(ChannelKeys.PROBE_DOCUMENTS, ArrayList(documents))
        putInt(ChannelKeys.PROBE_TIMEOUT, timeoutMillis)
        putInt(ChannelKeys.PROBE_AT_ONCE, atOnce)
        putString(ChannelKeys.PROBE_FREEZE_HOST, freezeHost)
        doors?.let { putStringArrayList(ChannelKeys.PROBE_DOORS, ArrayList(it)) }
    }

    companion object {
        fun of(bundle: Bundle) = XrayProbeRequest(
            bundle.getStringArrayList(ChannelKeys.PROBE_DOCUMENTS).orEmpty(),
            bundle.getInt(ChannelKeys.PROBE_TIMEOUT),
            bundle.getInt(ChannelKeys.PROBE_AT_ONCE),
            bundle.getString(ChannelKeys.PROBE_FREEZE_HOST).orEmpty(),
            bundle.getStringArrayList(ChannelKeys.PROBE_DOORS)
        )
    }
}

/**
 * Sends to one [Messenger] that may not be there yet or may have died. A dead one is forgotten
 * and reported through [onDead], any other failure through [onFailed]. Both are logged.
 */
class MessengerSender(
    private val name: String,
    messenger: Messenger? = null,
    private val onDead: () -> Unit = {},
    private val onFailed: () -> Unit = {}
) {
    @Volatile
    var messenger: Messenger? = messenger

    /** True when the message was handed to the messenger, false when there was nobody or it failed. */
    fun send(what: Int, data: Bundle? = null, replyTo: Messenger? = null): Boolean {
        val target = messenger ?: return false
        val message = Message.obtain(null, what).also {
            it.data = data
            it.replyTo = replyTo
        }
        return try {
            target.send(message)
            true
        } catch (e: DeadObjectException) {
            Log.w(TAG, "$name is gone")
            if (messenger === target) messenger = null
            onDead()
            false
        } catch (e: RemoteException) {
            Log.w(TAG, "Failed to send to $name: ${e.javaClass.simpleName}")
            onFailed()
            false
        }
    }

    fun send(event: ServiceEvent, data: Bundle? = null): Boolean = send(event.ordinal, data)

    fun send(action: ServiceAction, data: Bundle? = null, replyTo: Messenger? = null): Boolean =
        send(action.ordinal, data, replyTo)
}

/**
 * The clients a service broadcasts to, read from any thread. A client whose process died is
 * dropped as the binder tells its death, or by the send that found out first.
 */
class MessengerGroup(private val onRemoved: (name: String, messenger: Messenger) -> Unit = { _, _ -> }) {
    private inner class Member(val name: String, val messenger: Messenger) : IBinder.DeathRecipient {
        override fun binderDied() = drop(this)
    }

    private val members = CopyOnWriteArrayList<Member>()

    val names: List<String> get() = members.map { it.name }

    /** Registering the same [messenger] again replaces its entry. */
    fun add(name: String, messenger: Messenger) {
        remove(messenger)
        val member = Member(name, messenger)
        try {
            messenger.binder.linkToDeath(member, 0)
        } catch (e: RemoteException) {
            Log.w(TAG, "$name died before it registered")
            return
        }
        members += member
    }

    fun remove(messenger: Messenger) {
        members.filter { it.messenger == messenger }.forEach(::drop)
    }

    fun clear() {
        members.toList().forEach(::drop)
    }

    /** [data] is made once for them all, and not at all for nobody. */
    fun sendAll(event: ServiceEvent, data: () -> Bundle) {
        val listening = members.toList()
        if (listening.isEmpty()) return
        val made = data()
        listening.forEach { send(it, event, made) }
    }

    /** Through the client's entry where it is registered, so a dead one is dropped. Otherwise straight to [replyTo]. */
    fun answer(replyTo: Messenger, event: ServiceEvent, data: Bundle) {
        val member = members.firstOrNull { it.messenger == replyTo }
        if (member != null) {
            send(member, event, data)
        } else {
            MessengerSender("an unregistered client", replyTo).send(event, data)
        }
    }

    private fun send(member: Member, event: ServiceEvent, data: Bundle?) {
        MessengerSender(member.name, member.messenger, onDead = { drop(member) }).send(event, data)
    }

    private fun drop(member: Member) {
        if (!members.remove(member)) return
        member.messenger.binder.unlinkToDeath(member, 0)
        onRemoved(member.name, member.messenger)
    }
}
