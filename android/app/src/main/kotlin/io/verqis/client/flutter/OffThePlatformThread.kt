package io.verqis.client.flutter

import io.verqis.client.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import io.verqis.client.flutter.pigeon.FlutterError

/** For pigeon handlers, which start on the main dispatcher. */
internal suspend fun <T> offThePlatformThread(errorCode: String, tag: String, work: () -> T): T =
    withContext(Dispatchers.IO) {
        try {
            work()
        } catch (e: Exception) {
            Log.e(tag, "Call failed: $e")
            throw FlutterError(errorCode, e.message)
        }
    }
