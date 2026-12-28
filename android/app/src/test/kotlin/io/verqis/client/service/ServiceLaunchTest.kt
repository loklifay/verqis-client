package io.verqis.client.service

import android.content.Intent
import android.os.Bundle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
internal class ServiceLaunchTest {

    private val handoff = MemoryHandoff().apply { refuses = true }

    @Test
    fun `a config nothing seals goes inline while it is short`() {
        val config = """{"protocol":"awg","sites":"${"a".repeat(HandedConfig.INLINE_BYTES - 40)}"}"""

        val handed = checkNotNull(HandedConfig.of(handoff, config))

        assertEquals(config, handed.putInto(Bundle()).getString(ChannelKeys.VPN_CONFIG))
    }

    @Test
    fun `a config nothing seals is refused before a transaction it would not fit`() {
        val config = """{"protocol":"awg","sites":"${"я".repeat(HandedConfig.INLINE_BYTES / 2)}"}"""

        assertNull(HandedConfig.of(handoff, config))
        assertNull(HandedStart.of(handoff, config))
    }

    @Test
    fun `a start carries its config by name under the origin of its text, and a drop lets the name go`() {
        val config = """{"protocol":"awg"}"""
        val sealing = MemoryHandoff()

        val handed = checkNotNull(HandedStart.of(sealing, config))
        val intent = Intent().putSession(handed, connectedSince = null)

        assertEquals(config, sealing.read(checkNotNull(intent.getStringExtra(ChannelKeys.CONFIG_NAME))))
        assertNull(intent.getStringExtra(TunnelExtras.VPN_CONFIG))
        assertEquals(startOrigin(config), intent.getStringExtra(TunnelExtras.CONFIG_ORIGIN))

        handed.drop(sealing)
        assertTrue(sealing.configs.isEmpty())
    }
}
