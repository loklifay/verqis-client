package io.verqis.client

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import androidx.core.content.getSystemService

/**
 * Pins the shortcut [id], or updates the one already there. False where the launcher cannot pin or there is no
 * [icon], otherwise the launcher's answer. Blocks.
 */
internal fun Context.pinShortcut(id: String, label: String, intent: Intent, icon: () -> Icon?): Boolean {
    val manager = getSystemService<ShortcutManager>() ?: return false
    if (!manager.isRequestPinShortcutSupported) return false
    val picture = icon() ?: return false
    val shortcut = ShortcutInfo.Builder(this, id)
        .setShortLabel(label)
        .setIcon(picture)
        .setIntent(intent)
        .build()
    return if (manager.pinnedShortcuts.any { it.id == id }) {
        manager.updateShortcuts(listOf(shortcut))
    } else {
        manager.requestPinShortcut(shortcut, null)
    }
}
