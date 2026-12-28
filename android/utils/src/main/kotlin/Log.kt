package io.verqis.client.util

import android.content.Context
import android.os.Build
import android.os.Process
import android.os.SystemClock
import java.io.File
import java.io.IOException
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import android.util.Log as NativeLog

private const val TAG = "Log"
private const val QUEUE_CAPACITY = 4096
private const val SYSTEM_DUMP_LIMIT_MILLIS = 5_000L
private const val SYSTEM_DUMP_SETTLE_MILLIS = 200L

private val FILE_TIME: DateTimeFormatter =
    DateTimeFormatter.ofPattern("MM-dd HH:mm:ss.SSS'Z'", Locale.ROOT).withZone(ZoneOffset.UTC)

private val SINCE_FORMAT: DateTimeFormatter =
    DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm:ss.SSS", Locale.ROOT)

private val EPOCH_SINCE = Regex("""\d+""")

private val YEARLESS_SINCE = Regex("""\d{2}-\d{2} .*""")

internal enum class Level(val letter: Char, val priority: Int) {
    VERBOSE('V', NativeLog.VERBOSE),
    DEBUG('D', NativeLog.DEBUG),
    INFO('I', NativeLog.INFO),
    WARN('W', NativeLog.WARN),
    ERROR('E', NativeLog.ERROR),
    FATAL('F', NativeLog.ASSERT)
}

private class Line(
    val level: Level,
    val tag: String,
    val message: String,
    val millis: Long,
    val bornAt: Long,
    val threadName: String,
    val threadId: Int,
    val toFile: Boolean,
    val toLogcat: Boolean
) {
    val redacted: String by lazy { redact(message) }

    fun rendered(): String =
        "${FILE_TIME.format(Instant.ofEpochMilli(millis))} ${Process.myPid()} $threadId ${level.letter} " +
            "[$threadName] $tag: $redacted\n"
}

/** Three parts, kept apart: the screen and the diagnostic snapshot show each under its own title. */
data class CollectedLogs(
    val header: String,
    val own: String,
    val system: String,
    val cutOlder: Boolean = false,
    val ownBytes: Long = 0L
)

/**
 * Epoch milliseconds as the local time of [now]'s zone, which `logcat -T` reads. The older formats hold a
 * local time of an unknown zone, and one without a year lands in the latest year that is not future.
 */
internal fun logcatCutoff(stored: String, now: ZonedDateTime): String? {
    if (stored.isEmpty()) return null
    if (EPOCH_SINCE.matches(stored)) {
        val cleared = stored.toLongOrNull() ?: return null
        return SINCE_FORMAT.format(Instant.ofEpochMilli(cleared).atZone(now.zone))
    }
    if (!YEARLESS_SINCE.matches(stored)) return stored
    return try {
        val thisYear = LocalDateTime.parse("${now.year}-$stored", SINCE_FORMAT)
        val future = thisYear.isAfter(now.toLocalDateTime())
        SINCE_FORMAT.format(if (future) LocalDateTime.parse("${now.year - 1}-$stored", SINCE_FORMAT) else thisYear)
    } catch (e: DateTimeParseException) {
        NativeLog.w(TAG, "The stored logcat cutoff is unreadable, the dump is not cut: $e")
        null
    }
}

internal fun logcatCommand(since: String?): List<String> = buildList {
    add("logcat")
    add("-d")
    if (since != null) {
        add("-T")
        add(since)
    }
    add("GoLog:V")
    add("*:W")
}

/** [until] is epoch milliseconds, 0 for no end. */
private class Saving(val on: Boolean, val until: Long) {
    companion object {
        val OFF = Saving(on = false, until = 0L)
    }
}

/**
 * The log of every process of the app. Lines are redacted and written on one background thread, in
 * call order. Only a fatal line is synchronous, as it may be the last thing the process does.
 */
object Log {
    @Volatile
    private var appContext: Context? = null

    @Volatile
    private var file: LogFile? = null

    /** Read on every line, so a process that outlives the window stops on time by itself. */
    private val saving = AtomicReference(Saving.OFF)

    private val queue = LineQueue<Line>(QUEUE_CAPACITY, ::write, ::reportDropped)
    private val shutdownHookAdded = AtomicBoolean(false)

