package io.verqis.client

import android.app.Application
import android.content.Intent
import io.verqis.client.service.TunnelStateDocument
import kotlinx.serialization.Serializable

private const val TAG = "BootReturn"
private const val STORE_FILE_NAME = "autoConnect"

/** Sent instead of `BOOT_COMPLETED` by vendors with a quick boot. */
const val ACTION_QUICKBOOT_POWERON = "android.intent.action.QUICKBOOT_POWERON"
const val ACTION_HTC_QUICKBOOT_POWERON = "com.htc.intent.action.QUICKBOOT_POWERON"

/** Not `LOCKED_BOOT_COMPLETED`: the stores are credential-encrypted and unreadable before the first unlock. */
val BOOT_RETURN_ACTIONS: Set<String> = setOf(
    Intent.ACTION_BOOT_COMPLETED,
    ACTION_QUICKBOOT_POWERON,
    ACTION_HTC_QUICKBOOT_POWERON,
    Intent.ACTION_MY_PACKAGE_REPLACED
)

/** The app's autoconnect switch, which lives in Dart's preferences and is pushed here at every start and change. */
@Serializable
data class AutoConnect(val enabled: Boolean = false)

object AutoConnectStore {
    private val documents = ProtoStore(STORE_FILE_NAME, AutoConnect(), AutoConnect.serializer(), TAG)

    fun init(app: Application) = documents.init(app)

    suspend fun get(): AutoConnect = documents.get()

    /** Answers whether it was written. */
    suspend fun store(settings: AutoConnect): Boolean = documents.update { settings }
}

enum class BootReturn {
    RAISE,
    IGNORE,
    AUTO_CONNECT_OFF,
    NOT_WANTED,

    /** The system raises an always-on VPN itself, and a second start would race it. */
    ALWAYS_ON,

    /** Only an activity may ask for it, and nobody is there to answer. */
    NO_CONSENT
}

/**
 * A pause is a wish to be up later, so a tunnel paused when the device went down comes back too. [consented] is
 * the VPN consent, which a proxy session does not need.
 */
fun decideBootReturn(action: String?, autoConnect: Boolean, state: TunnelStateDocument, consented: Boolean): BootReturn =
    when {
        action !in BOOT_RETURN_ACTIONS -> BootReturn.IGNORE
        !autoConnect -> BootReturn.AUTO_CONNECT_OFF
        state.upWanted != true -> BootReturn.NOT_WANTED
        state.alwaysOn == true -> BootReturn.ALWAYS_ON
        !state.proxy && !consented -> BootReturn.NO_CONSENT
        else -> BootReturn.RAISE
    }
