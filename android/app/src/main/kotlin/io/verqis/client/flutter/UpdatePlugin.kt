package io.verqis.client.flutter

import android.app.Activity
import android.app.Application
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentSender
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.annotation.MainThread
import androidx.core.net.toUri
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.verqis.client.util.Log
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CompletableDeferred
import io.verqis.client.flutter.pigeon.FlutterError
import io.verqis.client.flutter.pigeon.UpdateHostApi

private const val TAG = "UpdatePlugin"
private const val ERROR_INSTALL = "install_failed"

/**
 * The system installs over this app only a package signed with the same key, and asks to confirm.
 * The file was checked against the signed manifest before it got here.
 */
class UpdatePlugin : FlutterPlugin, UpdateHostApi {

    private lateinit var context: Context

    /** Dart's waits, ended when the engine goes, the installations themselves stay the installer's. */
    private val outcomes = mutableSetOf<CompletableDeferred<String>>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        (context as? Application)?.let(UpdateConfirmation::watch)
        UpdateHostApi.setUp(binding.binaryMessenger, this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        UpdateHostApi.setUp(binding.binaryMessenger, null)
        outcomes.toList().forEach { it.completeExceptionally(FlutterError(ERROR_INSTALL, "The app detached from the engine")) }
        outcomes.clear()
    }

    override fun canInstall(): Boolean = context.packageManager.canRequestPackageInstalls()

    override fun openInstallSettings() {
        context.startActivity(
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, "package:${context.packageName}".toUri())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }

    override suspend fun install(path: String): String {
        val installer = context.packageManager.packageInstaller
        val outcome = CompletableDeferred<String>()
        outcomes += outcome
        var waiting: Int? = null
        try {
            offThePlatformThread(ERROR_INSTALL, TAG) {
                handOver(installer, File(path)) { id ->
                    waiting = id
                    UpdateStatusReceiver.await(id) { outcome.complete(it) }
                    // Mutable because the system writes the status into it.
                    PendingIntent.getBroadcast(
                        context,
                        id,
                        Intent(context, UpdateStatusReceiver::class.java),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                    ).intentSender
                }
            }
            return outcome.await()
        } finally {
            outcomes -= outcome
            waiting?.let(UpdateStatusReceiver::forget)
        }
    }
}

/** Answers the session. One not handed over is abandoned, and one handed over is the installer's. */
internal fun handOver(installer: PackageInstaller, file: File, statusTo: (Int) -> IntentSender): Int {
    val id = installer.createSession(PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL))
    var committed = false
    try {
        installer.openSession(id).use { session ->
            file.inputStream().use { input ->
                session.openWrite("release.apk", 0, file.length()).use { output ->
                    input.copyTo(output)
                    session.fsync(output)
                }
            }
            session.commit(statusTo(id))
            committed = true
        }
    } catch (e: Exception) {
        if (committed) {
            Log.w(TAG, "The committed session did not close: ${e.javaClass.simpleName}")
            return id
        }
        try {
            installer.abandonSession(id)
        } catch (abandon: Exception) {
            Log.w(TAG, "The session was not abandoned: ${abandon.javaClass.simpleName}")
        }
        throw e
    }
    return id
}

/**
 * The installer's confirmation, started only over a window of this app: a start from the background
 * is refused without a word, and the installation would wait for an answer nobody was asked.
 */
internal object UpdateConfirmation : Application.ActivityLifecycleCallbacks {
    private var watched: Application? = null
    private var resumed: WeakReference<Activity>? = null
    private val held = mutableMapOf<Int, Intent>()

    @MainThread
    fun watch(app: Application) {
        if (watched === app) return
        watched?.unregisterActivityLifecycleCallbacks(this)
        resumed = null
        held.clear()
        app.registerActivityLifecycleCallbacks(this)
        watched = app
    }

    @MainThread
    fun ask(id: Int, confirmation: Intent) {
        val window = resumed?.get()
        if (window == null) held[id] = confirmation else show(window, id, confirmation)
    }

    @MainThread
    fun drop(id: Int) {
        held.remove(id)
    }

    override fun onActivityResumed(activity: Activity) {
        resumed = WeakReference(activity)
        held.toList().also { held.clear() }.forEach { (id, confirmation) -> show(activity, id, confirmation) }
    }

    override fun onActivityPaused(activity: Activity) {
        if (resumed?.get() === activity) resumed = null
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit

    override fun onActivityStarted(activity: Activity) = Unit

    override fun onActivityStopped(activity: Activity) = Unit

    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit

    override fun onActivityDestroyed(activity: Activity) = Unit

    /** A confirmation that cannot be shown ends the installation, which would otherwise wait for it forever. */
    private fun show(window: Activity, id: Int, confirmation: Intent) {
        try {
            window.startActivity(confirmation.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            return
        } catch (e: ActivityNotFoundException) {
            Log.e(TAG, "The confirmation did not open: ${e.javaClass.simpleName}")
        } catch (e: SecurityException) {
            Log.e(TAG, "The confirmation did not open: ${e.javaClass.simpleName}")
        }
        endUnconfirmed(window, id)
    }
}

private fun endUnconfirmed(context: Context, id: Int) {
    try {
        context.packageManager.packageInstaller.abandonSession(id)
    } catch (e: Exception) {
        Log.w(TAG, "The session was not abandoned: ${e.javaClass.simpleName}")
    }
    UpdateStatusReceiver.unconfirmed(id)
}

/** Called once to ask for the confirmation and once with the outcome. */
class UpdateStatusReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            val confirmation = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
            } else {
                @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_INTENT)
            }
            // A cold process gets here before the engine attaches, the watch keeps what it holds for the window.
            (context.applicationContext as? Application)?.let(UpdateConfirmation::watch)
            if (confirmation == null) {
                Log.e(TAG, "The installer asked to confirm with nothing to show")
                endUnconfirmed(context, id)
            } else {
                UpdateConfirmation.ask(id, confirmation)
            }
            return
        }
        Log.i(TAG, "The session ended with $status")
        UpdateConfirmation.drop(id)
        waiting.remove(id)?.invoke(outcomeOf(status))
    }

    companion object {
        private val waiting = ConcurrentHashMap<Int, (String) -> Unit>()

        fun await(id: Int, answer: (String) -> Unit) {
            waiting[id] = answer
        }

        fun forget(id: Int) {
            waiting.remove(id)
        }

        fun unconfirmed(id: Int) {
            waiting.remove(id)?.invoke(outcomeOf(PackageInstaller.STATUS_FAILURE))
        }

        private fun outcomeOf(status: Int): String = when (status) {
            PackageInstaller.STATUS_SUCCESS -> "installed"
            PackageInstaller.STATUS_FAILURE_ABORTED -> "cancelled"
            PackageInstaller.STATUS_FAILURE_BLOCKED -> "blocked"
            PackageInstaller.STATUS_FAILURE_CONFLICT -> "conflict"
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "incompatible"
            PackageInstaller.STATUS_FAILURE_INVALID -> "invalid"
            PackageInstaller.STATUS_FAILURE_STORAGE -> "storage"
            else -> "failed"
        }
    }
}