    internal var debugBuild = BuildConfig.DEBUG
    internal var clock: () -> Long = System::currentTimeMillis
    internal var elapsed: () -> Long = SystemClock::elapsedRealtime
    internal var offThread: (() -> Unit) -> Unit = { thread(name = "log-trim") { it() } }
    internal var startProcess: (List<String>) -> java.lang.Process =
        { ProcessBuilder(it).redirectErrorStream(true).start() }

    val isSaving: Boolean get() = savesNow()

    /** Called from every process's `Application.onCreate`, after [Prefs.init]. */
    fun init(context: Context) {
        val application = context.applicationContext ?: context
        file?.close()
        val logFile = LogFile({ File(application.cacheDir, "logs") }, { elapsed() })
        file = logFile
        appContext = application
        LogAliases.init(application.noBackupFilesDir)
        applySaving(
            Prefs.ui.read<Boolean>(Prefs.SAVE_LOGS),
            Prefs.ui.read<Long>(Prefs.SAVE_LOGS_UNTIL),
            Prefs.ui.read<Long>(Prefs.SAVE_LOGS_LIMIT)
        )
        // A file an older build left past the limit is otherwise trimmed only when the limit changes.
        if (logFile.oversized()) offThread(logFile::trim)
        if (shutdownHookAdded.compareAndSet(false, true)) {
            // Covers a stop through System.exit, a service killed outright flushes in onDestroy.
            Runtime.getRuntime().addShutdownHook(Thread(::flush))
        }
    }

    /** Tests of what happens before any initialization. */
    internal fun forget() {
        file?.close()
        file = null
        appContext = null
    }

    fun v(tag: String, message: Any?) = log(Level.VERBOSE, tag, message)
    fun d(tag: String, message: Any?) = log(Level.DEBUG, tag, message)
    fun i(tag: String, message: Any?) = log(Level.INFO, tag, message)
    fun w(tag: String, message: Any?) = log(Level.WARN, tag, message)
    fun e(tag: String, message: Any?) = log(Level.ERROR, tag, message)

    fun f(tag: String, message: Any?) {
        val saves = savesNow()
        val line = line(Level.FATAL, tag, message, toFile = saves, toLogcat = false)
        if (line.toFile) post(line)
        flush()
        NativeLog.wtf(tag, line.redacted)
    }

    /** An error that should never happen, kept in the process's ring of [Failures] as well. */
    fun unexpected(tag: String, kind: Unexpected, message: Any?) {
        e(tag, message)
        Failures.record(kind)
    }

    /**
     * The screen's process only: applies the choice and persists all of it, as [saving] alone goes off at the
     * deadline. [until] is epoch milliseconds, 0 for no end. [limit] bounds the file in bytes, 0 for the
     * default, and a smaller one trims what is already written, off this thread.
     */
    fun setSaving(enabled: Boolean, until: Long, limit: Long) {
        val applied = applySaving(enabled, until, limit)
        val limitChanged = Prefs.ui.read<Long>(Prefs.SAVE_LOGS_LIMIT) != limit
        Prefs.ui.edit {
            if (applied == enabled) putBoolean(Prefs.SAVE_LOGS, enabled)
            putLong(Prefs.SAVE_LOGS_UNTIL, until)
            putLong(Prefs.SAVE_LOGS_LIMIT, limit)
        }
        if (limitChanged) {
            val logFile = file ?: return
            offThread {
                flush()
                logFile.trim()
            }
        }
    }

    /** Every other process: applies the value the screen decided and stores nothing. */
    fun followSaving(enabled: Boolean, until: Long, limit: Long) {
        applySaving(enabled, until, limit)
    }

    fun flush() = queue.flush()

    /** For an engine that redacts its own lines: the alias key now and on every replacement. */
    fun followAliasKey(listener: (ByteArray?) -> Unit) = LogAliases.follow(listener)

    /** The screen's process, off the main thread, false when a log file outlived the clear. */
    fun clear(): Boolean {
        Failures.clear()
        flush()
        val logFile = file ?: return true
        val deleted = logFile.deleteAll()
        if (!deleted) NativeLog.e(TAG, "The log files were not all deleted")
        LogAliases.rotate()
        Prefs.ui.write(Prefs.LOGCAT_SINCE, clock().toString())
        return deleted
    }

