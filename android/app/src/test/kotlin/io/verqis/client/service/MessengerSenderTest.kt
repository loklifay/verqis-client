package io.verqis.client.service

import android.os.Bundle
import android.os.DeadObjectException
import android.os.Handler
import android.os.IBinder
import android.os.IInterface
import android.os.Looper
import android.os.Messenger
import android.os.Parcel
import android.os.RemoteException
import java.io.FileDescriptor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** A remote end that fails each transaction with [failure]. */
private class FailingBinder(private val failure: () -> RemoteException) : IBinder {
    override fun getInterfaceDescriptor(): String = "failing"
    override fun pingBinder(): Boolean = false
    override fun isBinderAlive(): Boolean = false
    override fun queryLocalInterface(descriptor: String): IInterface? = null
    override fun dump(fd: FileDescriptor, args: Array<out String>?) {}
    override fun dumpAsync(fd: FileDescriptor, args: Array<out String>?) {}
    override fun transact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean = throw failure()
    override fun linkToDeath(recipient: IBinder.DeathRecipient, flags: Int) {}
    override fun unlinkToDeath(recipient: IBinder.DeathRecipient, flags: Int): Boolean = false
}

@RunWith(RobolectricTestRunner::class)
internal class MessengerSenderTest {

    @Test
    fun `nobody to send to is told apart from a delivery`() {
        val received = mutableListOf<Int>()
        val sender = MessengerSender("screen")

        assertFalse(sender.send(ServiceEvent.STATUS))

        sender.messenger = Messenger(Handler(Looper.getMainLooper()) {
            received += it.what
            true
        })
        assertTrue(sender.send(ServiceEvent.STATUS, Bundle()))
        idle()
        assertEquals(listOf(ServiceEvent.STATUS.ordinal), received)
    }

    @Test
    fun `a dead messenger is forgotten and reported`() {
        var dead = 0
        var failed = 0
        val sender = MessengerSender("screen", Messenger(FailingBinder { DeadObjectException() }), { dead++ }, { failed++ })

        assertFalse(sender.send(ServiceAction.REQUEST_STATUS))

        assertNull(sender.messenger)
        assertEquals(1, dead)
        assertEquals(0, failed)
    }

    @Test
    fun `another remote failure keeps the messenger and is reported`() {
        var dead = 0
        var failed = 0
        val sender = MessengerSender("screen", Messenger(FailingBinder { RemoteException("busy") }), { dead++ }, { failed++ })

        assertFalse(sender.send(ServiceAction.REQUEST_STATUS))

        assertNotNull(sender.messenger)
        assertEquals(0, dead)
        assertEquals(1, failed)
    }

    @Test
    fun `what a group is told is made once for all its clients, and not for nobody`() {
        val group = MessengerGroup()
        var made = 0
        val told = mutableListOf<String>()
        fun tell() = group.sendAll(ServiceEvent.STATUS) { Bundle().also { made++ } }
        fun join(name: String) = group.add(name, Messenger(Handler(Looper.getMainLooper()) { told.add(name) }))

        tell()
        assertEquals(0, made)

        join("screen")
        tell()
        assertEquals(1, made)

        join("tile")
        tell()
        idle()
        assertEquals(2, made)
        assertEquals(listOf("screen", "screen", "tile"), told)
    }

    @Test
    fun `the numbers of the channel are a contract`() {
        assertEquals(32, ServiceAction.entries.size)
        assertEquals(15, ServiceAction.RESUME.ordinal)
        assertEquals(18, ServiceAction.RECONFIGURE.ordinal)
        assertEquals(22, ServiceAction.NETWORK_SERVERS.ordinal)
        assertEquals(23, ServiceAction.RECENT_SESSIONS.ordinal)
        assertEquals(24, ServiceAction.FORGET_APPS_LET_THROUGH.ordinal)
        assertEquals(25, ServiceAction.CANCEL_XRAY_PROBE.ordinal)
        assertEquals(26, ServiceAction.SERVER_CIRCLE.ordinal)
        assertEquals(27, ServiceAction.FORGET_SERVERS.ordinal)
        assertEquals(28, ServiceAction.CHECK_RESOLVER.ordinal)
        assertEquals(29, ServiceAction.ADMIT_PROXY_GUEST.ordinal)
        assertEquals(30, ServiceAction.REVOKE_PROXY_GUEST.ordinal)
        assertEquals(31, ServiceAction.HIDE_SERVER_NAME.ordinal)
        assertEquals(17, ServiceEvent.entries.size)
        assertEquals(9, ServiceEvent.NAMES_READ.ordinal)
        assertEquals(10, ServiceEvent.SESSIONS_READ.ordinal)
        assertEquals(11, ServiceEvent.SESSION_CLOSED.ordinal)
        assertEquals(12, ServiceEvent.NETWORK_SERVERS_TAKEN.ordinal)
        assertEquals(13, ServiceEvent.SERVER_CIRCLE_TAKEN.ordinal)
        assertEquals(14, ServiceEvent.RESOLVER_CHECKED.ordinal)
        assertEquals(15, ServiceEvent.PROXY_GUEST_ADMITTED.ordinal)
        assertEquals(16, ServiceEvent.PROXY_GUEST_REVOKED.ordinal)
        assertNull(ServiceAction.of(32))
    }
}
