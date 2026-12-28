package io.verqis.client

import android.app.Application
import android.content.Context
import android.content.Intent
import io.verqis.client.ProtoStore
import io.verqis.client.util.Log
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.Serializable
import io.verqis.client.protocol.TunnelState

private const val TAG = "ExternalControl"
private const val STORE_FILE_NAME = "externalControl"

/** Under the application id: permission names are device-wide, and the debug build suffixes the id. */
val Context.externalControlPermission: String
    get() = "$packageName.permission.CONTROL"

/** Followed by the command's word, the same as in the app's `verqis://` links. */
const val ACTION_EXTERNAL_PREFIX = "io.verqis.client.action.external."
const val ACTION_EXTERNAL_CONNECT = "${ACTION_EXTERNAL_PREFIX}connect"
const val ACTION_EXTERNAL_DISCONNECT = "${ACTION_EXTERNAL_PREFIX}disconnect"
const val ACTION_EXTERNAL_TOGGLE = "${ACTION_EXTERNAL_PREFIX}toggle"
const val ACTION_EXTERNAL_STATE = "${ACTION_EXTERNAL_PREFIX}state"

const val EXTRA_SECRET = "secret"
const val EXTRA_STATE = "state"
const val EXTRA_ERROR = "error"

/**
 * Locale's plugin protocol, spoken by Tasker and MacroDroid: the host keeps the
 * [LOCALE_EXTRA_BUNDLE] our edit screen returns and hands it back on every firing and query.
 */
const val LOCALE_ACTION_EDIT_SETTING = "com.twofortyfouram.locale.intent.action.EDIT_SETTING"
const val LOCALE_ACTION_FIRE_SETTING = "com.twofortyfouram.locale.intent.action.FIRE_SETTING"
const val LOCALE_ACTION_EDIT_CONDITION = "com.twofortyfouram.locale.intent.action.EDIT_CONDITION"
const val LOCALE_ACTION_QUERY_CONDITION = "com.twofortyfouram.locale.intent.action.QUERY_CONDITION"
const val LOCALE_ACTION_REQUEST_QUERY = "com.twofortyfouram.locale.intent.action.REQUEST_QUERY"
const val LOCALE_EXTRA_BUNDLE = "com.twofortyfouram.locale.intent.extra.BUNDLE"
const val LOCALE_EXTRA_BLURB = "com.twofortyfouram.locale.intent.extra.BLURB"
const val LOCALE_EXTRA_ACTIVITY = "com.twofortyfouram.locale.intent.extra.ACTIVITY"
const val LOCALE_RESULT_SATISFIED = 16
const val LOCALE_RESULT_UNSATISFIED = 17
const val LOCALE_RESULT_UNKNOWN = 18

/** One of the three external actions above. */
const val PLUGIN_KEY_ACTION = "action"

/**
 * Tasker's extension: an ordered [LOCALE_ACTION_FIRE_SETTING] reads the result code and variables
 * back. Its completion intent goes unanswered: the sender writes it and we would send it as our own.
 */
const val TASKER_EXTRA_HOST_CAPABILITIES = "net.dinglisch.android.tasker.extras.HOST_CAPABILITIES"
const val TASKER_EXTRA_VARIABLES = "net.dinglisch.android.tasker.extras.VARIABLES"
const val TASKER_EXTRA_RELEVANT_VARIABLES = "net.dinglisch.android.tasker.RELEVANT_VARIABLES"
const val TASKER_CAPABILITY_RETURN_VARIABLES = 2
const val TASKER_CAPABILITY_RELEVANT_VARIABLES = 16
const val TASKER_RESULT_OK = -1
const val TASKER_RESULT_FAILED = 2

/** Lower case: Tasker takes nothing but local variables from a plugin. */
const val PLUGIN_VARIABLE_RESULT = "%verqis_result"
const val PLUGIN_RESULT_DONE = "done"

/**
 * Not `SharedPreferences`: the receiver and the tunnel run in different processes, and
 * `MODE_MULTI_PROCESS` is broken.
 */
@Serializable
data class ExternalControl(val enabled: Boolean = false, val secret: String = "") {
    companion object {
        val disabled: ExternalControl = ExternalControl()
    }
}

object ExternalControlStore {
    private val documents = ProtoStore(
        STORE_FILE_NAME,
        ExternalControl.disabled,
        ExternalControl.serializer(),
        TAG
    )

    fun init(app: Application) = documents.init(app)

    fun dataFlow(): Flow<ExternalControl> = documents.dataFlow()

    suspend fun get(): ExternalControl = documents.get()

    /** Answers whether the settings were written. */
    suspend fun store(settings: ExternalControl): Boolean = documents.update { settings }
}

/** The commands the app's model gives the plugin, as `external_commands.json` lists them. */
enum class ExternalCommand(val action: String) {
    CONNECT(ACTION_EXTERNAL_CONNECT),
    DISCONNECT(ACTION_EXTERNAL_DISCONNECT),
    TOGGLE(ACTION_EXTERNAL_TOGGLE)
}

