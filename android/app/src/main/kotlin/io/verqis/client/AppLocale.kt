package io.verqis.client

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.LocaleList
import android.util.AtomicFile
import io.verqis.client.util.Log
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.Locale

private const val TAG = "AppLocale"
private const val LANGUAGE_FILE_NAME = "app_language"

/**
 * For what Android draws without Flutter. From Android 13 the system keeps it, before that a file
 * every process rereads, since nothing tells the tunnel's process it changed.
 */
object AppLocale {

    val systemKeepsIt: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU

    /** Null for the language of the device. */
    fun languageCode(context: Context): String? =
        if (systemKeepsIt) {
            context.getSystemService(LocaleManager::class.java)
                ?.applicationLocales
                ?.takeUnless { it.isEmpty }
                ?.get(0)
                ?.let(::languageOf)
        } else {
            readFile(context)
        }

    /** Throws when the file was not written: the notifications would stay in the former language. */
    fun setLanguageCode(context: Context, code: String?) {
        if (systemKeepsIt) {
            context.getSystemService(LocaleManager::class.java)?.applicationLocales =
                if (code == null) LocaleList.getEmptyLocaleList()
                else LocaleList.forLanguageTags(code)
        } else {
            writeFile(context, code)
        }
    }

    // The tag says `id` for Indonesian, as Dart and the ARB files do, `language` says `in`.
    private fun languageOf(locale: Locale): String =
        locale.toLanguageTag().substringBefore('-')

    private fun file(context: Context) =
        AtomicFile(File(context.filesDir, LANGUAGE_FILE_NAME))

    private fun readFile(context: Context): String? = try {
        file(context).readFully().decodeToString().ifBlank { null }
    } catch (_: FileNotFoundException) {
        null
    } catch (e: IOException) {
        Log.e(TAG, "Failed to read the language: $e")
        null
    }

    private fun writeFile(context: Context, code: String?) {
        val file = file(context)
        if (code == null) {
            file.delete()
            return
        }
        val stream = file.startWrite()
        try {
            stream.write(code.encodeToByteArray())
            file.finishWrite(stream)
        } catch (e: IOException) {
            file.failWrite(stream)
            throw e
        }
    }
}

/** Taken per string read, not per component: a notification outlives a change of the language. */
fun Context.localized(): Context {
    // The system puts its choice into every process's configuration first.
    if (AppLocale.systemKeepsIt) return this
    val code = AppLocale.languageCode(this) ?: return this
    val configuration = Configuration(resources.configuration).apply {
        setLocales(LocaleList.forLanguageTags(code))
    }
    return createConfigurationContext(configuration)
}