    /** The screen's process, off the main thread: reads megabytes and waits for an outside process. */
    fun collect(): CollectedLogs {
        val logFile = file ?: return CollectedLogs("", "", "")
        flush()
        val (own, cutOlder, ownBytes) = logFile.read()
        val now = Instant.ofEpochMilli(clock()).atZone(ZoneId.systemDefault())
        val system = systemDump(logcatCutoff(Prefs.ui.read<String>(Prefs.LOGCAT_SINCE), now))
        if (own.isBlank() && system.isBlank()) return CollectedLogs("", "", "")
        return CollectedLogs(header(), own, system, cutOlder, ownBytes)
    }

    private fun log(level: Level, tag: String, message: Any?) {
        val saves = savesNow()
        val toFile = when (level) {
            Level.VERBOSE -> false
            else -> saves
        }
        val toLogcat = when (level) {
            Level.VERBOSE -> debugBuild
            Level.DEBUG -> debugBuild || saves
            else -> true
        }
        if (!toFile && !toLogcat) return
        post(line(level, tag, message, toFile, toLogcat))
    }

    private fun line(level: Level, tag: String, message: Any?, toFile: Boolean, toLogcat: Boolean) = Line(
        level = level,
        tag = tag,
        message = message.toString(),
        millis = clock(),
        bornAt = elapsed(),
        threadName = Thread.currentThread().name,
        threadId = Process.myTid(),
        toFile = toFile,
        toLogcat = toLogcat
    )

    private fun post(line: Line) {
        if (!queue.post(line)) NativeLog.e(TAG, "The log writer is unavailable, a line was lost")
    }

    private fun applySaving(enabled: Boolean, until: Long, limit: Long): Boolean {
        file?.limitBytes = limit
        val value = enabled && file?.ensureDirectory() == true
        if (enabled && !value) NativeLog.e(TAG, "The log directory could not be created, logging stays off")
        saving.set(Saving(value, until))
        return value
    }

    /** The files themselves are dropped by the screen's process, which owns them. */
    private fun savesNow(): Boolean {
        val read = saving.get()
        if (!read.on) return false
        if (read.until <= 0L || clock() < read.until) return true
        // A choice made since this read stands.
        saving.compareAndSet(read, Saving.OFF)
        return saving.get().on
    }

    private fun write(line: Line) {
        if (line.toLogcat) NativeLog.println(line.level.priority, line.tag, line.redacted)
        if (line.toFile) file?.append(line.rendered().toByteArray(Charsets.UTF_8), line.bornAt)
    }

    private fun reportDropped(count: Int) {
        write(line(Level.WARN, TAG, "$count log lines were dropped", toFile = savesNow(), toLogcat = true))
    }

    private fun systemDump(since: String?): String {
        val process = try {
            startProcess(logcatCommand(since))
        } catch (e: IOException) {
            return redact(e.toString())
        }
        val output = StringBuffer()
        val failure = AtomicReference<IOException?>(null)
        val reader = thread(isDaemon = true, name = "logcat-reader") {
            try {
                process.inputStream.reader().use { stream ->
                    val chunk = CharArray(8192)
                    while (true) {
                        val read = stream.read(chunk)
                        if (read < 0) break
                        output.append(chunk, 0, read)
                    }
                }
            } catch (e: IOException) {
                failure.set(e)
            }
        }
        return try {
            reader.join(SYSTEM_DUMP_LIMIT_MILLIS)
            when {
                reader.isAlive -> {
                    process.destroyForcibly()
                    reader.join(SYSTEM_DUMP_SETTLE_MILLIS)
                    redact(output.toString() + "\n[logcat did not finish within the limit]")
                }
                else -> redact(failure.get()?.toString() ?: output.toString())
            }
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            ""
        } finally {
            process.destroy()
        }
    }

    private fun header(): String = buildString {
        appendLine("Model: ${Build.MODEL}")
        appendLine("Brand: ${Build.BRAND}")
        appendLine("Product: ${Build.PRODUCT}")
        appendLine("Device: ${Build.DEVICE}")
        appendLine("Codename: ${Build.VERSION.CODENAME}")
        appendLine("Release: ${Build.VERSION.RELEASE}")
        appendLine("SDK: ${Build.VERSION.SDK_INT}")
        appendLine("ABI: ${Build.SUPPORTED_ABIS.joinToString(", ")}")
    }
}
