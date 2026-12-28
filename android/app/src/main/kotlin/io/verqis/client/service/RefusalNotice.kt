package io.verqis.client.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.content.getSystemService
import io.verqis.client.R
import io.verqis.client.appLaunchIntent
import io.verqis.client.launcherMarkColor
import io.verqis.client.localized

const val REFUSAL_CHANNEL = "io.verqis.client.notifications.appBlock"

/** One notice per app, told apart by its package as the tag. */
private const val REFUSAL_NOTICE_ID = 1338

private const val OPEN_REQUEST = 10

fun refusalChannel(context: Context): NotificationChannel {
    val words = context.localized()
    return NotificationChannel(REFUSAL_CHANNEL, words.getString(R.string.appBlockChannelName), NotificationManager.IMPORTANCE_LOW).apply {
        setShowBadge(false)
        setSound(null, null)
        enableVibration(false)
        enableLights(false)
    }
}

/** The notices that a blocked app was kept off the network, each with the way to let it through. */
class RefusalNotice(private val context: Context) {

    fun enabled(): Boolean = context.notificationsAllowed(REFUSAL_CHANNEL)

    /** [owner] is the service the button reaches, as other services hear the same broadcast. */
    fun refused(app: String, owner: String, hiddenOnLockScreen: Boolean) {
        val words = context.localized()
        val letThrough = PendingIntent.getBroadcast(
            context,
            app.hashCode(),
            Intent(TunnelActions.LET_THROUGH)
                .setPackage(context.packageName)
                .putExtra(TunnelExtras.APP, app)
                .putExtra(TunnelExtras.OWNER, owner),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val notice = builder(app, hiddenOnLockScreen)
            .setContentText(words.getString(R.string.appBlockRefused))
            .addAction(Notification.Action.Builder(null, words.getString(R.string.appBlockLetThrough), letThrough).build())
            .build()
        post(app, notice)
    }

    /** Goes by itself at [until]. */
    fun letThrough(app: String, until: Long, hiddenOnLockScreen: Boolean) {
        val notice = builder(app, hiddenOnLockScreen)
            .setContentText(context.localized().getString(R.string.appBlockLetThroughDone))
            .setTimeoutAfter((until - System.currentTimeMillis()).coerceAtLeast(1L))
            .build()
        post(app, notice)
    }

    fun forgetAll() {
        val manager = context.getSystemService<NotificationManager>() ?: return
        manager.activeNotifications.filter { it.id == REFUSAL_NOTICE_ID }.forEach { manager.cancel(it.tag, it.id) }
    }

    private fun builder(app: String, hiddenOnLockScreen: Boolean): Notification.Builder {
        val builder = Notification.Builder(context, REFUSAL_CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(labelOf(app))
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_STATUS)
            .setVisibility(if (hiddenOnLockScreen) Notification.VISIBILITY_SECRET else Notification.VISIBILITY_PRIVATE)
            .setContentIntent(
                PendingIntent.getActivity(
                    context,
                    OPEN_REQUEST,
                    context.appLaunchIntent(),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                )
            )
        context.launcherMarkColor()?.let(builder::setColor)
        return builder
    }

    private fun labelOf(app: String): String = try {
        val packages = context.packageManager
        packages.getApplicationInfo(app, 0).loadLabel(packages).toString()
    } catch (e: PackageManager.NameNotFoundException) {
        app
    }

    private fun post(app: String, notice: Notification) {
        context.getSystemService<NotificationManager>()?.notify(app, REFUSAL_NOTICE_ID, notice)
    }
}
