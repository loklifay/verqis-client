import android.appwidget.AppWidgetManager
import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.content.ComponentName
import android.os.Bundle
import android.os.SystemClock
import io.verqis.client.ConnectionWidgetProvider
import io.verqis.client.WIDGET_STATE_GRACE_MILLIS
import io.verqis.client.WidgetAction
import io.verqis.client.SecondAction
import io.verqis.client.WidgetLookStore
import io.verqis.client.WidgetSetup
import io.verqis.client.WidgetSize
import io.verqis.client.WidgetTone
import io.verqis.client.contrastingOn
import io.verqis.client.pausedNow
import io.verqis.client.protocol.TunnelState
import io.verqis.client.publishLatest
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.settle
import io.verqis.client.service.waitUntil
import io.verqis.client.widgetFace
import io.verqis.client.widgetPaint
import io.verqis.client.widgetSecondAction
import io.verqis.client.widgetSizeOf
import io.verqis.client.widgetSizesOf
import io.verqis.client.widgetSettledState
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
class ConnectionWidgetTest {

    private fun face(
        state: TunnelState,
        hasConfig: Boolean = true,
        hasConsent: Boolean = true,
        anonymous: Boolean = false,
        paused: Boolean = false
    ) = widgetFace(state, hasConfig, hasConsent, anonymous, paused)

