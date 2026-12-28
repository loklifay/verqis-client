package io.verqis.client

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import io.verqis.client.localized
import io.verqis.client.util.Log

private const val TAG = "InstallService"

private const val CHANNEL_ID = "io.verqis.client.notifications.install"
private const val FORMER_CHANNEL_ID = "org.amnezia.vpn.notifications.install"

// Not the tunnel's, or either notification would replace the other.
private const val INSTALL_NOTIFICATION_ID = 1338

private const val ACTION_SHOW = "io.verqis.client.install.SHOW"
private const val ACTION_FAILED = "io.verqis.client.install.FAILED"
private const val ACTION_STOP = "io.verqis.client.install.STOP"

private const val EXTRA_TITLE = "title"
private const val EXTRA_TEXT = "text"
private const val EXTRA_STEP = "step"
private const val EXTRA_STEPS = "steps"

private const val OPEN_REQUEST_CODE = 3

/**
 * Otherwise Android stops serving the sockets seconds after the screen goes off, mid `docker run`.
 * `dataSync`, not `shortService`: the short kind is capped at three minutes, and Docker takes longer.
 */
class InstallService : Service() {

    companion object {
        /**
         * Set when the system took the foreground back for good this day: asked again, it would
         * refuse, and a service started for the foreground and never put there is a crash.
         */
        @Volatile
        var quotaSpent = false
            private set

        /** For the warning that replaces the progress once the foreground time runs out. */
        @Volatile
        private var lastTitle = ""

        fun show(context: Context, title: String, text: String, step: Int, steps: Int) {
            if (quotaSpent) return
            lastTitle = title
            send(context, ACTION_SHOW, title, text, step, steps)
        }

        /** Leaves the notification behind and lets the process go. */
        fun failed(context: Context, title: String, text: String) {
            quotaSpent = false
            send(context, ACTION_FAILED, title, text, 0, 0)
        }

        /** A service the system had stopped is not started again only to stop, and its warning goes. */
        fun stop(context: Context) {
            if (quotaSpent) {
                quotaSpent = false
                NotificationManagerCompat.from(context).cancel(INSTALL_NOTIFICATION_ID)
                return
            }
            send(context, ACTION_STOP, "", "", 0, 0)
        }

        private fun send(
            context: Context,
            action: String,
            title: String,
            text: String,
            step: Int,
            steps: Int
        ) {
            val intent = Intent(context, InstallService::class.java)
                .setAction(action)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TEXT, text)
                .putExtra(EXTRA_STEP, step)
                .putExtra(EXTRA_STEPS, steps)
            if (action == ACTION_SHOW) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    /** Android 15 caps `dataSync` at six hours a day, past it the service has seconds to stop or the process dies. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.w(TAG, "The foreground time ran out; the operation goes on unprotected")
        quotaSpent = true
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_DETACH)
        notify(build(lastTitle, localized().getString(R.string.installForegroundEnded), 0, 0, ongoing = false))
        stopSelf()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE).orEmpty()
        val text = intent?.getStringExtra(EXTRA_TEXT).orEmpty()

        when (intent?.action) {
            ACTION_SHOW -> {
                val step = intent.getIntExtra(EXTRA_STEP, 0)
                val steps = intent.getIntExtra(EXTRA_STEPS, 0)
                startInForeground(build(title, text, step, steps, ongoing = true))
            }

            // The notification stays: a server in an unknown state is behind it.
            ACTION_FAILED -> {
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_DETACH)
                notify(build(title, text, 0, 0, ongoing = false))
                stopSelf()
            }

            else -> {
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private fun startInForeground(notification: Notification) {
        createChannel()
        try {
            ServiceCompat.startForeground(
                this,
                INSTALL_NOTIFICATION_ID,
                notification,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                } else {
                    0
                }
            )
        } catch (e: Exception) {
            // Android 12+ refuse it from the background. The install still runs, less likely to survive.
            Log.e(TAG, "Could not go to the foreground: $e")
        }
    }

    private fun notify(notification: Notification) {
        createChannel()
        try {
            NotificationManagerCompat.from(this).notify(INSTALL_NOTIFICATION_ID, notification)
        } catch (e: SecurityException) {
            Log.e(TAG, "Notifications are not permitted: $e")
        }
    }

    private fun build(
        title: String,
        text: String,
        step: Int,
        steps: Int,
        ongoing: Boolean
    ): Notification {
        val open = PendingIntent.getActivity(
            this,
            OPEN_REQUEST_CODE,
            appLaunchIntent(),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(ongoing)
            .setAutoCancel(!ongoing)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .apply {
                if (ongoing) setProgress(steps, step, steps <= 0)
                launcherMarkColor()?.let(::setColor)
            }
            .build()
    }

    private fun createChannel() {
        val manager = NotificationManagerCompat.from(this)
        manager.deleteNotificationChannel(FORMER_CHANNEL_ID)
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(
                CHANNEL_ID,
                NotificationManagerCompat.IMPORTANCE_LOW
            )
                .setName(localized().getString(R.string.notificationChannelInstallName))
                .setShowBadge(false)
                .build()
        )
    }
}
