package io.verqis.client.xray

import io.verqis.client.util.Log
import java.io.File
import java.io.IOException
import io.verqis.client.protocol.RaiseException

private const val TAG = "Xray"

/**
 * Hands [use] the path of [file] holding [text] and deletes the file whatever happens, a write
 * that failed halfway included: the file carries the server keys in the clear.
 */
internal fun <T> withConfigFile(
    file: File,
    text: String,
    write: (File, String) -> Unit = { into, content -> into.writeText(content) },
    use: (String) -> T,
): T {
    try {
        try {
            write(file, text)
        } catch (e: IOException) {
            throw RaiseException("Failed to write xray config: ${e.message}")
        }
        return use(file.absolutePath)
    } finally {
        if (file.exists() && !file.delete()) {
            Log.w(TAG, "The config file stayed behind")
        }
    }
}
