package io.verqis.client.util

import android.content.Context
import android.os.SystemClock
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.security.InvalidAlgorithmParameterException
import java.security.Key
import java.security.KeyStore
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec

private const val TAG = "SealedRecord"
private const val TRANSFORMATION = "AES/GCM/NoPadding"
private const val TAG_BITS = 128
private const val FORMER_FORMAT = 1
private const val FORMAT = 2
private const val SEALED: Byte = 0
private const val TOMBSTONE: Byte = 1

private val processWide = Any()

// Format, kind, boot and nanoseconds, authenticated with the value so a revision cannot move to another one.
private const val HEADER_SIZE = 1 + 1 + Int.SIZE_BYTES + Long.SIZE_BYTES

/** When a value was offered, by a clock every process of one boot shares: the order of offers, not of their writes. */
data class RecordRevision(val boot: Int, val nanos: Long) {
    /** An unknown boot orders nothing, so a write carrying one wins as it did before revisions. */
    fun isAfter(other: RecordRevision): Boolean {
        if (boot == UNKNOWN_BOOT || other.boot == UNKNOWN_BOOT) return false
        return boot > other.boot || boot == other.boot && nanos > other.nanos
    }

    companion object {
        const val UNKNOWN_BOOT = -1

        fun now(context: Context) = RecordRevision(
            Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, UNKNOWN_BOOT),
            SystemClock.elapsedRealtimeNanos()
        )
    }
}

/**
 * One value several processes read and write, replaced whole and never cached. A write is renamed into
 * place, so a reader gets one write or the next, which SharedPreferences does not promise across
 * processes. A write offered earlier than the one kept is refused, however late it reaches the disk.
 */
class SealedRecord(private val file: File, private val key: () -> Key?) {
    private val lockFile = File(file.absoluteFile.parentFile, "${file.nameWithoutExtension}.lock")

    /** False without a key: what this holds is not to be written in the clear. True when a later revision is kept. */
    fun write(value: String, revision: RecordRevision): Boolean {
        val sealing = key() ?: return false
        return replace(revision, sealing) { header -> seal(sealing, header, value).writeTo(this) }
    }

    /** Leaves a tombstone rather than nothing: a write offered before it must not bring the value back. */
    fun clear(revision: RecordRevision): Boolean = replace(revision, null, TOMBSTONE) {}

    /** Null when nothing was written, it was cleared, its key is gone, or it cannot be opened now. */
    fun read(): String? = try {
        open()
    } catch (e: RecordUnavailableException) {
        Log.e(TAG, "The record could not be read: ${e.cause}")
        null
    }

    /**
     * Null when nothing was written, it was cleared, or it was sealed under a key that is gone. Throws
     * [RecordUnavailableException] for a record that is there but that the disk or keystore cannot open now.
     */
    fun open(): String? {
        if (!file.exists()) return null
        return try {
            val sealing = key() ?: throw RecordUnavailableException(IllegalStateException("No key"))
            val bytes = file.readBytes()
            when (bytes.firstOrNull()?.toInt()) {
                FORMER_FORMAT -> unsealed(sealing, bytes, 1, null)
                FORMAT -> if (bytes.size > HEADER_SIZE && bytes[1] == SEALED) {
                    unsealed(sealing, bytes, HEADER_SIZE, bytes.copyOfRange(0, HEADER_SIZE))
                } else {
                    null
                }
                else -> null
            }
        } catch (e: RecordUnavailableException) {
            throw e
        } catch (e: Exception) {
            throw RecordUnavailableException(e)
        }
    }

