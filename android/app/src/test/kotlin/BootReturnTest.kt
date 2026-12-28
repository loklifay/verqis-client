import android.content.Intent
import io.verqis.client.ACTION_EXTERNAL_CONNECT
import io.verqis.client.ACTION_HTC_QUICKBOOT_POWERON
import io.verqis.client.ACTION_QUICKBOOT_POWERON
import io.verqis.client.BootReturn
import io.verqis.client.decideBootReturn
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import org.junit.Assert.assertEquals
import org.junit.Test

class BootReturnTest {

    private val wanted = TunnelStateDocument(
        state = TunnelState.CONNECTED,
        serverName = "Home",
        family = TunnelFamily.AWG,
        alwaysOn = false,
        upWanted = true
    )

    private fun decide(
        action: String? = Intent.ACTION_BOOT_COMPLETED,
        autoConnect: Boolean = true,
        state: TunnelStateDocument = wanted,
        consented: Boolean = true
    ) = decideBootReturn(action, autoConnect, state, consented)

    @Test
    fun `a tunnel wanted up comes back after a reboot, a quick boot and an update`() {
        listOf(
            Intent.ACTION_BOOT_COMPLETED,
            ACTION_QUICKBOOT_POWERON,
            ACTION_HTC_QUICKBOOT_POWERON,
            Intent.ACTION_MY_PACKAGE_REPLACED
        ).forEach { action ->
            assertEquals(action, BootReturn.RAISE, decide(action = action))
        }
    }

    @Test
    fun `a tunnel paused when the device went down comes back`() {
        assertEquals(BootReturn.RAISE, decide(state = wanted.copy(state = TunnelState.DISCONNECTED)))
    }

    @Test
    fun `nothing comes back without autoconnect`() {
        assertEquals(BootReturn.AUTO_CONNECT_OFF, decide(autoConnect = false))
    }

    @Test
    fun `a tunnel stopped by hand, or never raised, stays down`() {
        assertEquals(BootReturn.NOT_WANTED, decide(state = wanted.copy(state = TunnelState.DISCONNECTED, upWanted = false)))
        assertEquals(BootReturn.NOT_WANTED, decide(state = TunnelStateDocument()))
    }

    @Test
    fun `an always-on VPN is left to the system`() {
        assertEquals(BootReturn.ALWAYS_ON, decide(state = wanted.copy(alwaysOn = true)))
        assertEquals(BootReturn.RAISE, decide(state = wanted.copy(alwaysOn = null)))
    }

    @Test
    fun `a tunnel without consent stays down, a proxy needs none`() {
        assertEquals(BootReturn.NO_CONSENT, decide(consented = false))
        assertEquals(BootReturn.RAISE, decide(state = wanted.copy(proxy = true), consented = false))
    }

    @Test
    fun `any other action is ignored`() {
        assertEquals(BootReturn.IGNORE, decide(action = ACTION_EXTERNAL_CONNECT))
        assertEquals(BootReturn.IGNORE, decide(action = Intent.ACTION_LOCKED_BOOT_COMPLETED))
        assertEquals(BootReturn.IGNORE, decide(action = null))
    }
}
