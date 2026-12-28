package io.verqis.client

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import io.verqis.client.service.Gate
import io.verqis.client.service.settle
import io.verqis.client.service.waitUntil
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

private const val ACTION = "io.verqis.client.test.ACT"

@RunWith(RobolectricTestRunner::class)
internal class BackgroundReceiveTest {

    private val app = RuntimeEnvironment.getApplication()

    /** How often the system heard the broadcast end, which the last receiver of an ordered one is told by. */
    private fun ended(work: suspend (Context) -> Unit): AtomicInteger {
        val ends = AtomicInteger()
        val acting = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = actInBackground(context, "Test", ACTION, work)
        }
        app.registerReceiver(acting, IntentFilter(ACTION), Context.RECEIVER_NOT_EXPORTED)
        app.sendOrderedBroadcast(Intent(ACTION).setPackage(app.packageName), null, object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                ends.incrementAndGet()
            }
        }, null, 0, null, null)
        return ends
    }

    @Test
    fun `a broadcast is held open until its work ended`() {
        val gate = Gate().apply { close() }

        val ends = ended { gate.pass() }
        waitUntil("the work") { gate.entered.get() == 1 }
        settle(50)
        assertEquals(0, ends.get())

        gate.open()
        waitUntil("the end") { ends.get() > 0 }
        settle(50)
        assertEquals(1, ends.get())
    }

    @Test
    fun `a broadcast whose work failed ends once too`() {
        val ends = ended { throw IOException("The store is gone") }

        waitUntil("the end") { ends.get() > 0 }
        settle(50)
        assertEquals(1, ends.get())
    }

    @Test
    fun `an action that is not theirs starts nothing`() {
        listOf(BootReturnReceiver(), SubscriptionReminderReceiver()).forEach { receiver ->
            receiver.onReceive(app, Intent(Intent.ACTION_LOCKED_BOOT_COMPLETED))

            assertFalse(shadowOf(receiver).wentAsync())
        }
    }
}
