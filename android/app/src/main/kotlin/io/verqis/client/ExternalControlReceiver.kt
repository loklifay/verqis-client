package io.verqis.client

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.annotation.VisibleForTesting
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

private const val TAG = "ExternalControlReceiver"

/**
 * The tile's two paths, having no live UI to ask either: starting the service connects with the
 * last config, and the disconnect is the notification's broadcast. The sender of a broadcast cannot
 * be identified, so the secret is what actually holds.
 */
class ExternalControlReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        // Read before goAsync, which takes the answer away from the receiver.
        val ordered = isOrderedBroadcast
        val pending = goAsync()
        val application = context.applicationContext
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            try {
                when (action) {
                    LOCALE_ACTION_QUERY_CONDITION -> {
                        val bundle = intent.getBundleExtra(LOCALE_EXTRA_BUNDLE)
                        pending.resultCode = answerCondition(
                            bundle?.getString(EXTRA_STATE),
                            bundle?.getString(EXTRA_SECRET),
                            ExternalControlStore.get(),
                            application.settledStateOf(TunnelStateFile.readOrThrow())
                        )
                    }

                    LOCALE_ACTION_FIRE_SETTING -> {
                        val result = firedResultOf {
                            val bundle = intent.getBundleExtra(LOCALE_EXTRA_BUNDLE)
                            handle(application, bundle?.getString(PLUGIN_KEY_ACTION), bundle?.getString(EXTRA_SECRET))
                        }
                        if (ordered) answerPlugin(pending, intent, result)
                    }

                    else -> handle(application, action, intent.getStringExtra(EXTRA_SECRET))
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed to act on $action: $e")
                if (action == LOCALE_ACTION_QUERY_CONDITION) {
                    pending.resultCode = LOCALE_RESULT_UNKNOWN
                }
            } finally {
                pending.finish()
            }
        }
    }

    /** The host starts with its own code, success, so an action that threw has to say it failed. */
    @VisibleForTesting
    internal suspend fun firedResultOf(fire: suspend () -> ExternalDecision): PluginResult = try {
        pluginResultOf(fire())
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.e(TAG, "Failed to fire the plugin action: $e")
        pluginResultOf(ExternalDecision.Refuse(ExternalRefusal.FAILED))
    }

    private fun answerPlugin(pending: PendingResult, intent: Intent, result: PluginResult) {
        pending.resultCode = result.code
        val capabilities = intent.getIntExtra(TASKER_EXTRA_HOST_CAPABILITIES, 0)
        if (capabilities and TASKER_CAPABILITY_RETURN_VARIABLES == 0) return
        val variables = Bundle().apply { result.variables.forEach(::putString) }
        pending.getResultExtras(true).putBundle(TASKER_EXTRA_VARIABLES, variables)
    }

    private suspend fun handle(
        context: Context,
        action: String?,
        secret: String?
    ): ExternalDecision {
        val decision = decideExternal(action, secret, ExternalControlStore.get())
        when (decision) {
            is ExternalDecision.Ignore -> Log.w(TAG, "Unknown action: $action")

            is ExternalDecision.Refuse -> {
                Log.w(TAG, "Refused $action: ${decision.reason.wireName}")
                context.sendExternalState(
                    if (decision.reason.tellsState) {
                        RemoteTunnelControl(context).settledState()
                    } else {
                        null
                    },
                    decision.reason
                )
            }

            is ExternalDecision.Run ->
                run(context, decision.command)?.let { return ExternalDecision.Refuse(it) }
        }
        return decision
    }

    private suspend fun run(context: Context, command: ExternalCommand): ExternalRefusal? {
        val control = RemoteTunnelControl(context)
        val wanted = if (command == ExternalCommand.TOGGLE) {
            val state = control.settledState()
            if (state == null) {
                context.sendExternalState(null, ExternalRefusal.FAILED)
                return ExternalRefusal.FAILED
            }
            toggleOf(state)
        } else {
            command
        }

        if (wanted == ExternalCommand.DISCONNECT) {
            Log.d(TAG, "Stopping the tunnel from outside")
            control.disconnect()
            return null
        }

        Log.d(TAG, "Starting the tunnel from outside")
        // A background broadcast cannot start the activity the consent dialog needs.
        val refusal = when (control.connect()) {
            RemoteOutcome.NO_CONFIG -> ExternalRefusal.NO_CONFIG
            RemoteOutcome.NO_CONSENT -> ExternalRefusal.PERMISSION
            RemoteOutcome.START_REFUSED -> ExternalRefusal.START_REFUSED
            // No change of state follows to be told, so the state is told now.
            RemoteOutcome.ALREADY_UP -> {
                context.sendExternalState(control.settledState())
                null
            }
            RemoteOutcome.STARTING, RemoteOutcome.STOPPING, RemoteOutcome.ALREADY_DOWN -> null
        }
        refusal?.let { context.sendExternalState(control.settledState(), it) }
        return refusal
    }
}
