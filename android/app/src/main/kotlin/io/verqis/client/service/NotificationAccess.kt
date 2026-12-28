package io.verqis.client.service

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.getSystemService

/** POST_NOTIFICATIONS and the app's switch. */
fun Context.notificationsAllowed(): Boolean {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
    ) {
        return false
    }
    return getSystemService<NotificationManager>()?.areNotificationsEnabled() == true
}

/** [notificationsAllowed] and [channel] not set to «none». A channel not created yet forbids nothing. */
fun Context.notificationsAllowed(channel: String): Boolean {
    if (!notificationsAllowed()) return false
    val created = getSystemService<NotificationManager>()?.getNotificationChannel(channel) ?: return true
    return created.importance != NotificationManager.IMPORTANCE_NONE
}
