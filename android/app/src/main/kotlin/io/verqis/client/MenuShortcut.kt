package io.verqis.client

import android.content.Context
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import androidx.core.content.getSystemService
import io.verqis.client.util.Log

private const val TAG = "MenuShortcut"

/** Apart from the ids of the pinned commands, so that a change of the launcher icon never disables one of those. */
internal const val MENU_TOGGLE_ID = "menu.toggle"

/** What the launcher lists on a long press of the app's icon. */
internal object MenuShortcut {

    /** Repeated when the language or the launcher icon changes: the system keeps the label and drops the entry. Blocks. */
    fun publish(context: Context) {
        val manager = context.getSystemService<ShortcutManager>() ?: return
        try {
            val toggle = ShortcutInfo.Builder(context, MENU_TOGGLE_ID)
                .setShortLabel(context.localized().getString(R.string.pluginToggle))
                .setIcon(Icon.createWithResource(context, R.drawable.ic_shortcut_toggle))
                .setIntent(commandIntent(context, TOGGLE_LINK))
                .build()
            if (!manager.setDynamicShortcuts(listOf(toggle))) Log.w(TAG, "The system put off the menu of the icon")
            // The one dragged out of the menu goes grey with the launcher icon it came from.
            manager.enableShortcuts(listOf(MENU_TOGGLE_ID))
        } catch (e: RuntimeException) {
            Log.w(TAG, "The menu of the icon was not published: ${e.javaClass.simpleName}")
        }
    }
}
