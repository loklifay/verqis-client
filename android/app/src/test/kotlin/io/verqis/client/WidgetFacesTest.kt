package io.verqis.client

import android.app.PendingIntent
import android.content.Context
import android.content.ContextWrapper
import android.content.res.Configuration
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import android.widget.FrameLayout
import android.widget.TextView
import io.verqis.client.protocol.TunnelState
import io.verqis.client.service.TunnelFamily
import io.verqis.client.service.TunnelStateDocument
import io.verqis.client.service.WidgetServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
internal class WidgetFacesTest {

    private val app = RuntimeEnvironment.getApplication()

    private val group = listOf(
        WidgetServer("a", "Amsterdam", "nl", TunnelFamily.AWG),
        WidgetServer("b", "Frankfurt", "de", TunnelFamily.XRAY),
        WidgetServer("c", "Helsinki", null, null)
    )

    private fun paint(
        state: TunnelState,
        hasConfig: Boolean = true,
        anonymous: Boolean = false,
        paused: Boolean = false,
        hasConsent: Boolean = true,
        context: Context = app,
        family: TunnelFamily = TunnelFamily.AWG
    ): WidgetPaint {
        val document = TunnelStateDocument(
            state = state,
            serverName = "Amsterdam".takeIf { hasConfig },
            family = family.takeIf { hasConfig },
            anonymous = anonymous,
            connectedSince = SystemClock.elapsedRealtime() - 60_000L,
            pausedUntil = if (paused) SystemClock.elapsedRealtime() + 60_000L else 0L,
            serverId = "a",
            country = "nl",
            servers = group
        )
        val face = widgetFace(state, hasConfig, hasConsent, anonymous = anonymous, paused = paused)
        return WidgetPaint(
            context = context,
            state = document,
            settled = state,
            face = face,
            second = widgetSecondAction(state, paused, alwaysOn = false),
            hasConfig = hasConfig,
            hasConsent = hasConsent,
            paused = paused,
            icon = app.applicationInfo.icon
        )
    }

    private val paints by lazy {
        listOf(
            paint(TunnelState.CONNECTED),
            paint(TunnelState.CONNECTING),
            paint(TunnelState.DISCONNECTED),
            paint(TunnelState.DISCONNECTED, paused = true),
            paint(TunnelState.DISCONNECTED, hasConfig = false),
            paint(TunnelState.CONNECTED, anonymous = true)
        )
    }

    private fun applied(kind: WidgetFaceKind, paint: WidgetPaint): View =
        faceViews(kind, paint, WidgetSetup(transparency = 40)).apply(app, FrameLayout(app))

    private fun View.texts(): List<String> = when (this) {
        is TextView -> listOf(text.toString())
        is android.view.ViewGroup -> (0 until childCount).flatMap { getChildAt(it).texts() }
        else -> emptyList()
    }

    private fun View.visibleTexts(): List<String> = when {
        visibility != View.VISIBLE -> emptyList()
        this is android.view.ViewGroup -> (0 until childCount).flatMap { getChildAt(it).visibleTexts() }
        else -> texts()
    }

    /** A setter a face's view lacks fails the whole widget on the launcher, with no trace in the app. */
    @Test
    fun `every face takes every state`() {
        WidgetFaceKind.entries.forEach { kind ->
            paints.forEach { paint -> applied(kind, paint) }
        }
    }

    @Test
    fun `a widget set to open the servers asks the window for the list`() {
        val face = faceViews(WidgetFaceKind.MARK, paint(TunnelState.CONNECTED), WidgetSetup(tap = WidgetTap.OPEN_SERVERS))
            .apply(app, FrameLayout(app))

        face.findViewById<View>(R.id.widgetRoot).performClick()

        val started = shadowOf(app).nextStartedActivity
        assertEquals(CommandShortcutActivity::class.java.name, started.component?.className)
        assertEquals("verqis://servers", started.dataString)
    }

    @Test
    fun `every size of one widget is ready for the launcher to pick from`() {
        val views = connectionWidgetViews(paint(TunnelState.CONNECTED), WidgetSetup()) { WidgetSize.TWO_BY_ONE }

        views.apply(app, FrameLayout(app))
    }

