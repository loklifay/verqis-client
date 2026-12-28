package io.verqis.client

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.OperationCanceledException
import io.verqis.client.util.Log
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeout

private const val TAG = "ImportActivity"

/** The person who shares decides the size, and reading to the end only to refuse is a way to kill the process. */
const val IMPORT_LIMIT_BYTES = 8 * 1024 * 1024

/** A cloud provider may download the file first, and one that never answers must not hold the screen. */
const val IMPORT_DEADLINE_MILLIS = 120_000L

private const val TEXT = "text/plain"
private const val BINARY = "application/octet-stream"
private const val SCHEME_FILE = "file"
private const val CHUNK_BYTES = 64 * 1024
private const val STATE_IN_FLIGHT = "inFlight"
private const val EXTRA_REQUEST = "io.verqis.client.import.request"
private const val EXTRA_SOURCE = "io.verqis.client.import.source"
private const val SCHEME_ANDROID_APP = "android-app"
private const val SOURCE_LIMIT = 100

/** What one intent asks to import. */
sealed interface ImportRequest {
    data class Text(val text: String) : ImportRequest

    data class Stream(val uri: Uri) : ImportRequest

    data object None : ImportRequest
}

/**
 * A link is read as the raw string: parsing lowercases the authority, and the body of `vpn://`
 * is case-sensitive base64url.
 */
fun importRequestOf(intent: Intent): ImportRequest = when (intent.action) {
    Intent.ACTION_VIEW -> {
        val data = intent.data
        when {
            data == null -> ImportRequest.None
            data.scheme == ContentResolver.SCHEME_CONTENT -> ImportRequest.Stream(data)
            // It would open with the app's own rights, its private files included.
            data.scheme == SCHEME_FILE -> {
                Log.w(TAG, "A file path was refused")
                ImportRequest.None
            }
            else -> intent.dataString?.let(ImportRequest::Text) ?: ImportRequest.None
        }
    }
    Intent.ACTION_SEND -> when (intent.type?.substringBefore(';')?.trim()?.lowercase()) {
        BINARY -> streamOf(intent)
        // A `.conf` is often shared as text, with the file in the stream and no text at all.
        TEXT -> intent.getStringExtra(Intent.EXTRA_TEXT)?.let(ImportRequest::Text) ?: streamOf(intent)
        else -> ImportRequest.None
    }
    else -> ImportRequest.None
}

private fun streamOf(intent: Intent): ImportRequest {
    val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
    } else {
        @Suppress("DEPRECATION")
        intent.getParcelableExtra(Intent.EXTRA_STREAM)
    }
    if (uri == null) return ImportRequest.None
    if (uri.scheme != ContentResolver.SCHEME_CONTENT) {
        Log.w(TAG, "A shared stream that is not content was refused")
        return ImportRequest.None
    }
    return ImportRequest.Stream(uri)
}

/**
 * Who opened the link, as [Activity.getReferrer] tells it: the sender may set it itself, so it is
 * shown and never trusted. A page is named by its host alone, this app and anything else by nothing.
 */
fun sourceOf(referrer: Uri?, ownPackage: String, labelOf: (String) -> String?): String? {
    val host = referrer?.host?.takeIf { it.isNotBlank() } ?: return null
    val source = when (referrer.scheme) {
        SCHEME_ANDROID_APP -> if (host == ownPackage) return null else recipientOf(labelOf(host) ?: host, host)
        "http", "https" -> host
        else -> return null
    }
    return source.take(SOURCE_LIMIT)
}

/** Null past [limit]: a file of exactly [limit] bytes is read whole, the first byte beyond ends the reading. */
fun readLimited(input: InputStream, limit: Int): ByteArray? {
    val read = ByteArrayOutputStream()
    val chunk = ByteArray(CHUNK_BYTES)
    while (true) {
        val count = input.read(chunk)
        if (count < 0) return read.toByteArray()
        if (read.size() + count > limit) return null
        read.write(chunk, 0, count)
    }
}

/** One read of a shared file, which a closed screen or the deadline abandons without waiting for the provider. */
internal class SharedFileRead(private val open: (CancellationSignal) -> InputStream?) {
    private val signal = CancellationSignal()
    private var stream: InputStream? = null
    private var abandoned = false

    /** Blocks, null for anything not read whole. */
    fun read(): ByteArray? = try {
        readOpened()
    } catch (e: IOException) {
        if (!isAbandoned()) Log.w(TAG, "The shared file was not read: ${e.javaClass.simpleName}")
        null
    } catch (e: SecurityException) {
        Log.w(TAG, "The shared file was not read: ${e.javaClass.simpleName}")
        null
    } catch (e: OperationCanceledException) {
        null
    }

