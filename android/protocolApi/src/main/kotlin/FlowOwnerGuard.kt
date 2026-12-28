package io.verqis.client.protocol

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.system.OsConstants
import io.verqis.client.util.Log
import io.verqis.client.util.NetworkTransport
import org.json.JSONObject
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

private const val TAG = "FlowOwner"

/** What a session's strict split does, which the screen tells apart from what was asked. */
enum class StrictSplitState(val wire: String) {
    OFF(""),
    ACTIVE("active"),

    /** Asked for and not built: the owner of a connection cannot be named here. */
    UNSUPPORTED("unsupported"),

    /**
     * Built, but the system has named no flow's owner this session, as some firmware never does:
     * every listed app is refused. Said rather than lifted, which would hand out the server's address.
     */
    BLIND("blind"),
}

/** What a session does with the apps blocked outright, told apart from what was asked. */
enum class AppBlockState(val wire: String) {
    OFF(""),
    ACTIVE("active"),

    /** Asked for and not built: the owner of a connection cannot be named here. */
    UNSUPPORTED("unsupported"),
}

/** The one kind of network a blocked app is refused on, an app without one is refused on every network. */
enum class BlockedOn(val wire: String) {
    CELLULAR("cellular"),

    /** Ethernet counts: what is meant is the network that is not the carrier's. */
    WIFI("wifi");

    /** Refused unless the network is known to be the other kind, so one between networks or of neither kind is. */
    fun refusesOn(transport: NetworkTransport?): Boolean = when (this) {
        CELLULAR -> transport != NetworkTransport.WIFI && transport != NetworkTransport.ETHERNET
        WIFI -> transport != NetworkTransport.CELLULAR
    }

    companion object {
        fun ofWire(wire: String): BlockedOn? = entries.firstOrNull { it.wire == wire }
    }
}

/**
 * The apps a session keeps off the network, with the network each is kept off where it is only one, and
 * the moment after which an app installed is kept off too until the client lists it ([newSince]).
 */
data class BlockedApps(
    val apps: Set<String>,
    val on: Map<String, BlockedOn> = emptyMap(),
    val newSince: Long? = null,
) {
    /** [installedAt] is asked only of an unlisted owner while [newSince] is set, null names one never new. */
    fun refuses(owner: String, transport: NetworkTransport?, installedAt: (String) -> Long?): Boolean {
        if (owner in apps) return on[owner]?.refusesOn(transport) ?: true
        val since = newSince ?: return false
        return (installedAt(owner) ?: return false) > since
    }

    companion object {
        val NONE = BlockedApps(emptySet())

        /** Milliseconds of the wall clock, as `firstInstallTime` counts them. */
        const val NEW_SINCE_KEY = "blockNewAppsSince"
    }
}

/**
 * The blocked apps let through until a moment of the wall clock, from `blockedAppsUntil`. A session keeps
 * one and hands it every config it takes while up, so a pause given or taken back needs no new
 * interface: the interface holds a paused app all the same.
 */
class AppPauses(
    private val granted: () -> Map<String, Long> = { emptyMap() },
    private val now: () -> Long = System::currentTimeMillis,
) {
    @Volatile
    private var until: Map<String, Long> = emptyMap()

    fun take(config: JSONObject) {
        val entries = config.optJSONObject(CONFIG_KEY)
        until = entries?.keys()?.asSequence()?.associateWith { entries.optLong(it) }.orEmpty()
    }

    fun letsThrough(app: String): Boolean = pausedUntil(app) != null

    /** The moment [app] is blocked again, while it is let through by the config or by [granted]. */
    fun pausedUntil(app: String): Long? {
        val latest = maxOf(until[app] ?: 0L, granted()[app] ?: 0L)
        return latest.takeIf { now() < it }
    }

    companion object {
        const val CONFIG_KEY = "blockedAppsUntil"
    }
}

internal fun PackageManager.uidOf(app: String): Int? = try {
    getPackageUid(app, 0)
} catch (_: PackageManager.NameNotFoundException) {
    null
}

/** Every package of [uid], [app] alone where the system names none. */
internal fun PackageManager.sharingUid(uid: Int?, app: String): List<String> =
    uid?.let(::getPackagesForUid)?.toList().orEmpty().ifEmpty { listOf(app) }

enum class FlowAdmission {
    REFUSED,
    ADMITTED,

    /** A blocked app's flow the local network bypass takes: the engine keeps it past the tunnel or drops it. */
    ADMITTED_LOCALLY,
}

internal data class SplitList(val includeMode: Boolean, val apps: Set<String>)

