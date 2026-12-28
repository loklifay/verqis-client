package io.verqis.client

import android.app.Activity
import android.app.Application
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.SeekBar
import android.widget.TextView
import androidx.datastore.dataStoreFile
import io.verqis.client.service.idle
import io.verqis.client.service.waitUntil
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController

@RunWith(RobolectricTestRunner::class)
internal class WidgetConfigureActivityTest {

    /** The screen waits for the stored look and the state, which are read off the main thread. */
    private fun opened(): ActivityController<WidgetConfigureActivity> = created().start().resume().also(::awaitLook)

    private fun created(): ActivityController<WidgetConfigureActivity> {
        val intent = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 5)
        return Robolectric.buildActivity(WidgetConfigureActivity::class.java, intent).create()
    }

    /** [touch] runs before the main looper does, which is what brings the stored look back. */
    private fun touchedWhileCreated(touch: (Activity) -> Unit): ActivityController<WidgetConfigureActivity> {
        val touching = object : Application.ActivityLifecycleCallbacks {
            override fun onActivityPostCreated(activity: Activity, savedInstanceState: Bundle?) = touch(activity)
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
            override fun onActivityStarted(activity: Activity) = Unit
            override fun onActivityResumed(activity: Activity) = Unit
            override fun onActivityPaused(activity: Activity) = Unit
            override fun onActivityStopped(activity: Activity) = Unit
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
            override fun onActivityDestroyed(activity: Activity) = Unit
        }
        val app = RuntimeEnvironment.getApplication()
        app.registerActivityLifecycleCallbacks(touching)
        return created().also { app.unregisterActivityLifecycleCallbacks(touching) }
    }

    private fun awaitLook(screen: ActivityController<WidgetConfigureActivity>) =
        waitUntil("a look") { screen.get().faceName().text.isNotEmpty() }

    private fun Activity.faceName(): TextView = findViewById(R.id.configureFaceName)

    private fun stored(): WidgetSetup = runBlocking { WidgetLookStore.get() }.setupOf(5)

    /** Every write is through by then: an older one landing late would be seen. */
    private fun settle() {
        idle()
        var written = false
        val waiting = thread { runBlocking { withTimeoutOrNull(10_000) { WidgetLookStore.setupsWritten() }?.let { written = true } } }
        while (waiting.isAlive) {
            idle()
            waiting.join(5)
        }
        assertTrue("the setup was never written", written)
        idle()
    }

    @Test
    fun `done ends the screen and keeps the widget`() {
        val screen = opened()

        screen.get().findViewById<android.view.View>(R.id.configureDone).performClick()

        assertTrue(screen.get().isFinishing)
        assertEquals(Activity.RESULT_OK, shadowOf(screen.get()).resultCode)
        assertEquals(5, shadowOf(screen.get()).resultIntent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 0))
    }

    @Test
    fun `the arrow turns to the next look of the size shown and keeps it`() {
        val screen = opened()
        val size = WidgetSize.ONE_BY_ONE
        val faces = WidgetFaceKind.of(size)
        val next = faces[(faces.indexOf(WidgetFaceKind.default(size)) + 1) % faces.size]

        screen.get().findViewById<android.view.View>(R.id.configureNext).performClick()
        settle()

        assertEquals(screen.get().getString(next.title), screen.get().faceName().text.toString())
        assertEquals(next, stored().face(size))
    }

    @Test
    fun `a touch before the stored look is read changes nothing of it`() {
        val kept = WidgetSetup(tap = WidgetTap.OPEN_SERVERS, transparency = 40).with(WidgetFaceKind.GLASS)
        runBlocking { WidgetLookStore.update { it.copy(widgets = mapOf(5 to kept)) } }
        var touched = false
        val screen = touchedWhileCreated {
            val slider = it.findViewById<SeekBar>(R.id.configureTransparency)
            assertEquals("", it.faceName().text.toString())
            checkNotNull(shadowOf(slider).onSeekBarChangeListener).onProgressChanged(slider, 9, true)
            it.findViewById<android.view.View>(R.id.configureNext).performClick()
            touched = true
        }
        assertTrue(touched)
        settle()
        awaitLook(screen)

        assertEquals(kept, stored())
        assertEquals(4, screen.get().findViewById<SeekBar>(R.id.configureTransparency).progress)
    }

    @Test
    fun `setups of two widgets queued behind a write are both kept`() {
        val holding = CountDownLatch(1)
        val disk = CountDownLatch(1)
        val holder = thread {
            runBlocking {
                WidgetLookStore.update { look ->
                    holding.countDown()
                    disk.await()
                    look
                }
            }
        }
        assertTrue(holding.await(5, TimeUnit.SECONDS))

        listOf(4 to 10, 5 to 20, 6 to 30, 5 to 50).forEach { (id, percent) -> WidgetLookStore.offerSetup(id, WidgetSetup(transparency = percent)) }
        disk.countDown()
        holder.join(5_000)
        assertFalse("the write holding the store never ended", holder.isAlive)
        settle()

        val look = runBlocking { WidgetLookStore.get() }
        assertEquals(mapOf(4 to 10, 5 to 50, 6 to 30), look.widgets.mapValues { it.value.transparency })
    }

    @Test
    fun `a size picked on top shows the looks of that size`() {
        val screen = opened()
        val sizes = screen.get().findViewById<ViewGroup>(R.id.configureSizes)

        sizes.getChildAt(WidgetSize.FOUR_BY_THREE.ordinal).performClick()

        assertEquals(
            screen.get().getString(WidgetFaceKind.default(WidgetSize.FOUR_BY_THREE).title),
            screen.get().faceName().text.toString()
        )
    }

    @Test
    fun `the slider is this widget's background and not the shared one`() {
        val screen = opened()
        val slider = screen.get().findViewById<SeekBar>(R.id.configureTransparency)
        val listener = checkNotNull(shadowOf(slider).onSeekBarChangeListener)

        for (step in 1..7) listener.onProgressChanged(slider, step, true)
        settle()

        assertEquals(70, stored().transparency)
        assertEquals(0, runBlocking { WidgetLookStore.get() }.transparency)
    }

    private fun ViewGroup.alphas(): List<Int?> =
        listOf(R.id.widgetBackground, R.id.widgetDisc).map { findViewById<ImageView>(it)?.imageAlpha }

    @Test
    fun `the slider fades the look as building it anew would, and builds nothing`() {
        val screen = opened().get()
        val slider = screen.findViewById<SeekBar>(R.id.configureTransparency)
        val listener = checkNotNull(shadowOf(slider).onSeekBarChangeListener)
        val preview = screen.findViewById<ViewGroup>(R.id.configurePreview)
        val sizes = screen.findViewById<ViewGroup>(R.id.configureSizes)
        val next = screen.findViewById<android.view.View>(R.id.configureNext)

        WidgetSize.entries.forEach { size ->
            WidgetFaceKind.of(size).forEach { kind ->
                sizes.getChildAt(size.ordinal).performClick()
                listOf(10, 0, 3).forEach { step ->
                    val built = preview.getChildAt(0)
                    listener.onProgressChanged(slider, step, true)
                    assertSame(built, preview.getChildAt(0))
                    val faded = preview.alphas()

                    sizes.getChildAt(size.ordinal).performClick()

                    assertEquals("$kind at $step", preview.alphas(), faded)
                }
                next.performClick()
            }
        }
        settle()
        assertEquals(30, stored().transparency)
        assertEquals("30%", screen.findViewById<TextView>(R.id.configureTransparencyValue).text.toString())
    }

    private fun refusingDisk(): File = RuntimeEnvironment.getApplication().dataStoreFile("widgetLook").apply { mkdirs() }

    private fun offerRefused(vararg setups: Pair<Int, Int>) {
        setups.forEach { (id, percent) -> WidgetLookStore.offerSetup(id, WidgetSetup(transparency = percent)) }
        Thread.sleep(50)
    }

    private fun transparencies(): Map<Int, Int> = runBlocking { WidgetLookStore.get() }.widgets.mapValues { it.value.transparency }

    @Test
    fun `a removed widget's setup is not brought back by the retry of a refused write`() {
        val disk = refusingDisk()
        offerRefused(5 to 50, 6 to 30)

        runBlocking { WidgetLookStore.forget(intArrayOf(5)) }
        disk.delete()
        settle()

        assertEquals(mapOf(6 to 30), transparencies())
    }

    @Test
    fun `a moved widget's refused setup is written under its new id`() {
        runBlocking { WidgetLookStore.update { it.copy(widgets = mapOf(5 to WidgetSetup(transparency = 10))) } }
        val file = RuntimeEnvironment.getApplication().dataStoreFile("widgetLook")
        val kept = File(file.parentFile, "widgetLook.kept")
        assertTrue(file.renameTo(kept))
        val disk = refusingDisk()
        offerRefused(5 to 50, 6 to 30)

        disk.delete()
        assertTrue(kept.renameTo(file))
        runBlocking { WidgetLookStore.move(intArrayOf(5), intArrayOf(8)) }
        settle()

        assertEquals(mapOf(6 to 30, 8 to 50), transparencies())
    }
}
