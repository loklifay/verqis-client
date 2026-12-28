package io.verqis.client

import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.SystemClock
import android.service.quicksettings.Tile
import io.verqis.client.protocol.TunnelState
import io.verqis.client.protocol.appName
import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelActions
import io.verqis.client.service.TunnelExtras
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelService
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.service.advance
import io.verqis.client.service.idle
import io.verqis.client.service.stateLabel
import io.verqis.client.service.waitUntil
import java.time.Duration
import kotlin.concurrent.thread
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSystemClock
import org.robolectric.shadows.ShadowVpnService

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [32])
internal class TunnelTileServiceTest {

    private val app get() = RuntimeEnvironment.getApplication()
    private var shownTile: TunnelTileService? = null

    @Before
    fun noConsentNeeded() {
        ShadowVpnService.setPrepareResult(null)
    }

    // Not destroyed: Robolectric's shadow of TileService fails in Service.onDestroy.
    @After
    fun hide() {
        shownTile?.onStopListening()
        ShadowVpnService.setPrepareResult(null)
        idle()
    }

    private fun write(document: TunnelStateDocument) = runBlocking { TunnelStateFile.write(document) }

    private fun read(): TunnelStateDocument = runBlocking { TunnelStateFile.read() }

    private fun alive(vararg owners: ServiceOwner) {
        val processes = owners.map { owner ->
            RunningAppProcessInfo(owner.processName(app), 4242, emptyArray()).apply {
                importance = RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE
            }
        }
        shadowOf(app.getSystemService(ActivityManager::class.java)).setProcesses(processes)
    }

    private fun shown(): TunnelTileService {
        val tile = Robolectric.buildService(TunnelTileService::class.java).create().get()
        shownTile = tile
        tile.onStartListening()
        return tile
    }

    /** What the tile has launched and not finished, its listening included. A press or a death shows up here until it is handled. */
    private fun TunnelTileService.running(): Int {
        val field = TunnelTileService::class.java.getDeclaredField("scope").apply { isAccessible = true }
        return (field.get(this) as CoroutineScope).coroutineContext[Job]!!.children.count()
    }

    private fun TunnelTileService.handledSince(before: Int) = waitUntil("the tile done with what it was given") { running() <= before }

    private fun TunnelTileService.paintedAs(state: Int) = waitUntil("the tile in state $state") { qsTile.state == state }

    @Test
    fun `a dead process under an old connected state is written down`() {
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        advance(16_000)

        val tile = shown()

        waitUntil("the tunnel down") { read().state == TunnelState.DISCONNECTED }
        tile.paintedAs(Tile.STATE_INACTIVE)
    }

    @Test
    fun `a fresh guess of remote control is not overwritten`() {
        write(TunnelStateDocument(state = TunnelState.CONNECTING, family = TunnelFamily.AWG, serverName = "Amsterdam"))

        val tile = shown()

        tile.paintedAs(Tile.STATE_UNAVAILABLE)
        assertEquals(TunnelState.CONNECTING, read().state)
    }