internal sealed interface Refusal {
    data class Blocked(val owner: String) : Refusal
    data object StrictSplit : Refusal
}

/**
 * The flows the guard refused this session, by the blocked app that owned them and for the strict
 * split. Owned by the engine and handed to every guard it builds, so a rebuilt interface keeps
 * counting and only a new session starts over.
 */
class OwnerRefusals(private val firstRefused: (String) -> Unit = {}) {
    private val blocked = ConcurrentHashMap<String, AtomicLong>()
    private val strict = AtomicLong()
    private val lookups = AtomicLong()
    private val named = AtomicLong()

    internal fun note(refusal: Refusal) {
        when (refusal) {
            is Refusal.Blocked -> {
                val held = blocked[refusal.owner] ?: blocked.putIfAbsent(refusal.owner, AtomicLong(1))
                if (held == null) firstRefused(refusal.owner) else held.incrementAndGet()
            }
            Refusal.StrictSplit -> strict.incrementAndGet()
        }
    }

    /** Only the apps something was refused for. */
    fun blockedNow(): Map<String, Long> = blocked.mapValues { it.value.get() }

    fun strictSplitNow(): Long = strict.get()

    internal fun noteLookup(ownerNamed: Boolean) {
        lookups.incrementAndGet()
        if (ownerNamed) named.incrementAndGet()
    }

    /** Whether enough flows were asked about to tell firmware that names nobody from a quiet start. */
    fun ownersUnnamed(): Boolean = named.get() == 0L && lookups.get() >= UNNAMED_AFTER

    private companion object {
        const val UNNAMED_AFTER = 20L
    }
}

/**
 * Judges each new flow by its owning app, for strict split (amnezia-client#2457: an excluded app can force
 * traffic onto the interface with SO_BINDTODEVICE) and for blocked apps. A flow with no nameable owner is
 * refused only under a strict split, except DNS to the interface's resolvers, which is not held against the firmware.
 */
