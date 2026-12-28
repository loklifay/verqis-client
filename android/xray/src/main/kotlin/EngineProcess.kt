package io.verqis.client.xray

import android.content.Context
import io.verqis.client.engines.awgrouter.Awgrouter
import io.verqis.client.util.EngineLibrary
import io.verqis.client.util.Log
import java.io.File

private const val TAG = "EngineProcess"

/**
 * The engines library of this process, with the file its fatal Go errors go to. The system does not
 * restart a crashed service, so what a crash left is told at the next start of the same process.
 */
object EngineProcess {
    @Volatile
    private var keeping = false

    fun load(context: Context) {
        EngineLibrary.ensureLoaded(context)
        if (keeping) return
        synchronized(this) {
            if (keeping) return
            keeping = true
            val file = File(context.noBackupFilesDir, "engine-crash-${processSuffix()}.txt")
            try {
                val earlier = Awgrouter.keepCrashes(file.absolutePath)
                if (earlier.isNotBlank()) Log.e(TAG, "The last process of this kind left a trace:\n$earlier")
            } catch (e: Exception) {
                Log.w(TAG, "Crashes of this process are not kept: ${e.javaClass.simpleName}")
            }
        }
    }

    /** One file per process: the window, each engine and the probe die apart. */
    private fun processSuffix(): String {
        val name = try {
            File("/proc/self/cmdline").readText().substringBefore('\u0000')
        } catch (e: Exception) {
            ""
        }
        return name.substringAfter(':', "main").ifEmpty { "main" }
    }
}
