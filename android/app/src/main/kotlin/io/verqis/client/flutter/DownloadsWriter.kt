package io.verqis.client.flutter

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.annotation.RequiresApi
import java.io.File
import java.io.IOException

private const val UNKNOWN_TYPE = "application/octet-stream"

/** Where no document picker can ask where, a file goes into the shared Downloads. Returns the name it got. */
internal fun saveIntoDownloads(context: Context, fileName: String, bytes: ByteArray): String =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        intoMediaStore(context, fileName, bytes)
    } else {
        intoFolder(fileName, bytes)
    }

/** MediaStore appends the extension of a known type it was told, so `.backup` as text would end in `.txt`. */
internal fun downloadsTypeOf(fileName: String): String {
    val extension = fileName.substringAfterLast('.', "").lowercase()
    if (extension.isEmpty()) return UNKNOWN_TYPE
    return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: UNKNOWN_TYPE
}

/** The first of `name`, `name (1)`, `name (2)`... that is not taken, the extension kept. */
internal fun freeFileIn(folder: File, fileName: String): File {
    val dot = fileName.lastIndexOf('.').takeIf { it > 0 } ?: fileName.length
    val stem = fileName.substring(0, dot)
    val extension = fileName.substring(dot)
    var candidate = File(folder, fileName)
    var number = 1
    while (candidate.exists()) {
        candidate = File(folder, "$stem ($number)$extension")
        number++
    }
    return candidate
}

@RequiresApi(Build.VERSION_CODES.Q)
private fun intoMediaStore(context: Context, fileName: String, bytes: ByteArray): String {
    val resolver = context.contentResolver
    val pending = ContentValues().apply {
        put(MediaStore.Downloads.DISPLAY_NAME, fileName)
        put(MediaStore.Downloads.MIME_TYPE, downloadsTypeOf(fileName))
        put(MediaStore.Downloads.IS_PENDING, 1)
    }
    val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, pending)
        ?: throw IOException("Downloads took no new file")
    try {
        val stream = resolver.openOutputStream(uri) ?: throw IOException("Downloads gave no stream")
        stream.use { it.write(bytes) }
        val published = resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        if (published == 0) throw IOException("Downloads did not publish the file")
    } catch (e: Exception) {
        try {
            resolver.delete(uri, null, null)
        } catch (left: RuntimeException) {
            e.addSuppressed(left)
        }
        throw e
    }
    // The system renames a file whose name is taken, and the person is told the name it got.
    return resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use { cursor ->
        if (cursor.moveToFirst()) cursor.getString(0) else null
    } ?: fileName
}

@Suppress("DEPRECATION")
private fun intoFolder(fileName: String, bytes: ByteArray): String {
    // The public folder is the only shared place below Android 10, and the permission is asked before.
    val folder = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
    if (!folder.isDirectory && !folder.mkdirs()) throw IOException("No Downloads folder")
    val file = freeFileIn(folder, fileName)
    file.writeBytes(bytes)
    return file.name
}
