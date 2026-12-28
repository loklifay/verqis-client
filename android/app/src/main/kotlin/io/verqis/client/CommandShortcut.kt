package io.verqis.client

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Bundle
import android.widget.Toast
import androidx.core.content.getSystemService
import androidx.core.net.toUri
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelService
import io.verqis.client.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

private const val TAG = "CommandShortcut"
internal const val ACTION_COMMAND_SHORTCUT = "io.verqis.client.action.shortcut"
private const val SHORTCUT_PREFIX = "command."
private const val OWN_SCHEME = "verqis://"
private const val WORD_SERVER = "server"

/** Opens the server list in the window, the way the app's own shortcuts open a server switch. */
internal const val SERVERS_LINK = OWN_SCHEME + "servers"
internal const val TOGGLE_LINK = OWN_SCHEME + "toggle"

/** The launcher starts it as this app, so the activity needs no export. */
internal fun commandIntent(context: Context, link: String): Intent = Intent(ACTION_COMMAND_SHORTCUT, link.toUri())
    .setComponent(ComponentName(context, CommandShortcutActivity::class.java))

/** What a pinned shortcut asks for. */
sealed interface ShortcutAction {
    data class Tunnel(val command: ExternalCommand) : ShortcutAction

    /** The servers live in Dart, so a switch opens the window. */
    data class Window(val link: String) : ShortcutAction
}

/** Read as the raw string, as a link is: a server id is case-sensitive. Null for any other link. */
fun shortcutActionOf(link: String?): ShortcutAction? {
    if (link == null || !link.startsWith(OWN_SCHEME)) return null
    val rest = link.removePrefix(OWN_SCHEME)
    ExternalCommand.entries.find { it.action == ACTION_EXTERNAL_PREFIX + rest }?.let { return ShortcutAction.Tunnel(it) }
    if (link == SERVERS_LINK) return ShortcutAction.Window(link)
    val id = rest.removePrefix("$WORD_SERVER/")
    return if (id != rest && id.isNotEmpty() && '/' !in id && '?' !in id) ShortcutAction.Window(link) else null
}

internal object CommandShortcut {

    /** False for a [link] that names no command, otherwise as [pinShortcut]. Blocks. */
    fun pin(context: Context, id: String, link: String, label: String): Boolean {
        if (shortcutActionOf(link) == null) return false
        return context.pinShortcut(SHORTCUT_PREFIX + id, label, commandIntent(context, link)) { Icon.createWithResource(context, context.launcherIcon()) }
    }

    /** [labels] by the id given to [pin]. False when the system refused one of the pinned. Blocks. */
    fun rename(context: Context, labels: Map<String, String>): Boolean {
        val manager = context.getSystemService<ShortcutManager>() ?: return true
        val renamed = manager.pinnedShortcuts.mapNotNull { pinned ->
            val label = labels[pinned.id.removePrefix(SHORTCUT_PREFIX)]
            if (label == null || label == pinned.shortLabel?.toString()) return@mapNotNull null
            // An update keeps every field left out.
            ShortcutInfo.Builder(context, pinned.id).setShortLabel(label).build()
        }
        return renamed.isEmpty() || manager.updateShortcuts(renamed)
    }
}

/**
 * Not exported, so only the app's own shortcuts reach it, and they run without a question.
 * The tunnel moves the way the tile moves it, without the window.
 */
class CommandShortcutActivity : Activity() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** The wait of an application shortcut, which leaves with the screen and not when the system destroys the activity. */
    private var openAppRun: Job? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) {
            finish()
            return
        }
        if (OpenAppShortcut.isOpenIntent(intent)) {
            openApp(intent)
            return
        }
        when (val action = shortcutActionOf(intent?.dataString)) {
            is ShortcutAction.Tunnel -> scope.launch {
                try {
                    run(action.command)
                } finally {
                    finish()
                }
            }

            is ShortcutAction.Window -> {
                ImportQueue.process.offer(Imported.Text(action.link, trusted = true))
                open(appLaunchIntent())
                finish()
            }

            null -> {
                Log.w(TAG, "A shortcut named no command")
                finish()
            }
        }
    }

    override fun onStop() {
        openAppRun?.cancel()
        super.onStop()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    /** Stays on screen while it waits: the system lets only a visible window start another application. */
    private fun openApp(pressed: Intent) {
        openAppRun = scope.launch {
            try {
                when (OpenAppShortcut.run(this@CommandShortcutActivity, pressed) { say(R.string.connecting) }) {
                    OpenAppOutcome.OPENED, OpenAppOutcome.CONSENT, OpenAppOutcome.ALREADY_RUNNING, OpenAppOutcome.LEFT -> Unit
                    OpenAppOutcome.APP_GONE -> say(R.string.shortcutAppGone)
                    OpenAppOutcome.ANOTHER_SERVER -> say(R.string.shortcutOtherServer)
                    OpenAppOutcome.UNKNOWN_SERVER -> say(R.string.shortcutUnknownServer)
                    OpenAppOutcome.NOT_CONNECTED -> say(R.string.shortcutNotConnected)
                }
            } finally {
                finish()
            }
        }
    }

    private fun say(message: Int) {
        Toast.makeText(this, message, Toast.LENGTH_LONG).show()
    }

    private suspend fun run(command: ExternalCommand) {
        val control = RemoteTunnelControl(this)
        val wanted = if (command == ExternalCommand.TOGGLE) control.settledState()?.let(::toggleOf) else command
        if (wanted == null) {
            open(appLaunchIntent())
            return
        }
        if (wanted == ExternalCommand.DISCONNECT) {
            Log.d(TAG, "Stopping the tunnel by a shortcut")
            control.disconnect()
            return
        }
        Log.d(TAG, "Starting the tunnel by a shortcut")
        val started = control.start()
        when (started.outcome) {
            RemoteOutcome.NO_CONFIG -> open(appLaunchIntent())
            RemoteOutcome.NO_CONSENT -> open(
                Intent()
                    .setComponent(ComponentName(packageName, TunnelService.CONSENT_ACTIVITY))
                    .putExtra(TunnelExtras.PROTOCOL, started.family)
            )
            else -> Unit
        }
    }

    private fun open(intent: Intent) {
        try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (e: ActivityNotFoundException) {
            Log.w(TAG, "The app did not open: ${e.javaClass.simpleName}")
        }
    }
}
