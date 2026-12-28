package io.verqis.client

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import io.verqis.client.util.Log

private const val TAG = "AppLaunch"

/** Written on every alias but the silhouette's by `tool/generate_app_icons.dart`. */
private const val MARK_COLOR = "io.verqis.client.markColor"

/**
 * Names the activity every launcher alias leads to rather than the alias enabled now: a
 * pending intent keeps its component, and the alias goes disabled with the next change of icon.
 */
fun Context.appLaunchIntent(): Intent =
    Intent(Intent.ACTION_MAIN)
        .addCategory(Intent.CATEGORY_LAUNCHER)
        .setClass(this, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

/** The colour of the mark the launcher shows, null for the silhouette, which has none. */
fun Context.launcherMarkColor(
    alias: ComponentName? = packageManager.getLaunchIntentForPackage(packageName)?.component
): Int? {
    alias ?: return null
    val info = try {
        @Suppress("DEPRECATION")
        packageManager.getActivityInfo(alias, PackageManager.GET_META_DATA)
    } catch (e: PackageManager.NameNotFoundException) {
        Log.w(TAG, "The launcher entry is gone: $e")
        return null
    }
    val meta = info.metaData ?: return null
    return if (meta.containsKey(MARK_COLOR)) meta.getInt(MARK_COLOR) else null
}

/** The icon the launcher shows now, of whichever alias is enabled. */
fun Context.launcherIcon(
    alias: ComponentName? = packageManager.getLaunchIntentForPackage(packageName)?.component
): Int {
    alias ?: return applicationInfo.icon
    return try {
        packageManager.getActivityInfo(alias, 0).iconResource
    } catch (e: PackageManager.NameNotFoundException) {
        Log.w(TAG, "The launcher entry is gone: $e")
        applicationInfo.icon
    }
}
