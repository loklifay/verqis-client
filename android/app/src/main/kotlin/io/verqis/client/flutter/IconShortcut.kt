package io.verqis.client.flutter

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import androidx.core.content.getSystemService
import io.verqis.client.MainActivity
import io.verqis.client.pinShortcut

/** Fixed, so that pinning again updates the icon on the home screen instead of adding a second one. */
internal const val ICON_SHORTCUT_ID = "custom_icon"

/** A palette of the app's own cannot be a component's icon, only a second shortcut into the window. */
internal object IconShortcut {

    private fun windowIntent(context: Context): Intent = Intent(Intent.ACTION_MAIN)
        .addCategory(Intent.CATEGORY_LAUNCHER)
        .setComponent(ComponentName(context, MainActivity::class.java))

    /** False for a [png] that is no picture, otherwise as [pinShortcut]. Blocks. */
    fun pin(context: Context, png: ByteArray, label: String): Boolean =
        context.pinShortcut(ICON_SHORTCUT_ID, label, windowIntent(context)) {
            // The whole picture as an adaptive icon: the launcher masks it.
            BitmapFactory.decodeByteArray(png, 0, png.size)?.let(Icon::createWithAdaptiveBitmap)
        }

    /** A shortcut an earlier version pinned names a window that may no longer exist, label and picture stay. Blocks. */
    fun retarget(context: Context) {
        val manager = context.getSystemService<ShortcutManager>() ?: return
        if (manager.pinnedShortcuts.none { it.id == ICON_SHORTCUT_ID }) return
        manager.updateShortcuts(listOf(ShortcutInfo.Builder(context, ICON_SHORTCUT_ID).setIntent(windowIntent(context)).build()))
    }
}
