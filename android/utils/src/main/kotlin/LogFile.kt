package io.verqis.client.util

import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.channels.FileChannel
import java.nio.channels.FileLock
import java.nio.channels.OverlappingFileLockException
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.StandardOpenOption.CREATE
import java.nio.file.StandardOpenOption.WRITE
import java.util.concurrent.locks.ReentrantLock
import android.util.Log as NativeLog

private const val TAG = "LogFile"
private const val CURRENT_NAME = "verqisVPN.log"
private const val ROTATED_NAME = "verqisVPN.rotate.log"
private const val LOCK_NAME = ".lock"
private const val CLEARED_NAME = ".cleared"

/** [cutOlder] when lines on disk were left out to stay within the limit, [bytes] is [text] in UTF-8. */
internal data class LogText(val text: String, val cutOlder: Boolean, val bytes: Long)

/** The end of a file from [start] on, cut without copying the bytes kept. */
private class Tail(val bytes: ByteArray, val start: Int = 0) {
    val size get() = bytes.size - start

    fun text() = String(bytes, start, size, Charsets.UTF_8)
}

/** What replaces a malformed sequence takes another number of bytes than the sequence did. */
private const val REPLACEMENT = '\uFFFD'

/** Both files together, the current one is rotated at half of it. */
internal const val DEFAULT_LIMIT_BYTES = 2_097_152L

// Other processes grow the same file, so the size has to be looked at again, only not per line.
private const val LINES_BETWEEN_SIZE_CHECKS = 128
private const val BYTES_BETWEEN_SIZE_CHECKS = 64 * 1024

/**
 * The on-disk log, shared by every process of the app. The system empties the cache directory under
 * a live process, so nothing about the directory is remembered between uses. [elapsed] is the
 * clock since boot every process shares, which the last clear is marked in.
 */
internal class LogFile(private val directory: () -> File, private val elapsed: () -> Long) {

    private val threads = ReentrantLock()
    private var lockChannel: FileChannel? = null
    private var linesSinceSizeCheck = LINES_BETWEEN_SIZE_CHECKS
    private var bytesSinceSizeCheck = 0
    private var clearedStamp = 0L
    private var clearedAt = 0L

    /** Set by whichever process learns the screen's choice, 0 or less keeps the default. */
    @Volatile
    var limitBytes = DEFAULT_LIMIT_BYTES
        set(value) {
            field = if (value > 0L) value else DEFAULT_LIMIT_BYTES
        }

    private val rotateAbove get() = limitBytes / 2

    private val current get() = File(directory(), CURRENT_NAME)
    private val rotated get() = File(directory(), ROTATED_NAME)
    private val lockFile get() = File(directory(), LOCK_NAME)
    private val clearedFile get() = File(directory(), CLEARED_NAME)

    fun ensureDirectory(): Boolean {
        val target = directory()
        return target.isDirectory || target.mkdirs() || target.isDirectory
    }

    /**
     * One `write` per line: a single append is what keeps lines of two processes from interleaving.
     * A line [bornAt] before the last clear of any process is dropped, its queue was not the one the clear awaited.
     */
    fun append(line: ByteArray, bornAt: Long) {
        if (bornBeforeClear(bornAt)) return
        rotateWhenDue(line.size)
        try {
            write(line)
        } catch (e: FileNotFoundException) {
            linesSinceSizeCheck = LINES_BETWEEN_SIZE_CHECKS
            if (!ensureDirectory()) {
                NativeLog.e(TAG, "The log directory could not be created")
                return
            }
            try {
                write(line)
            } catch (retry: IOException) {
                NativeLog.e(TAG, "A log line was not written: $retry")
            }
        } catch (e: IOException) {
            NativeLog.e(TAG, "A log line was not written: $e")
        }
    }

    private fun write(line: ByteArray) {
        FileOutputStream(current, true).use { it.write(line) }
    }

