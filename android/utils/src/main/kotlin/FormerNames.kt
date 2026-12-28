package io.verqis.client.util

import android.content.Context
import java.io.File
import java.security.Key
import java.security.KeyStore

private const val TAG = "FormerNames"
private const val FORMER_PREFS_PREFIX = "org.amnezia.vpn.prefs"
private const val FORMER_RECORD_ALIAS = "org.amnezia.vpn.record"
private const val FORMER_MASTER_KEY_ALIAS = "_androidx_security_master_key_"
private const val LAST_CONFIG_FILE = "last_config.sealed"
private const val PREFS_SUFFIX = ".xml"

/** The aliases of one keystore, the Android one outside tests. */
internal interface KeyEntries {
    fun key(alias: String): Key?
    fun contains(alias: String): Boolean
    fun delete(alias: String)
}

private class AndroidKeyEntries : KeyEntries {
    private val store: KeyStore by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }

    override fun key(alias: String): Key? = store.getKey(alias, null)
    override fun contains(alias: String): Boolean = store.containsAlias(alias)
    override fun delete(alias: String) = store.deleteEntry(alias)
}

/**
 * Removes what the app's former names left on the device, none of it is read. Opens the keystore,
 * so off the main thread.
 */
fun removeFormerNames(context: Context) = removeFormerNames(context, AndroidKeyEntries())

internal fun removeFormerNames(context: Context, keys: KeyEntries) {
    val preferences = File(context.applicationInfo.dataDir, "shared_prefs").list().orEmpty()
        .filter { it.startsWith(FORMER_PREFS_PREFIX) && it.endsWith(PREFS_SUFFIX) }
        .map { it.removeSuffix(PREFS_SUFFIX) }
    // The lock was created together with the former record key, so without it and the files no key is left.
    val lock = File(context.noBackupFilesDir, "$FORMER_RECORD_ALIAS.lock")
    if (preferences.isEmpty() && !lock.exists()) return
    try {
        keys.key(FORMER_RECORD_ALIAS)?.let { former ->
            // An engine may already have sealed the record under the current key.
            val record = File(context.noBackupFilesDir, LAST_CONFIG_FILE)
            if (SealedRecord(record) { former }.read() != null && record.delete()) {
                Log.i(TAG, "Removed the record sealed under the former key")
            }
            keys.delete(FORMER_RECORD_ALIAS)
            Log.i(TAG, "Removed the former record key")
        }
        if (keys.contains(FORMER_MASTER_KEY_ALIAS)) {
            keys.delete(FORMER_MASTER_KEY_ALIAS)
            Log.i(TAG, "Removed the former settings master key")
        }
    } catch (e: Exception) {
        // The files stay as the mark that the keystore still has to be cleaned on a later start.
        Log.e(TAG, "The former keys were not removed: ${e.javaClass.simpleName}")
        return
    }
    for (name in preferences) context.deleteSharedPreferences(name)
    if (preferences.isNotEmpty()) Log.i(TAG, "Removed ${preferences.size} former settings files")
    if (lock.delete()) Log.i(TAG, "Removed the former record key lock")
}