    private fun readOpened(): ByteArray? {
        val opened = open(signal)
        if (opened == null) {
            Log.w(TAG, "The shared file did not open")
            return null
        }
        return opened.use {
            val wanted = synchronized(this) {
                stream = opened
                !abandoned
            }
            if (!wanted) return null
            readLimited(it, IMPORT_LIMIT_BYTES).also { bytes ->
                if (bytes == null) Log.w(TAG, "The shared file is larger than $IMPORT_LIMIT_BYTES bytes")
            }
        }
    }

    /** The signal reaches a provider still opening. Closing the descriptor wakes a read blocked on it. */
    fun abandon() {
        val opened = synchronized(this) {
            abandoned = true
            stream
        }
        signal.cancel()
        try {
            opened?.close()
        } catch (e: IOException) {
            Log.d(TAG, "The abandoned shared file did not close: ${e.javaClass.simpleName}")
        }
    }

    private fun isAbandoned() = synchronized(this) { abandoned }
}

/**
 * Takes configs from links, «Share» and «Open with» without starting the Flutter engine, hands
 * them to the import queue and opens the app. Finishes once every intent it got is done.
 */
class ImportActivity : Activity() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** Taken and not yet delivered. A recreated screen takes them again, as the current intent alone loses the rest. */
    private val inFlight = mutableListOf<Intent>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val saved = savedInstanceState?.let(::savedIntents)
        if (saved != null) {
            val pending = saved.filter { requestOf(it)?.let(ImportQueue.process::delivered) != true }
            pending.forEach(::take)
            if (pending.isEmpty()) finish()
            return
        }
        val received: Intent? = intent
        if (received == null) {
            finish()
            return
        }
        take(tagged(received))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        take(tagged(intent))
    }

    /** Named by this process alone: a sender's own name could pass one request for another. */
    private fun tagged(intent: Intent): Intent = Intent(intent)
        .putExtra(EXTRA_REQUEST, UUID.randomUUID().toString())
        .putExtra(EXTRA_SOURCE, sourceOf(referrer, packageName, ::labelOf))

    private fun labelOf(packageName: String): String? = try {
        packageManager.getApplicationInfo(packageName, 0).loadLabel(packageManager).toString()
    } catch (e: PackageManager.NameNotFoundException) {
        Log.d(TAG, "The opener has no label: ${e.javaClass.simpleName}")
        null
    }

    private fun requestOf(intent: Intent): String? = intent.getStringExtra(EXTRA_REQUEST)

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putParcelableArrayList(STATE_IN_FLIGHT, ArrayList(inFlight))
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun savedIntents(state: Bundle): List<Intent>? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            state.getParcelableArrayList(STATE_IN_FLIGHT, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            state.getParcelableArrayList(STATE_IN_FLIGHT)
        }

    private fun take(intent: Intent) {
        inFlight += intent
        scope.launch {
            try {
                importedOf(importRequestOf(intent), intent.getStringExtra(EXTRA_SOURCE))
                    ?.let { deliver(it, requestOf(intent)) }
            } finally {
                inFlight.remove(intent)
                if (inFlight.isEmpty()) finish()
            }
        }
    }

    private suspend fun importedOf(request: ImportRequest, source: String?): Imported? = when (request) {
        is ImportRequest.Text -> request.text.takeIf { it.isNotBlank() }?.let { Imported.Text(it, source) }
        is ImportRequest.Stream -> read(request.uri)?.takeIf { it.isNotEmpty() }?.let(Imported::File)
        ImportRequest.None -> null
    }

    /**
     * Only `content://`: the right to read comes with the URI. A provider may be on the network, so the
     * read runs detached and a cancelled one is abandoned rather than waited for.
     */
    private suspend fun read(uri: Uri): ByteArray? {
        val resolver = applicationContext.contentResolver
        val attempt = SharedFileRead { signal -> resolver.openAssetFileDescriptor(uri, "r", signal)?.createInputStream() }
        return try {
            withTimeout(IMPORT_DEADLINE_MILLIS) {
                suspendCancellableCoroutine { waiting ->
                    waiting.invokeOnCancellation { attempt.abandon() }
                    Dispatchers.IO.asExecutor().execute { waiting.resumeWith(runCatching { attempt.read() }) }
                }
            }
        } catch (e: TimeoutCancellationException) {
            Log.w(TAG, "The shared file was not read within $IMPORT_DEADLINE_MILLIS ms")
            null
        }
    }

    /** Through the launch intent, which leads to whichever launcher alias is enabled now. */
    private fun deliver(item: Imported, request: String?) {
        ImportQueue.process.offer(item, request)
        val launch = packageManager.getLaunchIntentForPackage(packageName) ?: return
        try {
            startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (e: ActivityNotFoundException) {
            Log.w(TAG, "The app did not open: ${e.javaClass.simpleName}")
        }
    }
}
