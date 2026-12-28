package io.verqis.client.util

import java.io.File
import java.security.Key
import java.util.UUID

private const val TAG = "ConfigHandoff"
private const val DIRECTORY = "handoff"
private const val SUFFIX = ".sealed"
private const val KEPT_MILLIS = 60 * 60 * 1000L
private val NAME = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")

/**
 * A config passed to another process by name. A start intent and a Messenger bundle travel in a one-way
 * binder transaction capped near 512 KB, and a long site list overflows it before the service's `onCreate`.
 */
interface ConfigHandoff {
    /** The name [config] is handed over under, null where nothing could seal it. */
    fun put(config: String): String?

    /** Null where [name] is gone or does not open. */
    fun read(name: String): String?

    /** For a name that never reached the other process. */
    fun drop(name: String)
}

/**
 * One file per hand-over, so no two writers ever meet. A read leaves it: a redelivered start intent
 * names it again. What is older than an hour goes with the next [put].
 */
class SealedHandoff(directory: File, private val key: () -> Key?) : ConfigHandoff {
    private val directory = File(directory, DIRECTORY)

    override fun put(config: String): String? {
        val sealing = key() ?: return null
        sweep()
        val name = UUID.randomUUID().toString()
        return try {
            directory.mkdirs()
            // The name leaves only after the write, so no reader meets half a file.
            val sealed = seal(sealing, name.toByteArray(), config)
            fileOf(name).outputStream().use(sealed::writeTo)
            name
        } catch (e: Exception) {
            Log.e(TAG, "The config was not handed over: ${e.javaClass.simpleName}")
            fileOf(name).delete()
            null
        }
    }

    override fun read(name: String): String? {
        if (!NAME.matches(name)) return null
        val file = fileOf(name)
        if (!file.exists()) return null
        val sealing = key() ?: return null
        return try {
            unseal(sealing, file.readBytes(), 0, name.toByteArray())
        } catch (e: Exception) {
            Log.e(TAG, "The config handed over did not open: ${e.javaClass.simpleName}")
            null
        }
    }

    override fun drop(name: String) {
        if (NAME.matches(name)) fileOf(name).delete()
    }

    private fun fileOf(name: String) = File(directory, "$name$SUFFIX")

    private fun sweep() {
        val before = System.currentTimeMillis() - KEPT_MILLIS
        directory.listFiles()?.filter { it.lastModified() < before }?.forEach(File::delete)
    }
}

/** Before [Prefs.init] nothing seals, and the caller hands the config over inline. */
internal object NoHandoff : ConfigHandoff {
    override fun put(config: String): String? = null

    override fun read(name: String): String? = null

    override fun drop(name: String) = Unit
}