    @Test
    fun `the label is the server and the family unless the document is anonymous`() {
        alive(ServiceOwner.AWG)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))

        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        assertEquals("Amsterdam AmneziaWG", tile.qsTile.label)
        assertNull(tile.qsTile.subtitle)

        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam", anonymous = true))
        waitUntil("the label") { tile.qsTile.label == "${app.appName()} AmneziaWG" }
    }

    @Test
    fun `a change in progress is unavailable, says so and takes no press`() {
        alive(ServiceOwner.AWG)
        write(TunnelStateDocument(state = TunnelState.CONNECTING, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_UNAVAILABLE)

        assertEquals(stateLabel(app, TunnelState.CONNECTING), tile.qsTile.subtitle)
        shadowOf(app).clearStartedServices()
        val before = tile.running()
        tile.onClick()
        tile.handledSince(before)

        assertNull(shadowOf(app).nextStartedActivity)
        assertNull(shadowOf(app).nextStartedService)
        assertEquals(TunnelState.CONNECTING, read().state)
    }

    @Test
    fun `a wait for a network says so and a press ends it`() {
        alive(ServiceOwner.AWG)
        write(TunnelStateDocument(state = TunnelState.WAITING, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        assertEquals(stateLabel(app, TunnelState.WAITING), tile.qsTile.subtitle)
        shadowOf(app).clearStartedServices()

        tile.onClick()

        waitUntil("the service started") { shadowOf(app).peekNextStartedService() != null }
        assertEquals(TunnelActions.STOP, shadowOf(app).nextStartedService.action)
    }

    private fun paused(minutes: Long) = TunnelStateDocument(
        state = TunnelState.DISCONNECTED,
        family = TunnelFamily.AWG,
        serverName = "Amsterdam",
        pausedUntil = SystemClock.elapsedRealtime() + minutes * 60_000L
    )

    /** How many broadcasts of [action] go out while [press] runs. */
    private fun broadcastsOf(action: String, press: () -> Unit): Int {
        var broadcasts = 0
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                broadcasts++
            }
        }
        app.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
        press()
        idle()
        app.unregisterReceiver(receiver)
        return broadcasts
    }

    @Test
    fun `a pause says what is left of it, and a press ends it`() {
        alive(ServiceOwner.AWG)
        write(paused(minutes = 5))
        val tile = shown()
        waitUntil("what is left") { tile.qsTile.subtitle == "5 minutes left" }
        assertEquals(Tile.STATE_INACTIVE, tile.qsTile.state)
        advance(60_000)
        waitUntil("a minute less") { tile.qsTile.subtitle == "4 minutes left" }
        shadowOf(app).clearStartedServices()

        val resumed = broadcastsOf(TunnelActions.RESUME) {
            val before = tile.running()
            tile.onClick()
            tile.handledSince(before)
        }

        assertEquals(1, resumed)
        assertNull(shadowOf(app).nextStartedService)
    }

    @Test
    fun `a pause whose process died is over, and a press raises the tunnel`() {
        alive()
        write(paused(minutes = 5))
        val tile = shown()
        tile.paintedAs(Tile.STATE_INACTIVE)
        assertNull(tile.qsTile.subtitle)
        shadowOf(app).clearStartedServices()

        tile.onClick()

        waitUntil("the service started") { shadowOf(app).peekNextStartedService() != null }
        assertEquals(AwgService::class.java.name, shadowOf(app).nextStartedService.component?.className)
    }

    @Test
    fun `a press without a config opens the app`() {
        write(TunnelStateDocument(state = TunnelState.DISCONNECTED))
        val tile = shown()
        tile.paintedAs(Tile.STATE_INACTIVE)

        tile.onClick()

        waitUntil("the screen opened") { shadowOf(app).peekNextStartedActivity() != null }
        val opened = shadowOf(app).nextStartedActivity
        assertEquals(Intent.ACTION_MAIN, opened.action)
        assertTrue(opened.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)
    }

    @Test
    fun `a press without the consent opens the consent screen for the family`() {
        ShadowVpnService.setPrepareResult(Intent("android.net.vpn.SETUP_VPN"))
        write(TunnelStateDocument(state = TunnelState.DISCONNECTED, family = TunnelFamily.XRAY, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_INACTIVE)

        tile.onClick()

        waitUntil("the screen opened") { shadowOf(app).peekNextStartedActivity() != null }
        val opened = shadowOf(app).nextStartedActivity
        assertEquals(TunnelService.CONSENT_ACTIVITY, opened.component?.className)
        @Suppress("DEPRECATION")
        assertEquals(TunnelFamily.XRAY, opened.getSerializableExtra(TunnelExtras.PROTOCOL))
    }

    @Test
    fun `a press asks the consent for the family it read, not the one last painted`() {
        ShadowVpnService.setPrepareResult(Intent("android.net.vpn.SETUP_VPN"))
        write(TunnelStateDocument(state = TunnelState.DISCONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_INACTIVE)
        tile.onStopListening()
        write(TunnelStateDocument(state = TunnelState.DISCONNECTED, family = TunnelFamily.XRAY, serverName = "Rotterdam"))

        tile.onClick()

        waitUntil("the screen opened") { shadowOf(app).peekNextStartedActivity() != null }
        @Suppress("DEPRECATION")
        assertEquals(TunnelFamily.XRAY, shadowOf(app).nextStartedActivity.getSerializableExtra(TunnelExtras.PROTOCOL))
    }

    @Test
    fun `a press on a locked screen unlocks first and then disconnects`() {
        alive(ServiceOwner.AWG)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        shadowOf(tile).setLocked(true)
        shadowOf(app).clearStartedServices()

        tile.onClick()

        waitUntil("the stop") { read().state == TunnelState.DISCONNECTING && shadowOf(app).peekNextStartedService() != null }
        val stop = shadowOf(app).nextStartedService
        assertEquals(TunnelActions.STOP, stop.action)
        assertEquals(AwgService::class.java.name, stop.component?.className)
        assertTrue(!tile.isLocked)
    }

    @Test
    fun `a press stops only the engine the document names, beside a former one still alive`() {
        alive(ServiceOwner.AWG, ServiceOwner.XRAY)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.XRAY, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        shadowOf(app).clearStartedServices()
        var broadcasts = 0
        app.registerReceiver(object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                broadcasts++
            }
        }, IntentFilter(TunnelActions.DISCONNECT), Context.RECEIVER_NOT_EXPORTED)

        tile.onClick()

        waitUntil("the service started") { shadowOf(app).peekNextStartedService() != null }
        val stops = generateSequence { shadowOf(app).nextStartedService }.toList()
        assertEquals(listOf(XrayService::class.java.name), stops.map { it.component?.className })
        assertEquals(TunnelState.DISCONNECTING, read().state)
        assertEquals(0, broadcasts)
    }

    @Test
    fun `a binding the system refused is asked again at the next document of the same engine`() {
        alive(ServiceOwner.AWG)
        shadowOf(app).declareComponentUnbindable(ComponentName(app, ServiceOwner.AWG.serviceClass))
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        waitUntil("the refused binding") { shadowOf(app).unboundServiceConnections.isNotEmpty() }
        val refused = shadowOf(app).unboundServiceConnections.size

        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Rotterdam"))

        waitUntil("another try") { shadowOf(app).unboundServiceConnections.size > refused }
        assertTrue(shadowOf(app).boundServiceConnections.isEmpty())
    }

    @Test
    fun `the tunnel's process dying under an open shade is written down`() {
        alive(ServiceOwner.AWG)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        val binding = shadowOf(app).boundServiceConnections.single()

        shadowOf(app.getSystemService(ActivityManager::class.java)).setProcesses(emptyList())
        advance(16_000)
        binding.onServiceDisconnected(null)

        waitUntil("the tunnel down") { read().state == TunnelState.DISCONNECTED }
        tile.paintedAs(Tile.STATE_INACTIVE)
    }

    @Test
    fun `the end of a former engine leaves the engine that runs now`() {
        alive(ServiceOwner.AWG, ServiceOwner.XRAY)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        val former = shadowOf(app).boundServiceConnections.single()

        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.XRAY, serverName = "Amsterdam"))
        waitUntil("a new binding") { shadowOf(app).boundServiceConnections.singleOrNull()?.let { it !== former } == true }
        // Past the write, or its stamp alone would keep the late news out.
        ShadowSystemClock.advanceBy(Duration.ofSeconds(1))
        val before = tile.running()
        former.onServiceDisconnected(null)
        tile.handledSince(before)

        assertEquals(TunnelState.CONNECTED, read().state)
        assertEquals(TunnelFamily.XRAY, read().family)
    }

    @Test
    fun `the end of a former binding of the same engine leaves its new session`() {
        alive(ServiceOwner.AWG, ServiceOwner.XRAY)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        val former = shadowOf(app).boundServiceConnections.single()
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.XRAY, serverName = "Amsterdam"))
        waitUntil("a new binding") { shadowOf(app).boundServiceConnections.singleOrNull()?.let { it !== former } == true }

        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        waitUntil("the tile of the new session") { read().family == TunnelFamily.AWG && tile.qsTile.label == "Amsterdam AmneziaWG" }
        // Past the write, or its stamp alone would keep the late news out.
        ShadowSystemClock.advanceBy(Duration.ofSeconds(1))
        val before = tile.running()
        former.onServiceDisconnected(null)
        tile.handledSince(before)

        assertEquals(TunnelState.CONNECTED, read().state)
    }

    @Test
    fun `a session the same engine wrote after its process died outlives the late news of the death`() {
        alive(ServiceOwner.AWG)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)
        val binding = shadowOf(app).boundServiceConnections.single()
        advance(1_000)

        val before = tile.running()
        binding.onServiceDisconnected(null)
        ShadowSystemClock.advanceBy(Duration.ofSeconds(1))
        // Off the main thread: the read in flight holds the store until the main looper runs.
        val restarted = thread { write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Rotterdam")) }
        binding.onServiceConnected(null, null)
        waitUntil("the restart") { !restarted.isAlive }
        tile.handledSince(before)

        assertEquals(TunnelState.CONNECTED, read().state)
        assertEquals("Rotterdam", read().serverName)
    }

    @Test
    fun `the end of showing drops the binding`() {
        alive(ServiceOwner.AWG)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = shown()
        tile.paintedAs(Tile.STATE_ACTIVE)

        tile.onStopListening()
        idle()

        assertTrue(shadowOf(app).boundServiceConnections.isEmpty())
    }

    @Test
    fun `an end of showing before the start finished leaves nothing behind`() {
        alive(ServiceOwner.AWG)
        write(TunnelStateDocument(state = TunnelState.CONNECTED, family = TunnelFamily.AWG, serverName = "Amsterdam"))
        val tile = Robolectric.buildService(TunnelTileService::class.java).create().get()

        tile.onStartListening()
        tile.onStopListening()
        // A start that outlived the stop binds as soon as its read is back, and never ends.
        waitUntil("the start over") { tile.running() == 0 || shadowOf(app).boundServiceConnections.isNotEmpty() }

        assertTrue(shadowOf(app).boundServiceConnections.isEmpty())
    }
}