    @Test
    fun `the mini app lists the group with the raised server first`() {
        val texts = applied(WidgetFaceKind.MINI_APP, paint(TunnelState.CONNECTED)).texts()

        assertEquals(listOf("Amsterdam", "Frankfurt", "Helsinki"), texts.filter { it in group.map(WidgetServer::name) }.distinct())
    }

    @Test
    fun `the glass offers the other servers, not the raised one`() {
        val texts = applied(WidgetFaceKind.GLASS, paint(TunnelState.CONNECTED)).texts()

        assertTrue("Frankfurt" in texts && "Helsinki" in texts)
        assertTrue(texts.count { it == "Amsterdam" } == 1)
    }

    /** The service steps no system tunnel, so a server beside one that is up would take a press and do nothing. */
    @Test
    fun `an IKEv2 session that is up lists no servers, one that is down does`() {
        listOf(WidgetFaceKind.MINI_APP, WidgetFaceKind.GLASS).forEach { kind ->
            fun texts(state: TunnelState) = applied(kind, paint(state, family = TunnelFamily.IKEV2)).visibleTexts()

            listOf(TunnelState.CONNECTING, TunnelState.CONNECTED).forEach { state ->
                assertTrue("$kind $state", "Frankfurt" !in texts(state) && "Helsinki" !in texts(state))
            }
            assertTrue("$kind down", "Frankfurt" in texts(TunnelState.DISCONNECTED))
        }
    }

    @Test
    fun `the privacy mode names no server anywhere`() {
        WidgetFaceKind.entries.forEach { kind ->
            val texts = applied(kind, paint(TunnelState.CONNECTED, anonymous = true)).texts()
            group.forEach { server -> assertTrue("$kind shows ${server.name}", texts.none { server.name in it }) }
        }
    }

    /** Counts the themes made, each a set of resources of its own. */
    private class ThemedContext(base: Context) : ContextWrapper(base) {
        var themes = 0

        override fun createConfigurationContext(overrideConfiguration: Configuration): Context {
            themes++
            return super.createConfigurationContext(overrideConfiguration)
        }
    }

    private fun themesOfTwoWidgets(): Int {
        val context = ThemedContext(app)
        val paint = paint(TunnelState.CONNECTED, context = context)
        repeat(2) { connectionWidgetViews(paint, WidgetSetup()) { WidgetSize.FOUR_BY_THREE } }
        return context.themes
    }

    @Test
    fun `one pass makes the day and the night once for every size of every widget`() {
        assertEquals(2, themesOfTwoWidgets())
    }

    @Test
    @Config(sdk = [30])
    fun `before Android 12 a pass paints in the theme it runs in`() {
        assertEquals(0, themesOfTwoWidgets())
    }

    @Test
    fun `a server has one intent in a pass and shares it with no other`() {
        val paint = paint(TunnelState.DISCONNECTED)

        val intent = paint.intent(WidgetPress.Server("b"))

        assertSame(intent, paint.intent(WidgetPress.Server("b")))
        assertNotEquals(intent, paint.intent(WidgetPress.Server("c")))
        assertEquals("b", shadowOf(intent).savedIntent.getStringExtra("serverId"))
        assertEquals("c", shadowOf(paint.intent(WidgetPress.Server("c"))).savedIntent.getStringExtra("serverId"))
    }

    @Test
    fun `a server opens the app without the consent, and steps a tunnel that is up without it`() {
        fun target(state: TunnelState, hasConsent: Boolean): PendingIntent =
            paint(state, hasConsent = hasConsent).intent(WidgetPress.Server("b"))

        assertTrue(shadowOf(target(TunnelState.DISCONNECTED, hasConsent = false)).isActivity)
        assertTrue(shadowOf(target(TunnelState.DISCONNECTED, hasConsent = true)).isBroadcast)
        assertTrue(shadowOf(target(TunnelState.CONNECTED, hasConsent = false)).isBroadcast)
    }

    /** The picker inflates the preview under the same rules, with nothing set on it. */
    @Test
    fun `the picker's preview is a layout the launcher takes`() {
        RemoteViews(app.packageName, R.layout.widget_preview).apply(app, FrameLayout(app))
    }
}
