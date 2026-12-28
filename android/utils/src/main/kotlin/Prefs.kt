package io.verqis.client.util

import android.content.Context
import android.content.SharedPreferences
import java.io.File
import java.security.Key
import kotlin.reflect.KClass

private const val TAG = "Prefs"
private const val UI_FILE = "io.verqis.client.prefs.ui"
private const val ENGINE_FILE_PREFIX = "io.verqis.client.prefs."
private const val LAST_CONFIG_FILE = "last_config.sealed"

/** One typed `SharedPreferences` file, written by exactly one process. */
class SettingsStore internal constructor(private val preferences: SharedPreferences?) {
    inline fun <reified T : Any> read(key: String): T = read(key, T::class)

    fun <T : Any> read(key: String, type: KClass<T>): T {
        val value: Any = when (type) {
            Boolean::class -> preferences?.getBoolean(key, false) ?: false
            String::class -> preferences?.getString(key, "") ?: ""
            Int::class -> preferences?.getInt(key, 0) ?: 0
            Long::class -> preferences?.getLong(key, 0L) ?: 0L
            Float::class -> preferences?.getFloat(key, 0f) ?: 0f
            else -> throw IllegalArgumentException("Unsupported settings type: ${type.simpleName}")
        }
        return checkNotNull(type.javaObjectType.cast(value))
    }

    fun write(key: String, value: Boolean) = edit { putBoolean(key, value) }
    fun write(key: String, value: String?) = edit { putString(key, value) }
    fun write(key: String, value: Int) = edit { putInt(key, value) }
    fun write(key: String, value: Long) = edit { putLong(key, value) }
    fun write(key: String, value: Float) = edit { putFloat(key, value) }

    /** One write of several keys, so no reader finds one without the others. */
    fun edit(change: SharedPreferences.Editor.() -> Unit) {
        val target = preferences
        if (target == null) {
            Log.w(TAG, "Settings were written before initialization; the value is dropped")
            return
        }
        target.edit().apply(change).apply()
    }
}

/**
 * The small settings of the app, one file per writing process, as `SharedPreferences` rewrites a
 * whole file from the writer's copy and a second writer would roll the first one back.
 */
object Prefs {
    const val SAVE_LOGS = "SAVE_LOGS"

    /** Epoch milliseconds past which nothing is written, 0 for no end. */
    const val SAVE_LOGS_UNTIL = "SAVE_LOGS_UNTIL"

    /** Bytes of the log file, both its parts, 0 for the default. */
    const val SAVE_LOGS_LIMIT = "SAVE_LOGS_LIMIT"
    const val LOGCAT_SINCE = "LOGCAT_SINCE"
    const val NOTIFICATION_PERMISSION_ASKED = "NOTIFICATION_PERMISSION_ASKED"

    @Volatile
    private var state: PrefsState? = null

    /** Called from every process's `Application.onCreate`, before [Log.init]. */
    fun init(context: Context) = init(context, ::recordKey)

    internal fun init(context: Context, key: (Context) -> Key?) {
        state = PrefsState(context.applicationContext ?: context, key)
    }

    /** The screen's settings, written only by its process. */
    val ui: SettingsStore get() = state?.ui ?: SettingsStore(null)

    /** The settings of one engine process, named by its [owner]. */
    fun engine(owner: String): SettingsStore =
        state?.let { SettingsStore(it.open("$ENGINE_FILE_PREFIX$owner")) } ?: SettingsStore(null)

    /** Taken when a config is offered, not when it is written: it orders the writes of every process. */
    fun lastConfigRevision(): RecordRevision =
        state?.let { RecordRevision.now(it.applicationContext) } ?: RecordRevision(RecordRevision.UNKNOWN_BOOT, 0)

    /** False when no keystore can seal it: what it holds is the tunnel's private key. */
    fun saveLastConfig(text: String, revision: RecordRevision): Boolean = state?.record?.write(text, revision) ?: false

    /** Empty when there is none, throws [RecordUnavailableException] when the disk or keystore cannot open it. */
    fun openLastConfig(): String = state?.record?.open().orEmpty()

    /** False while a config is still kept. */
    fun forgetLastConfig(): Boolean = state?.record?.clear(lastConfigRevision()) ?: false

    /** Sealed with the key of the last config: what it carries is the same. */
    val configHandoff: ConfigHandoff get() = state?.handoff ?: NoHandoff

    /** Tests of what happens before any initialization. */
    internal fun forget() {
        state = null
    }

    private class PrefsState(val applicationContext: Context, key: (Context) -> Key?) {
        val ui = SettingsStore(open(UI_FILE))
        val record = SealedRecord(File(applicationContext.noBackupFilesDir, LAST_CONFIG_FILE)) { key(applicationContext) }
        val handoff = SealedHandoff(applicationContext.noBackupFilesDir) { key(applicationContext) }

        fun open(name: String): SharedPreferences = applicationContext.getSharedPreferences(name, Context.MODE_PRIVATE)
    }
}
