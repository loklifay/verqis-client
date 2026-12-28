package io.verqis.client

import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.os.Messenger
import io.verqis.client.service.ChannelKeys
import io.verqis.client.service.FakeDependencies
import io.verqis.client.service.TunnelServices
import io.verqis.client.service.XrayProbeRequest
import io.verqis.client.service.idle
import io.verqis.client.service.waitUntil
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class XrayProbeServiceTest {

    private val dependencies = FakeDependencies()
    private val answers = CopyOnWriteArrayList<Bundle>()
    private val client = Messenger(Handler(Looper.getMainLooper()) { message ->
        answers += Bundle(message.data)
        true
    })
    private val stranger = Messenger(Handler(Looper.getMainLooper()) { true })

    @Before
    fun install() = TunnelServices.install(dependencies)

    private val channel by lazy {
        Messenger(checkNotNull(Robolectric.buildService(XrayProbeService::class.java).create().get().onBind(Intent())))
    }

    private fun send(kind: Int, request: Int, replyTo: Messenger = client) {
        channel.send(Message.obtain().apply {
            what = kind
            data = XrayProbeRequest(listOf("{}"), 1_000, 1, "").putInto(Bundle()).apply {
                putInt(ChannelKeys.PROBE_REQUEST, request)
            }
            this.replyTo = replyTo
        })
        idle()
    }

    @Test
    fun `the asker cancels its own batch by number and no other`() {
        send(QUESTION_PROBE, 6)
        send(QUESTION_PROBE, 7)
        waitUntil("both batches running") { dependencies.probes.size == 2 }
        val (sixth, seventh) = dependencies.probes

        send(QUESTION_CANCEL, 6)
        send(QUESTION_CANCEL, 7, stranger)
        send(QUESTION_CANCEL, 8)
        sixth.finish("[]")
        seventh.finish("""[{"answered":true,"roundTrip":40}]""")
        waitUntil("both answers") { answers.size == 2 }

        assertTrue(sixth.cancelled)
        assertFalse(seventh.cancelled)
        val byRequest = answers.associateBy { it.getInt(ChannelKeys.PROBE_REQUEST) }
        assertEquals("""[{"answered":true,"roundTrip":40}]""", byRequest.getValue(7).getString(ChannelKeys.PROBE_ANSWERS))
        waitUntil("the probes closed") { sixth.closed && seventh.closed }
    }
}
