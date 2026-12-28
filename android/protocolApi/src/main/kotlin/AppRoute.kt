package io.verqis.client.protocol

import android.content.pm.PackageManager
import org.json.JSONObject

/** Why an app is kept off the network, as the route question names it. */
enum class AppBlockReason(val wire: String) {
    ALWAYS("always"),
    NETWORK("network"),

    /** Installed after «new apps without network» was switched on, and not listed yet. */
    NEW("new"),
}

/**
 * What a session does with the flows of one app, said beside the route of an address. The wire
 * form is the `app` object of the route answer, the same the desktop service writes.
 */
sealed interface AppRoute {
    fun toJson(): JSONObject

    /** Nothing to tell apps apart by: a proxy port takes whoever dials it. */
    data object Unjudged : AppRoute {
        override fun toJson(): JSONObject = JSONObject().put("verdict", "unjudged")
    }

    /** The other app of the same uid the verdict comes from, null where it is the app's own. */
    val owner: String? get() = null

    /** Left out of the interface by the per-app split: no flow of it reaches the session. */
    data class Bypass(override val owner: String? = null) : AppRoute {
        override fun toJson(): JSONObject = JSONObject().put("verdict", "bypass").putOpt("owner", owner)
    }

    data class Blocked(val reason: AppBlockReason, val on: BlockedOn?, override val owner: String? = null) : AppRoute {
        override fun toJson(): JSONObject = JSONObject().put("verdict", "blocked").put("reason", reason.wire)
            .putOpt("network", on?.wire).putOpt("owner", owner)
    }

    /**
     * In the interface, so the route of the address is its route. [on] names a block that does not hold
     * on the network under the tunnel now, [pausedUntil] one let through for a while.
     */
    data class Rules(val on: BlockedOn?, val pausedUntil: Long?, override val owner: String? = null) : AppRoute {
        override fun toJson(): JSONObject = JSONObject().put("verdict", "rules").putOpt("network", on?.wire)
            .putOpt("pausedUntil", pausedUntil).putOpt("owner", owner)
    }

    companion object {
        internal fun of(app: String, session: AppSession, packages: PackageManager): AppRoute {
            val spec = session.spec ?: return Unjudged
            val sharing = packages.sharingUid(packages.uidOf(app), app)
            val pausedUntil = sharing.mapNotNull(session.pauses::pausedUntil).minOrNull()
            return of(app, spec, session.guard?.judge(app), pausedUntil, sharing)
        }

        /**
         * [refusal] is the guard's verdict on a flow of [app], null where nothing refuses it or no guard stands.
         * The system takes the lists by uid, so an entry holds for every package [sharing] it.
         */
        internal fun of(
            app: String,
            spec: InterfaceSpec,
            refusal: Refusal?,
            pausedUntil: Long?,
            sharing: Collection<String> = listOf(app),
        ): AppRoute {
            val including = spec.includedApps.isNotEmpty()
            val list = if (including) spec.includedApps else spec.excludedApps
            val listed = if (app in list) app else sharing.firstOrNull { it in list }
            val other = listed.takeIf { it != app }
            if ((listed != null) != including) return Bypass(other)
            if (refusal is Refusal.Blocked) {
                val owner = refusal.owner
                val on = spec.blockedOn[owner]
                val reason = when {
                    owner !in spec.blockedApps -> AppBlockReason.NEW
                    on != null -> AppBlockReason.NETWORK
                    else -> AppBlockReason.ALWAYS
                }
                return Blocked(reason, on, owner.takeIf { it != app })
            }
            return Rules(sharing.firstNotNullOfOrNull { spec.blockedOn[it] }, pausedUntil, other)
        }
    }
}

/** What a live session judges apps by. A null [spec] is a session with no interface. */
class AppSession(val spec: InterfaceSpec?, val guard: FlowOwnerGuard?, val pauses: AppPauses)