/**
 * [tellsState] is false for «not entitled to ask»: whoever wants the answer's permission can
 * declare it, so naming the state would hand it to the sender just turned away.
 */
enum class ExternalRefusal(val wireName: String, val tellsState: Boolean) {
    DISABLED("disabled", tellsState = false),
    SECRET("secret", tellsState = false),
    PERMISSION("permission", tellsState = true),
    NO_CONFIG("no_config", tellsState = true),
    START_REFUSED("start_refused", tellsState = true),

    /** The plugin action threw, possibly before the secret was checked, or a toggle could not read the state. */
    FAILED("failed", tellsState = false)
}

/**
 * The package name always goes beside the label: an application chooses its own label, and one
 * calling itself «Tasker» would otherwise be shown as Tasker on the screen that hands it the secret.
 */
fun recipientOf(label: String, packageName: String): String =
    if (label == packageName) packageName else "$label ($packageName)"

/** Pure, so the decision, which is the whole security of this feature, is testable on the JVM. */
sealed interface ExternalDecision {
    data class Run(val command: ExternalCommand) : ExternalDecision

    data class Refuse(val reason: ExternalRefusal) : ExternalDecision

    /** Silence rather than a refusal. */
    data object Ignore : ExternalDecision
}

fun decideExternal(
    action: String?,
    secret: String?,
    settings: ExternalControl
): ExternalDecision {
    val command = ExternalCommand.entries.find { it.action == action } ?: return ExternalDecision.Ignore
    if (!settings.enabled) return ExternalDecision.Refuse(ExternalRefusal.DISABLED)
    if (!settings.accepts(secret)) return ExternalDecision.Refuse(ExternalRefusal.SECRET)
    return ExternalDecision.Run(command)
}

// An empty secret here would accept a sender that only guessed the action.
private fun ExternalControl.accepts(given: String?): Boolean =
    secret.isNotEmpty() && constantTimeEquals(secret, given)

/** Nothing here limits how many attempts an application may make. */
private fun constantTimeEquals(expected: String, given: String?): Boolean {
    if (given == null || given.length != expected.length) return false
    var difference = 0
    for (index in expected.indices) {
        difference = difference or (expected[index].code xor given[index].code)
    }
    return difference == 0
}

/** The variable is set on success too, or a task firing twice reads the first refusal. */
data class PluginResult(val code: Int, val variables: Map<String, String>)

fun pluginResultOf(decision: ExternalDecision): PluginResult = when (decision) {
    is ExternalDecision.Run ->
        PluginResult(TASKER_RESULT_OK, mapOf(PLUGIN_VARIABLE_RESULT to PLUGIN_RESULT_DONE))

    is ExternalDecision.Refuse ->
        PluginResult(TASKER_RESULT_FAILED, mapOf(PLUGIN_VARIABLE_RESULT to decision.reason.wireName))

    is ExternalDecision.Ignore -> PluginResult(TASKER_RESULT_FAILED, emptyMap())
}

enum class ExternalCondition(val state: TunnelState) {
    CONNECTED(TunnelState.CONNECTED),
    DISCONNECTED(TunnelState.DISCONNECTED);

    val wireName: String get() = state.wire

    companion object {
        fun of(wireName: String?): ExternalCondition? = entries.find { it.wireName == wireName }
    }
}

/**
 * Guarded like a command. Unknown rather than unsatisfied, so a refusal does not read as
 * «down». A state on its way somewhere satisfies neither.
 */
fun answerCondition(
    condition: String?,
    secret: String?,
    settings: ExternalControl,
    state: TunnelState
): Int {
    val wanted = ExternalCondition.of(condition) ?: return LOCALE_RESULT_UNKNOWN
    if (!settings.enabled || !settings.accepts(secret)) return LOCALE_RESULT_UNKNOWN
    return if (state == wanted.state) LOCALE_RESULT_SATISFIED else LOCALE_RESULT_UNSATISFIED
}

fun toggleOf(state: TunnelState): ExternalCommand = when (state) {
    TunnelState.CONNECTED, TunnelState.CONNECTING, TunnelState.RECONNECTING, TunnelState.WAITING ->
        ExternalCommand.DISCONNECT

    TunnelState.DISCONNECTED, TunnelState.DISCONNECTING, TunnelState.UNKNOWN ->
        ExternalCommand.CONNECT
}

/** Under the commands' permission: the state of a VPN is not for every application. */
fun Context.sendExternalState(state: TunnelState?, refusal: ExternalRefusal? = null) {
    val intent = Intent(ACTION_EXTERNAL_STATE).apply {
        state?.let { putExtra(EXTRA_STATE, it.wire) }
        refusal?.let { putExtra(EXTRA_ERROR, it.wireName) }
    }
    sendBroadcast(intent, externalControlPermission)
}

/**
 * Needs no permission: it names only our edit screen, and the state goes only to a host
 * that then asks with the secret.
 */
fun Context.requestPluginQuery() {
    sendBroadcast(
        Intent(LOCALE_ACTION_REQUEST_QUERY)
            .putExtra(LOCALE_EXTRA_ACTIVITY, ExternalControlPluginActivity::class.java.name)
    )
}
