package io.verqis.client.flutter

import android.app.ActivityManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import io.verqis.client.MSG_PROBE_DOCUMENT
import io.verqis.client.MSG_VALIDATE_REJECTION
import io.verqis.client.QUESTION_CANCEL
import io.verqis.client.QUESTION_PROBE
import io.verqis.client.QUESTION_VALIDATE
import io.verqis.client.XrayProbeService
import io.verqis.client.flutter.NoAnswerException
import io.verqis.client.flutter.PendingQuestions
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.XrayProbeRequest
import io.verqis.client.util.Log
import io.verqis.client.flutter.pigeon.FlutterError
import io.verqis.client.protocol.ErrorCode

private const val TAG = "XrayProbeClient"

/** The list probes entrances one after another, as a process per entrance would reload the engine. */
private const val IDLE_BEFORE_UNBIND_MILLIS = 10_000L

/**
 * Past the probes' own timeouts, which start only once the engine is loaded, and inside the
 * screen's ten seconds, so this side has let go before the screen gives up.
 */
private const val PROBE_MARGIN_MILLIS = 8_000L

/** The entrances asked together on any phone, the client's own deadlines assume no more. */
private const val FEWEST_AT_ONCE = 16

private const val MOST_AT_ONCE = 64

/**
 * The cores the probe raises together when it cannot raise one for the whole batch, each document on
 * its own: so many waves of the timeout is what a batch may take, however many it was asked at once.
 */
private const val PROBE_CORES_APART = 8

/** The timeouts [count] documents asked [atOnce] together may take, the probe falling back to cores apart. */
internal fun probeWaves(count: Int, atOnce: Int): Int {
    val together = atOnce.coerceIn(1, PROBE_CORES_APART)
    return ((count + together - 1) / together).coerceAtLeast(1)
}

/** The timeouts [asked] may take in turn: every door at once, then up to three greetings. */
internal fun reachMillis(asked: XrayProbeRequest): Long = asked.timeoutMillis.toLong() * if (asked.documents.isEmpty()) 1 else 4

private const val GIBIBYTE = 1L shl 30

/** Each entrance asked is a connection and a handshake in the probe process, so a small phone asks fewer. */
internal fun probeCoresByMemory(context: Context): Int {
    val manager = context.getSystemService(ActivityManager::class.java) ?: return FEWEST_AT_ONCE
    if (manager.isLowRamDevice) return FEWEST_AT_ONCE
    val memory = ActivityManager.MemoryInfo().also(manager::getMemoryInfo)
    return when (memory.totalMem / GIBIBYTE) {
        in 0 until 4 -> FEWEST_AT_ONCE
        in 4 until 8 -> 32
        else -> MOST_AT_ONCE
    }
}

/** Inside the screen's fifteen seconds, for the same reason. */
private const val VALIDATE_DEADLINE_MILLIS = 12_000L

