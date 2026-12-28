package io.verqis.client

import android.content.BroadcastReceiver
import android.content.Context
import io.verqis.client.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Acts on [action] off the main thread, with the broadcast held open until [work] ended or failed. */
internal fun BroadcastReceiver.actInBackground(context: Context, tag: String, action: String, work: suspend (Context) -> Unit) {
    val pending = goAsync()
    val application = context.applicationContext
    CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
        try {
            work(application)
        } catch (e: Exception) {
            Log.e(tag, "Failed to act on $action: ${e.javaClass.simpleName}")
        } finally {
            pending.finish()
        }
    }
}