    private fun options(width: Int, height: Int) = Bundle().apply {
        putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, width)
        putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, height)
    }

    @Test
    fun `a pass that published a state already replaced publishes the newer one`() = runBlocking {
        val reads = ArrayDeque(listOf(TunnelState.CONNECTING, TunnelState.CONNECTED, TunnelState.CONNECTED))
        val published = mutableListOf<TunnelState>()

        publishLatest({ reads.removeFirst() }) { published += it }

        assertEquals(listOf(TunnelState.CONNECTING, TunnelState.CONNECTED), published)
    }

    @Test
    fun `a pass whose state still stands publishes once`() = runBlocking {
        val published = mutableListOf<TunnelState>()

        publishLatest({ TunnelState.CONNECTED }) { published += it }

        assertEquals(listOf(TunnelState.CONNECTED), published)
    }

    private fun repaintedBy(write: () -> Unit): List<Int> {
        val app = RuntimeEnvironment.getApplication()
        val shadow = shadowOf(AppWidgetManager.getInstance(app))
        shadow.setAlwaysRecreateViewsDuringUpdate(true)
        val ids = listOf(5, 6, 7)
        val views = ids.associateWith { shadow.getViewFor(it) }
        write()
        waitUntil("a repaint") { ids.any { shadow.getViewFor(it) !== views[it] } }
        settle()
        return ids.filter { shadow.getViewFor(it) !== views[it] }
    }

    private fun place(vararg ids: Int) {
        val app = RuntimeEnvironment.getApplication()
        val shadow = shadowOf(AppWidgetManager.getInstance(app))
        val provider = ComponentName(app, ConnectionWidgetProvider::class.java)
        ids.forEach { shadow.bindAppWidgetId(it, provider) }
    }

    @Test
    fun `one widget's setup repaints that widget alone, and the shared transparency all of them`() {
        place(5, 6, 7)

        assertEquals(listOf(6), repaintedBy { WidgetLookStore.offerSetup(6, WidgetSetup(transparency = 50)) })
        assertEquals(listOf(5, 6, 7), repaintedBy { WidgetLookStore.offerTransparency(30) })
    }

    @Test
    fun `a pass of an older resize paints the size the launcher holds now`() {
        val app = RuntimeEnvironment.getApplication()
        val manager = AppWidgetManager.getInstance(app)
        shadowOf(manager).bindAppWidgetId(7, ComponentName(app, ConnectionWidgetProvider::class.java))
        manager.updateAppWidgetOptions(7, options(40, 40))

        assertEquals(listOf(WidgetSize.ONE_BY_ONE), manager.widgetSizesOf(intArrayOf(7), options(300, 200)))
    }

    @Test
    fun `a size the launcher does not hold yet is the one the resize came with`() {
        val manager = AppWidgetManager.getInstance(RuntimeEnvironment.getApplication())

        assertEquals(listOf(WidgetSize.FOUR_BY_TWO), manager.widgetSizesOf(intArrayOf(8), options(300, 120)))
    }

    @Test
    fun `a tunnel that is down is raised`() {
        assertEquals(WidgetAction.CONNECT, face(TunnelState.DISCONNECTED).action)
        assertEquals(WidgetAction.CONNECT, face(TunnelState.UNKNOWN).action)
    }

    @Test
    fun `a tunnel that is up is dropped`() {
        assertEquals(WidgetAction.DISCONNECT, face(TunnelState.CONNECTED).action)
        assertEquals(WidgetAction.DISCONNECT, face(TunnelState.RECONNECTING).action)
        assertEquals(WidgetAction.DISCONNECT, face(TunnelState.WAITING).action)
    }

    @Test
    fun `a transition is left alone`() {
        assertEquals(WidgetAction.NONE, face(TunnelState.CONNECTING).action)
        assertEquals(WidgetAction.NONE, face(TunnelState.DISCONNECTING).action)
    }

    @Test
    fun `nothing to connect with opens the application`() {
        assertEquals(
            WidgetAction.OPEN,
            face(TunnelState.DISCONNECTED, hasConfig = false).action
        )
    }

    /** The consent is a system dialog, and a broadcast cannot ask for one. */
    @Test
    fun `a missing consent opens the application`() {
        assertEquals(
            WidgetAction.OPEN,
            face(TunnelState.DISCONNECTED, hasConsent = false).action
        )
    }

    @Test
    fun `a tunnel that is up is dropped without the consent`() {
        assertEquals(
            WidgetAction.DISCONNECT,
            face(TunnelState.CONNECTED, hasConsent = false).action
        )
    }

    @Test
    fun `the dot says which of the three states it is in`() {
        assertEquals(WidgetTone.CONNECTED, face(TunnelState.CONNECTED).tone)
        assertEquals(WidgetTone.PENDING, face(TunnelState.CONNECTING).tone)
        assertEquals(WidgetTone.PENDING, face(TunnelState.RECONNECTING).tone)
        assertEquals(WidgetTone.PENDING, face(TunnelState.WAITING).tone)
        assertEquals(WidgetTone.IDLE, face(TunnelState.DISCONNECTED).tone)
    }

    @Test
    fun `the privacy mode covers the name of the server`() {
        assertTrue(face(TunnelState.CONNECTED).showsServer)
        assertFalse(face(TunnelState.CONNECTED, anonymous = true).showsServer)
        assertFalse(face(TunnelState.DISCONNECTED, hasConfig = false).showsServer)
    }

    @Test
    fun `a paused tunnel comes back at a press and shows as down`() {
        assertEquals(WidgetAction.RESUME, face(TunnelState.DISCONNECTED, paused = true).action)
        assertEquals(WidgetTone.IDLE, face(TunnelState.DISCONNECTED, paused = true).tone)
    }

    private fun owner(runs: Boolean) {
        val app = RuntimeEnvironment.getApplication()
        val process = RunningAppProcessInfo(TunnelFamily.AWG.owner.processName(app), 4242, emptyArray()).apply {
            importance = RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE
        }
        shadowOf(app.getSystemService(ActivityManager::class.java)).setProcesses(if (runs) listOf(process) else emptyList())
    }

    @Test
    fun `a pause is over once its service is gone or the device restarted`() {
        val app = RuntimeEnvironment.getApplication()
        val now = SystemClock.elapsedRealtime()
        val paused = TunnelStateDocument(
            serverName = "Home",
            family = TunnelFamily.AWG,
            proxy = true,
            writtenAt = now,
            pausedUntil = now + 60_000L
        )

        owner(runs = true)
        assertTrue(app.pausedNow(paused))
        assertEquals(WidgetAction.RESUME, app.widgetPaint(paused).face.action)
        assertEquals(SecondAction.RESUME, app.widgetPaint(paused).second)
        assertFalse(app.pausedNow(paused.copy(pausedUntil = now - 1L)))

        val restarted = paused.copy(writtenAt = now + 60_000L)
        assertFalse(app.pausedNow(restarted))
        assertEquals(WidgetAction.CONNECT, app.widgetPaint(restarted).face.action)

        owner(runs = false)
        assertFalse(app.pausedNow(paused))
        assertEquals(WidgetAction.CONNECT, app.widgetPaint(paused).face.action)
        assertEquals(SecondAction.OPEN, app.widgetPaint(paused).second)
    }

    @Test
    fun `the cells a launcher reports pick the size`() {
        assertEquals(WidgetSize.ONE_BY_ONE, widgetSizeOf(70, 80))
        assertEquals(WidgetSize.TWO_BY_ONE, widgetSizeOf(150, 80))
        assertEquals(WidgetSize.FOUR_BY_ONE, widgetSizeOf(320, 80))
        assertEquals(WidgetSize.TWO_BY_TWO, widgetSizeOf(150, 170))
        assertEquals(WidgetSize.FOUR_BY_TWO, widgetSizeOf(320, 170))
        assertEquals(WidgetSize.FOUR_BY_THREE, widgetSizeOf(320, 260))
    }

    @Test
    fun `a size no face is drawn for takes the next smaller one`() {
        assertEquals(WidgetSize.ONE_BY_ONE, widgetSizeOf(70, 260))
        assertEquals(WidgetSize.TWO_BY_TWO, widgetSizeOf(200, 260))
    }

    @Test
    fun `an unknown size is one cell, the size a widget is placed at`() {
        assertEquals(WidgetSize.ONE_BY_ONE, widgetSizeOf(0, 0))
    }

    @Test
    fun `the second zone pauses a raised tunnel, brings a paused one back and opens the app otherwise`() {
        assertEquals(SecondAction.PAUSE, widgetSecondAction(TunnelState.CONNECTED, paused = false, alwaysOn = false))
        assertEquals(SecondAction.RESUME, widgetSecondAction(TunnelState.DISCONNECTED, paused = true, alwaysOn = false))
        assertEquals(SecondAction.OPEN, widgetSecondAction(TunnelState.DISCONNECTED, paused = false, alwaysOn = false))
        assertEquals(SecondAction.OPEN, widgetSecondAction(TunnelState.CONNECTING, paused = false, alwaysOn = false))
    }

    /** The system raises an always-on VPN again within seconds. */
    @Test
    fun `no pause is offered under an always-on VPN`() {
        assertEquals(SecondAction.OPEN, widgetSecondAction(TunnelState.CONNECTED, paused = false, alwaysOn = true))
    }

    // Only the tunnel process writes the state file, and a process that is gone writes nothing.
    @Test
    fun `a mark that reads on the surface keeps its colour`() {
        assertEquals(0xFFCE5CA9.toInt(), contrastingOn(0xCE5CA9, 0xFF17171B.toInt()))
        assertEquals(0xFFCE5CA9.toInt(), contrastingOn(0xCE5CA9, 0xFFFFFFFF.toInt()))
    }

    @Test
    fun `a mark lost on the surface is lifted off it, towards white on dark and black on light`() {
        val onDark = contrastingOn(0x3A2964, 0xFF17171B.toInt())
        val onLight = contrastingOn(0xB3D8FC, 0xFFFFFFFF.toInt())

        assertTrue(onDark and 0xFF > 0x64)
        assertTrue(onLight and 0xFF < 0xFC)
        assertEquals(0xFF, onDark ushr 24)
        assertEquals(0xFF, onLight ushr 24)
    }

    @Test
    fun `a transition nobody is left to finish settles`() {
        assertEquals(
            TunnelState.DISCONNECTED,
            widgetSettledState(
                TunnelState.DISCONNECTING,
                ageMillis = WIDGET_STATE_GRACE_MILLIS,
                serviceAlive = false
            )
        )
    }

    @Test
    fun `a running tunnel is believed however old the stamp`() {
        assertEquals(
            TunnelState.CONNECTED,
            widgetSettledState(
                TunnelState.CONNECTED,
                ageMillis = 10 * WIDGET_STATE_GRACE_MILLIS,
                serviceAlive = true
            )
        )
    }

    // Raising a tunnel writes «connecting» before the service starts.
    @Test
    fun `a fresh transition is left alone`() {
        assertEquals(
            TunnelState.CONNECTING,
            widgetSettledState(
                TunnelState.CONNECTING,
                ageMillis = 0,
                serviceAlive = false
            )
        )
    }

    // `elapsedRealtime` starts over at a reboot.
    @Test
    fun `a state from before a reboot settles`() {
        assertEquals(
            TunnelState.DISCONNECTED,
            widgetSettledState(
                TunnelState.CONNECTED,
                ageMillis = -1,
                serviceAlive = false
            )
        )
    }
}
