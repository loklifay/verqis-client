package io.verqis.client

import android.app.Service
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Process
import android.os.RemoteException
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.TunnelServices
import io.verqis.client.service.XrayProbeRequest
import io.verqis.client.util.Log
import io.verqis.client.xray.CancellableProbe
import io.verqis.client.xray.XrayProbe
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

private const val TAG = "XrayProbeService"

const val MSG_PROBE_DOCUMENT = "probeDocument"
const val MSG_VALIDATE_REJECTION = "validateRejection"

/** Values of `Message.what`. */
const val QUESTION_PROBE = 1
const val QUESTION_VALIDATE = 2

/** Ends the probe its asker numbered so, and no other. Nothing answers it but the probe itself. */
const val QUESTION_CANCEL = 3

/** `xrayProbeCallsAtOnce` of the app: one more would wait out its deadline in the queue. */
private const val QUESTIONS_AT_ONCE = 4

/**
 * Its own process: `XrayService` runs only while a tunnel does, and a Go runtime loaded into the
 * screen's process would stay for its whole life.
 */
class XrayProbeService : Service() {

    /** As many questions as the app asks together, each one core asking its entrances. */
    private val worker: ExecutorService = Executors.newFixedThreadPool(QUESTIONS_AT_ONCE)

    private val inFlight = AtomicInteger()

    private val probes = ConcurrentHashMap<Pair<Messenger, Int>, CancellableProbe>()

    private val messenger by lazy(LazyThreadSafetyMode.NONE) {
        Messenger(Handler(Looper.getMainLooper()) { message ->
            ask(message.what, Bundle(message.data), message.replyTo)
            true
        })
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    /**
     * The client lets go mid-question only when the answer is overdue. A call inside the engine
     * cannot be interrupted, so the process goes with it: the next bind starts one that is free.
     */
    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
        if (inFlight.get() > 0) {
            Log.w(TAG, "Let go with a question still in the engine; ending the process")
            Process.killProcess(Process.myPid())
        }
    }

    private fun ask(kind: Int, question: Bundle, replyTo: Messenger?) {
        if (replyTo == null) return
        val request = question.getInt(ChannelKeys.PROBE_REQUEST)
        if (kind == QUESTION_CANCEL) {
            probes[replyTo to request]?.cancel()
            return
        }
        val work: Bundle.() -> Unit = when (kind) {
            QUESTION_VALIDATE -> validating(question.getString(MSG_PROBE_DOCUMENT).orEmpty())
            else -> probing(replyTo to request, XrayProbeRequest.of(question))
        }
        inFlight.incrementAndGet()
        worker.execute {
            val answer = Message.obtain().apply {
                data = Bundle().apply {
                    putInt(ChannelKeys.PROBE_REQUEST, request)
                    try {
                        work()
                    } catch (e: Exception) {
                        // The type only: the message may name the server.
                        Log.w(TAG, "Nothing could be asked: ${e.javaClass.simpleName}")
                        putString(ChannelKeys.ERROR, e.javaClass.simpleName)
                    }
                }
            }
            try {
                replyTo.send(answer)
            } catch (e: RemoteException) {
                Log.w(TAG, "The answer found nobody to take it: ${e.javaClass.simpleName}")
            } finally {
                inFlight.decrementAndGet()
            }
        }
    }

    private fun validating(document: String): Bundle.() -> Unit = {
        XrayProbe.validate(applicationContext, document)?.let { putString(MSG_VALIDATE_REJECTION, it) }
    }

    /** Opened on the thread cancels arrive on, so one sent right behind its question finds the probe. */
    private fun probing(key: Pair<Messenger, Int>, asked: XrayProbeRequest): Bundle.() -> Unit {
        val probe = try {
            TunnelServices.dependencies.xrayProbe(applicationContext)
        } catch (e: Exception) {
            return { throw e }
        }
        probes[key] = probe
        return {
            try {
                putString(ChannelKeys.PROBE_ANSWERS, asked.ask(probe))
            } finally {
                probes.remove(key, probe)
                probe.close()
            }
        }
    }
}