/** Main thread only: both the channel handlers and the replies arrive there. */
internal class XrayProbeClient(
    private val context: Context,
    private val probeMargin: Long = PROBE_MARGIN_MILLIS,
    private val validateDeadline: Long = VALIDATE_DEADLINE_MILLIS,
    private val mostAtOnce: Int = probeCoresByMemory(context)
) {

    private val handler = Handler(Looper.getMainLooper())
    private val questions = PendingQuestions()
    private val unsent = mutableListOf<Message>()

    /** The question each caller's batch went as. */
    private val batches = mutableMapOf<Long, Int>()
    private var service: Messenger? = null
    private var connection: ServiceConnection? = null

    private val replies = Messenger(Handler(Looper.getMainLooper()) { message ->
        onAnswer(message.data)
        true
    })

    private val unbindWhenIdle = Runnable { if (questions.isEmpty) unbind() }

    /**
     * The JSON array of answers the core gives, one per document, [atOnce] together at most.
     * A [freezeHost] asks that host past the freeze threshold. [batch] is the caller's number for [cancel].
     */
    suspend fun probe(documents: List<String>, timeoutMillis: Int, atOnce: Int, freezeHost: String?, batch: Long? = null): String {
        val cores = atOnce.coerceIn(1, mostAtOnce)
        val answer = ask(
            QUESTION_PROBE,
            XrayProbeRequest(documents, timeoutMillis, cores, freezeHost.orEmpty()).putInto(Bundle()),
            timeoutMillis.toLong() * probeWaves(documents.size, cores) + probeMargin,
            batch
        )
        return answer.getString(ChannelKeys.PROBE_ANSWERS).orEmpty()
    }

    /** How far a connection to a server gets, as [io.verqis.client.xray.CancellableProbe.reach] answers it. */
    suspend fun reach(asked: XrayProbeRequest): String =
        ask(QUESTION_PROBE, asked.putInto(Bundle()), reachMillis(asked) + probeMargin)
            .getString(ChannelKeys.PROBE_ANSWERS).orEmpty()

    suspend fun validate(document: String): String? =
        ask(
            QUESTION_VALIDATE,
            Bundle().apply { putString(MSG_PROBE_DOCUMENT, document) },
            validateDeadline
        ).getString(MSG_VALIDATE_REJECTION)

    /** Fails the [probe] call numbered [batch] at once and ends its batch in the process. */
    fun cancel(batch: Long) {
        val question = batches.remove(batch) ?: return
        questions.fail(question, "Cancelled")
        val waiting = unsent.removeAll { it.data.getInt(ChannelKeys.PROBE_REQUEST) == question }
        if (!waiting) cancelInProcess(question)
    }

    private suspend fun ask(kind: Int, arguments: Bundle, deadlineMillis: Long, batch: Long? = null): Bundle {
        handler.removeCallbacks(unbindWhenIdle)
        var asked: Message? = null
        var number = 0
        val answer = try {
            questions.ask(deadlineMillis) { question ->
                number = question
                batch?.let { batches[it] = question }
                val message = Message.obtain().apply {
                    what = kind
                    data = arguments.apply { putInt(ChannelKeys.PROBE_REQUEST, question) }
                    replyTo = replies
                }
                asked = message
                val bound = service
                if (bound != null) {
                    send(bound, message)
                } else {
                    unsent += message
                    bind()
                }
            }
        } catch (e: NoAnswerException) {
            val sent = asked?.let { !unsent.remove(it) } ?: false
            if (e.expired && sent) letGo(kind, number)
            throw FlutterError(ErrorCode.SERVICE_UNAVAILABLE.wire, e.message)
        } finally {
            batch?.let { batches.remove(it) }
            asked?.let { unsent.remove(it) }
            unbindWhenQuiet()
        }
        answer.getString(ChannelKeys.ERROR)?.let { throw FlutterError(ErrorCode.TUNNEL_ERROR.wire, it) }
        return answer
    }

    /** A probe ends by its number and its neighbours run on, a check cannot be ended, so its process goes. */
    private fun letGo(kind: Int, question: Int) {
        if (kind == QUESTION_PROBE) {
            cancelInProcess(question)
            return
        }
        Log.w(TAG, "The probe process answered nothing in time; letting it go")
        failAll("The probe process stopped answering")
        unbind()
    }

    private fun cancelInProcess(question: Int) {
        val bound = service ?: return
        send(bound, Message.obtain().apply {
            what = QUESTION_CANCEL
            data = Bundle().apply { putInt(ChannelKeys.PROBE_REQUEST, question) }
            replyTo = replies
        })
    }

    /** A caller left waiting would wait for ever. */
    fun close() {
        handler.removeCallbacks(unbindWhenIdle)
        failAll("The app detached from the engine")
        unbind()
    }

    private fun bind() {
        if (connection != null) return
        val binding = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                val messenger = binder?.let(::Messenger) ?: return
                service = messenger
                val waiting = unsent.toList()
                unsent.clear()
                waiting.forEach { send(messenger, it) }
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                Log.w(TAG, "The probe process went away")
                service = null
                failAll("The probe process went away")
                unbindWhenQuiet()
            }

            override fun onBindingDied(name: ComponentName?) {
                failAll("The binding to the probe process died")
                unbind()
            }

            override fun onNullBinding(name: ComponentName?) {
                failAll("The probe process refused the binding")
                unbind()
            }
        }
        connection = binding
        val intent = Intent(context, XrayProbeService::class.java)
        if (!context.bindService(intent, binding, Context.BIND_AUTO_CREATE)) {
            Log.w(TAG, "The system would not bind the probe process")
            failAll("The probe process could not be bound")
            unbind()
        }
    }

    private fun unbind() {
        val binding = connection ?: return
        connection = null
        service = null
        try {
            context.unbindService(binding)
        } catch (e: IllegalArgumentException) {
            Log.v(TAG, "Nothing to unbind: ${e.message}")
        }
    }

    private fun send(messenger: Messenger, message: Message) {
        try {
            messenger.send(message)
        } catch (e: RemoteException) {
            questions.fail(message.data.getInt(ChannelKeys.PROBE_REQUEST), e.javaClass.simpleName)
        }
    }

    /** A late answer finds its question gone and is dropped. */
    private fun onAnswer(data: Bundle?) {
        val answer = data ?: return
        questions.answer(answer.getInt(ChannelKeys.PROBE_REQUEST), answer)
    }

    /** A process the system recreated with BIND_AUTO_CREATE would otherwise live as long as the app. */
    private fun unbindWhenQuiet() {
        if (!questions.isEmpty) return
        handler.removeCallbacks(unbindWhenIdle)
        handler.postDelayed(unbindWhenIdle, IDLE_BEFORE_UNBIND_MILLIS)
    }

    private fun failAll(reason: String) {
        unsent.clear()
        questions.failAll(reason)
    }
}
