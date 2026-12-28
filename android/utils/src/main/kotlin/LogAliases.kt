package io.verqis.client.util

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import android.util.Log as NativeLog

private const val TAG = "LogAliases"
private const val KEY_FILE_NAME = "log-alias.key"
private const val KEY_LENGTH = 32
private const val RECHECK_NANOS = 1_000_000_000L

internal const val REDACTED = "<redacted>"

/** What an alias says the hidden value was, the name is part of the tag. */
internal enum class Alias(val tag: String) {
    KEY("key"),
    ID("id"),
    IP("ip");

    /** Both spellings of a key give the same bytes, so the engine's hex line and the app's base64 one match. */
    fun canonical(value: String): ByteArray = when (this) {
        KEY -> keyBytes(value) ?: value.toByteArray()
        ID -> value.lowercase().toByteArray()
        IP -> value.substringBefore('/').lowercase().toByteArray()
    }

    private fun keyBytes(value: String): ByteArray? =
        if (value.length == 64) {
            value.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        } else {
            try {
                Base64.getDecoder().decode(value)
            } catch (e: IllegalArgumentException) {
                null
            }
        }
}

/**
 * The key every process makes its log aliases with. It lives in `noBackupFilesDir` as the VPN service
 * starts at boot before anything could hand it over, and a clear replaces it. Other processes notice by
 * the file's time, at one look a second, and two that minted at once settle on whichever file is left.
 */
internal object LogAliases {
    @Volatile
    private var key: ByteArray? = null

    @Volatile
    private var keyFile: File? = null

    private var modified = 0L
    private var checkedAt = 0L

    @Volatile
    private var follower: ((ByteArray?) -> Unit)? = null

    fun init(directory: File) {
        val file = File(directory, KEY_FILE_NAME)
        keyFile = file
        load(file) ?: mint(file)
    }

    fun rotate() {
        keyFile?.let { mint(it) }
    }

    /** Tests set the key directly, with no file to follow. */
    fun use(value: ByteArray?) {
        keyFile = null
        update(value, 0L)
    }

    /** One follower: the process's engine, which redacts its own lines before they reach [Log]. */
    fun follow(listener: (ByteArray?) -> Unit) {
        follower = listener
        listener(key)
    }

    @Synchronized
    fun current(): ByteArray? {
        val file = keyFile ?: return key
        val now = System.nanoTime()
        if (now - checkedAt < RECHECK_NANOS) return key
        checkedAt = now
        val time = file.lastModified()
        if (time == modified) return key
        // Set before the read, so a file that cannot be read is not tried again every second.
        modified = time
        load(file)
        return key
    }

    /** The tag every half of the seam computes the same way, the shared corpus holds them to it. */
    fun alias(kind: Alias?, value: String, key: ByteArray?): String {
        if (kind == null || key == null) return REDACTED
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        mac.update(kind.tag.toByteArray())
        mac.update(0.toByte())
        val tag = mac.doFinal(kind.canonical(value)).take(3)
            .joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }
        return "<${kind.tag}:$tag>"
    }

    /** Null when unreadable, a broken file is replaced by [init]. */
    private fun load(file: File): ByteArray? {
        if (!file.exists()) return null
        val value = try {
            file.readBytes()
        } catch (e: IOException) {
            NativeLog.w(TAG, "The log alias key is unreadable: $e")
            return null
        }
        if (value.size != KEY_LENGTH) return null
        update(value, file.lastModified())
        return value
    }

    private fun mint(file: File) {
        val value = ByteArray(KEY_LENGTH).also { SecureRandom().nextBytes(it) }
        val temporary = File(file.parentFile, "$KEY_FILE_NAME.${android.os.Process.myPid()}")
        try {
            temporary.writeBytes(value)
            Files.move(temporary.toPath(), file.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
        } catch (e: IOException) {
            NativeLog.e(TAG, "The log alias key was not written, aliases stay off: $e")
            temporary.delete()
            return
        }
        update(value, file.lastModified())
    }

    @Synchronized
    private fun update(value: ByteArray?, time: Long) {
        val changed = !value.contentEquals(key)
        key = value
        modified = time
        checkedAt = System.nanoTime()
        if (changed) follower?.invoke(value)
    }
}