class FlowOwnerGuard private constructor(
    private val lookup: FlowOwners,
    private val packages: PackageManager,
    private val split: SplitList?,
    private val blocked: BlockedApps,
    private val exemptTargets: Set<InetAddress>,
    private val refusals: OwnerRefusals,
    private val pauses: AppPauses,
    private val transport: () -> NetworkTransport?,
) {
    /** By uid and package, until [forgetInstall]. */
    private val installTimes = ConcurrentHashMap<String, Long>()

    /** Whether what names no owner is refused, which only a strict split asks for. */
    val strict: Boolean get() = split != null

    /** [local] is whether the local network bypass takes the flow, as the engine's own rules decide it. */
    fun admit(
        network: String,
        sourceIP: String,
        sourcePort: Long,
        targetIP: String,
        targetPort: Long,
        local: Boolean,
    ): FlowAdmission {
        val target = runCatching { InetAddress.getByName(targetIP) }.getOrNull()
        val protocol = FlowOwners.protocolOf(network) ?: return FlowAdmission.ADMITTED
        val question = target != null && target in exemptTargets && asksForNames(protocol, targetPort)

        val source = runCatching { InetAddress.getByName(sourceIP) }.getOrNull() ?: return unnamed(question)
        if (target == null) return unnamed(question)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return unnamed(question)

        val uid = lookup.uidOf(protocol, source, sourcePort, target, targetPort)
        if (uid != null || !question) refusals.noteLookup(ownerNamed = uid != null)
        if (uid == null) return unnamed(question)

        val owners = lookup.packagesOf(uid)
        if (owners.isEmpty()) return unnamed(question)
        val refusal = verdict(owners, split, blocked, pauses, transport()) { installedAt(uid, it) }
            ?: return FlowAdmission.ADMITTED
        if (local && refusal is Refusal.Blocked && splitRefusal(owners, split) == null) return FlowAdmission.ADMITTED_LOCALLY
        refusals.note(refusal)
        return FlowAdmission.REFUSED
    }

    /** How a flow of [app] would be judged now, by every package of its uid, as a flow's owner is. */
    internal fun judge(app: String): Refusal? {
        val uid = packages.uidOf(app)
        return verdict(packages.sharingUid(uid, app), split, blocked, pauses, transport()) { owner ->
            if (uid != null) installedAt(uid, owner) else firstInstalled(owner)
        }
    }

    internal fun forgetInstall(app: String) {
        installTimes.keys.removeAll { it.substringAfter('/') == app }
    }

    private fun installedAt(uid: Int, app: String): Long? =
        installTimes.getOrPut("$uid/$app") { firstInstalled(app) ?: NEVER_NEW }.takeIf { it != NEVER_NEW }

    /** Null for the firmware's own: an update of the system brings its apps without anyone installing them. */
    private fun firstInstalled(app: String): Long? {
        val info = try {
            packages.getPackageInfo(app, 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return null
        }
        val system = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
        return info.firstInstallTime.takeIf { (info.applicationInfo?.flags ?: 0) and system == 0 }
    }

    /** A flow with no nameable owner: refused only under a strict split, never a [question] to the resolver. */
    private fun unnamed(question: Boolean): FlowAdmission {
        if (!strict || question) return FlowAdmission.ADMITTED
        refusals.note(Refusal.StrictSplit)
        return FlowAdmission.REFUSED
    }

    /** Counts what repeats for every flow, and lets it be said at most once per [everyMs]. */
    internal class Tally(private val everyMs: Long, private val now: () -> Long) {
        private var saidAt: Long? = null
        private var since = 0

        /** How many came since it was last said, or null while it is not to be said again yet. */
        @Synchronized
        fun note(): Int? {
            since++
            val at = now()
            saidAt?.let { if (at - it < everyMs) return null }
            saidAt = at
            return since.also { since = 0 }
        }
    }

    /** The guard, or null where nothing is gated, and what each policy asked for came to. */
    data class Built(
        val guard: FlowOwnerGuard?,
        val strictSplit: StrictSplitState,
        val appBlock: AppBlockState,
    )

    companion object {
        private const val NEVER_NEW = -1L

        /**
         * Plain DNS either way, and DNS over TLS, which the system's opportunistic Private DNS tries
         * on the same resolvers. Any other port on them is an ordinary flow.
         */
        internal fun asksForNames(protocol: Int, port: Long): Boolean =
            port == 53L || (port == 853L && protocol == OsConstants.IPPROTO_TCP)

        /**
         * A blocked owner is refused whatever the split says. A uid shared by several apps counts each. One
         * blocked on the other kind of network, or paused, goes on to the split: the interface took it in.
         */
        internal fun verdict(
            owners: Collection<String>,
            split: SplitList?,
            blocked: BlockedApps,
            pauses: AppPauses,
            transport: NetworkTransport?,
            installedAt: (String) -> Long? = { null },
        ): Refusal? {
            owners.firstOrNull { blocked.refuses(it, transport, installedAt) && !pauses.letsThrough(it) }
                ?.let { return Refusal.Blocked(it) }
            return splitRefusal(owners, split)
        }

        private fun splitRefusal(owners: Collection<String>, split: SplitList?): Refusal? {
            val list = split ?: return null
            val listed = owners.any { it in list.apps }
            return if (listed == list.includeMode) null else Refusal.StrictSplit
        }

        /** The config key the client writes the strict switch under, true unless it says otherwise. */
        const val CONFIG_KEY = "strictSplitTunnel"

        /**
         * Builds the guard where a strict split is on with a per-app split in force, or apps are blocked.
         * The owner lookup needs API 29, below it nothing is built and the session reports that.
         */
        fun forConfig(
            context: Context,
            strictEnabled: Boolean,
            spec: InterfaceSpec,
            exemptTargets: Set<InetAddress>,
            refusals: OwnerRefusals,
            pauses: AppPauses,
            transport: () -> NetworkTransport?,
        ): Built {
            val includeMode = spec.includedApps.isNotEmpty()
            val apps = if (includeMode) spec.includedApps else spec.excludedApps
            val split = SplitList(includeMode, apps).takeIf { strictEnabled && apps.isNotEmpty() }
            val blocked = spec.blocked
            val blocks = blocked.apps.isNotEmpty() || blocked.newSince != null
            if (split == null && !blocks) return Built(null, StrictSplitState.OFF, AppBlockState.OFF)

            val unsupported = Built(
                null,
                if (split != null) StrictSplitState.UNSUPPORTED else StrictSplitState.OFF,
                if (blocks) AppBlockState.UNSUPPORTED else AppBlockState.OFF,
            )
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                Log.w(TAG, "Judging flows by their owner needs Android 10; neither a strict split nor blocked apps act")
                return unsupported
            }
            val lookup = FlowOwners.of(context) ?: return unsupported
            return Built(
                FlowOwnerGuard(
                    lookup, context.packageManager, split, blocked, exemptTargets, refusals, pauses, transport,
                ),
                if (split != null) StrictSplitState.ACTIVE else StrictSplitState.OFF,
                if (blocks) AppBlockState.ACTIVE else AppBlockState.OFF,
            )
        }
    }
}