    /** Writes the header and then [content], which is given it to authenticate. */
    private fun replace(
        revision: RecordRevision,
        sealing: Key?,
        kind: Byte = SEALED,
        content: OutputStream.(header: ByteArray) -> Unit
    ): Boolean {
        val directory = file.absoluteFile.parentFile ?: return false
        var temporary: File? = null
        return try {
            // Threads of one process first: the file lock is held per process and refuses a second taker in it.
            synchronized(processWide) {
                RandomAccessFile(lockFile, "rw").use { lock ->
                    lock.channel.lock().use {
                        if (keepsAfter(revision, sealing)) {
                            Log.i(TAG, "A write offered before the kept record is dropped")
                            return true
                        }
                        val header = ByteBuffer.allocate(HEADER_SIZE)
                            .put(FORMAT.toByte()).put(kind).putInt(revision.boot).putLong(revision.nanos)
                            .array()
                        // Its own name per write: two writers sharing one temporary file lose a write to the rename.
                        val written = File.createTempFile(file.name, ".tmp", directory).also { temporary = it }
                        written.outputStream().use { out ->
                            out.write(header)
                            out.content(header)
                            out.fd.sync()
                        }
                        Files.move(written.toPath(), file.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
                    }
                }
            }
            true
        } catch (e: Exception) {
            Log.e(TAG, "The record was not written: $e")
            false
        } finally {
            temporary?.delete()
        }
    }

    /**
     * Whether a record offered after [revision] is kept. Its header claims that only for a value it authenticates, so a
     * later sealed one is read whole. A key the keystore cannot use now throws, and the write is not taken as done.
     */
    private fun keepsAfter(revision: RecordRevision, sealing: Key?): Boolean {
        if (!file.exists()) return false
        return RandomAccessFile(file, "r").use { kept ->
            if (kept.length() < HEADER_SIZE) return false
            val header = ByteArray(HEADER_SIZE).also(kept::readFully)
            if (revisionOf(header)?.isAfter(revision) != true) return false
            if (sealing == null || header[1] != SEALED) return true
            val value = ByteArray((kept.length() - HEADER_SIZE).toInt()).also(kept::readFully)
            val opens = unsealed(sealing, value, 0, header) != null
            if (!opens) Log.w(TAG, "The kept record does not open: a write offered before its revision replaces it")
            opens
        }
    }

    /** Null for a former format: any write replaces it. */
    private fun revisionOf(header: ByteArray): RecordRevision? {
        if (header[0].toInt() != FORMAT) return null
        val buffer = ByteBuffer.wrap(header, 2, HEADER_SIZE - 2)
        return RecordRevision(buffer.int, buffer.long)
    }

    /** Null for a value that does not open under [sealing]: cut, altered, or sealed under another key. */
    private fun unsealed(sealing: Key, bytes: ByteArray, at: Int, associated: ByteArray?): String? = try {
        unseal(sealing, bytes, at, associated)
    } catch (e: AEADBadTagException) {
        null
    } catch (e: InvalidAlgorithmParameterException) {
        null
    } catch (e: IllegalArgumentException) {
        null
    }
}

/** A record that is there but cannot be opened now, which is not a record that is not there. */
class RecordUnavailableException(cause: Throwable) : IOException(cause)

/** The length of the IV, the IV, and the sealed value, written one after another as the value may be megabytes. */
internal class SealedValue(private val iv: ByteArray, private val value: ByteArray) {
    fun writeTo(out: OutputStream) {
        out.write(byteArrayOf(iv.size.toByte(), *iv))
        out.write(value)
    }
}

/** [associated] is authenticated with [value] and not stored. */
internal fun seal(sealing: Key, associated: ByteArray?, value: String): SealedValue {
    val cipher = Cipher.getInstance(TRANSFORMATION)
    cipher.init(Cipher.ENCRYPT_MODE, sealing)
    associated?.let(cipher::updateAAD)
    return SealedValue(cipher.iv, cipher.doFinal(value.toByteArray(Charsets.UTF_8)))
}

/** What [SealedValue.writeTo] wrote from [at] of [bytes], null where it is cut short. */
internal fun unseal(sealing: Key, bytes: ByteArray, at: Int, associated: ByteArray?): String? {
    if (bytes.size <= at) return null
    val ivSize = bytes[at].toInt()
    if (bytes.size < at + 1 + ivSize) return null
    val cipher = Cipher.getInstance(TRANSFORMATION)
    cipher.init(Cipher.DECRYPT_MODE, sealing, GCMParameterSpec(TAG_BITS, bytes, at + 1, ivSize))
    associated?.let(cipher::updateAAD)
    val start = at + 1 + ivSize
    return String(cipher.doFinal(bytes, start, bytes.size - start), Charsets.UTF_8)
}

private const val KEYSTORE = "AndroidKeyStore"
private const val KEY_ALIAS = "io.verqis.client.record"

/**
 * Created under a lock every process takes: two processes creating the key at once would each
 * seal with their own, and the record of the loser would never open again.
 */
@Synchronized
fun recordKey(context: Context): Key? = try {
    stored() ?: RandomAccessFile(File(context.noBackupFilesDir, "$KEY_ALIAS.lock"), "rw").use { lockFile ->
        lockFile.channel.lock().use { stored() ?: created() }
    }
} catch (e: Exception) {
    // Absent or broken keystores are a device fact, so the caller writes nothing then.
    Log.e(TAG, "The keystore will not give a key: $e")
    null
}

private fun stored(): Key? = KeyStore.getInstance(KEYSTORE).run {
    load(null)
    getKey(KEY_ALIAS, null)
}

private fun created(): Key =
    KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE).run {
        init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        generateKey()
    }