    private fun rotateWhenDue(lineSize: Int) {
        linesSinceSizeCheck++
        bytesSinceSizeCheck += lineSize
        if (linesSinceSizeCheck < LINES_BETWEEN_SIZE_CHECKS && bytesSinceSizeCheck < BYTES_BETWEEN_SIZE_CHECKS) return
        linesSinceSizeCheck = 0
        bytesSinceSizeCheck = 0
        if (current.length() <= rotateAbove) return
        locked(wait = false) {
            val source = current
            if (source.length() > rotateAbove) {
                try {
                    Files.move(source.toPath(), rotated.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
                } catch (e: IOException) {
                    NativeLog.e(TAG, "The log was not rotated: $e")
                }
            }
            Unit
        }
    }

    /**
     * Brings what a larger limit left behind within [limitBytes] at once: the rotated file goes, and of
     * a current one past half of the limit only its newest whole lines stay, as the rotated file.
     */
    fun trim() {
        locked(wait = true) {
            if (rotated.length() + current.length() <= limitBytes) return@locked
            rotated.delete()
            val source = current
            if (source.length() <= rotateAbove) return@locked
            try {
                val newest = newestLines(source, rotateAbove)
                FileOutputStream(rotated).use { it.write(newest.bytes, newest.start, newest.size) }
                source.delete()
            } catch (e: IOException) {
                NativeLog.e(TAG, "The log was not trimmed: $e")
            }
        }
    }

    /** Whether [trim] has anything to do, cheap enough for a process start. */
    fun oversized(): Boolean = rotated.length() + current.length() > limitBytes

    /** The whole file when it fits in [bytes], otherwise its newest whole lines within them. */
    private fun newestLines(source: File, bytes: Long): Tail =
        RandomAccessFile(source, "r").use { input ->
            val length = input.length()
            val tail = ByteArray(minOf(bytes, length).toInt())
            input.seek(length - tail.size)
            input.readFully(tail)
            if (tail.size.toLong() == length) return@use Tail(tail)
            val firstWhole = tail.indexOf('\n'.code.toByte()) + 1
            Tail(tail, if (firstWhole == 0) tail.size else firstWhole)
        }

    /**
     * The rotated file, then the current one, within [limitBytes] taken from the newest end: a file an
     * older build or a crash left past the limit is never read whole. A failed read leaves its error text.
     * The lock covers the reading alone, every process waits on it.
     */
    fun read(): LogText {
        val (tails, cutOlder) = locked(wait = true, ::newestTails) ?: return LogText("", cutOlder = false, bytes = 0L)
        val texts = tails.map(Tail::text)
        val bytes = tails.indices.sumOf { index ->
            val text = texts[index]
            if (REPLACEMENT in text) text.toByteArray(Charsets.UTF_8).size.toLong() else tails[index].size.toLong()
        }
        return LogText(texts.singleOrNull() ?: texts.joinToString(""), cutOlder, bytes)
    }

    /** Oldest first, and whether older lines were left out. */
    private fun newestTails(): Pair<List<Tail>, Boolean> {
        var left = limitBytes
        var cutOlder = false
        val tails = ArrayList<Tail>(2)
        for (file in listOf(current, rotated)) {
            if (!file.exists()) continue
            if (left <= 0L) {
                cutOlder = true
                continue
            }
            try {
                val whole = file.length() <= left
                if (!whole) cutOlder = true
                val tail = newestLines(file, left)
                // Anything older would be read past a gap.
                left = if (whole) left - tail.size else 0L
                tails += tail
            } catch (e: IOException) {
                tails += Tail(e.toString().toByteArray(Charsets.UTF_8))
            }
        }
        return tails.asReversed() to cutOlder
    }

    /**
     * The mark goes first, so a line another process is about to write is already judged by it.
     * Without the mark such a line comes back and the clear is not reported done.
     */
    fun deleteAll(): Boolean = locked(wait = true) {
        val marked = try {
            clearedFile.writeText(elapsed().toString())
            true
        } catch (e: IOException) {
            NativeLog.e(TAG, "The clear was not marked: $e")
            false
        }
        current.delete()
        rotated.delete()
        marked && !current.exists() && !rotated.exists()
    } ?: false

    /** A mark ahead of the clock is one from before a reboot, which no line of this boot predates. */
    private fun bornBeforeClear(bornAt: Long): Boolean {
        val mark = clearMark()
        return bornAt < mark && mark <= elapsed()
    }

    private fun clearMark(): Long {
        val file = clearedFile
        val stamp = file.lastModified()
        if (stamp == clearedStamp) return clearedAt
        clearedStamp = stamp
        clearedAt = if (stamp == 0L) {
            0L
        } else {
            try {
                file.readText().trim().toLongOrNull() ?: 0L
            } catch (e: IOException) {
                NativeLog.e(TAG, "The clear mark is unreadable: $e")
                0L
            }
        }
        return clearedAt
    }

    fun close() {
        threads.lock()
        try {
            closeChannel()
        } finally {
            threads.unlock()
        }
    }

    /** Null when a lock was busy or failed, [action] has not run then. */
    internal fun <R : Any> locked(wait: Boolean, action: () -> R): R? {
        if (wait) threads.lock() else if (!threads.tryLock()) return null
        try {
            val fileLock = acquire(wait) ?: return null
            try {
                return action()
            } finally {
                release(fileLock)
            }
        } finally {
            threads.unlock()
        }
    }

    private fun acquire(wait: Boolean): FileLock? {
        if (!ensureDirectory()) {
            NativeLog.e(TAG, "The log directory could not be created")
            return null
        }
        return try {
            val channel = openChannel()
            if (wait) channel.lock() else channel.tryLock()
        } catch (e: IOException) {
            NativeLog.e(TAG, "The log lock was not taken: $e")
            null
        } catch (e: OverlappingFileLockException) {
            NativeLog.e(TAG, "The log lock was not taken: $e")
            null
        }
    }

    private fun release(lock: FileLock) {
        try {
            lock.release()
        } catch (e: IOException) {
            NativeLog.e(TAG, "The log lock was not released: $e")
        }
    }

    /** A channel that outlived its file would lock a file nobody else can open any more. */
    private fun openChannel(): FileChannel {
        val file = lockFile
        val existing = lockChannel
        if (existing != null && existing.isOpen && file.exists()) return existing
        closeChannel()
        return FileChannel.open(file.toPath(), CREATE, WRITE).also { lockChannel = it }
    }

    private fun closeChannel() {
        try {
            lockChannel?.close()
        } catch (e: IOException) {
            NativeLog.e(TAG, "The log lock channel did not close: $e")
        }
        lockChannel = null
    }
}
