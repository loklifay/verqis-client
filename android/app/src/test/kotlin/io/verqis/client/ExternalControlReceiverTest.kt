package io.verqis.client

import android.content.Intent
import androidx.datastore.dataStoreFile
import io.verqis.client.service.waitUntil
import java.io.IOException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
internal class ExternalControlReceiverTest {

    @Test
    fun `a fired plugin action that throws hands back a failure`() {
        val result = runBlocking { ExternalControlReceiver().firedResultOf { throw IOException("The store is gone") } }

        assertEquals(TASKER_RESULT_FAILED, result.code)
        assertEquals(mapOf(PLUGIN_VARIABLE_RESULT to "failed"), result.variables)
    }

    @Test
    fun `a toggle with a state that cannot be read starts nothing and says it failed`() {
        val app = RuntimeEnvironment.getApplication()
        runBlocking { ExternalControlStore.store(ExternalControl(enabled = true, secret = "secret")) }
        app.dataStoreFile("vpnState").mkdirs()

        app.sendBroadcast(
            Intent(app, ExternalControlReceiver::class.java).setAction(ExternalCommand.TOGGLE.action).putExtra(EXTRA_SECRET, "secret")
        )

        waitUntil("the answer") { shadowOf(app).broadcastIntents.any { it.action == ACTION_EXTERNAL_STATE } }
        val answer = shadowOf(app).broadcastIntents.single { it.action == ACTION_EXTERNAL_STATE }
        assertEquals(ExternalRefusal.FAILED.wireName, answer.getStringExtra(EXTRA_ERROR))
        assertFalse(answer.hasExtra(EXTRA_STATE))
        assertNull(shadowOf(app).nextStartedService)
    }
}
