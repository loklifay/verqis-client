package io.verqis.client.util

import android.content.Context
import android.os.Build
import android.os.Process
import java.io.File
import java.io.IOException
import java.util.zip.ZipEntry
import java.util.zip.ZipFile

private const val TEMP_PREFIX = "engines-"
private const val TEMP_SUFFIX = ".so"

// Another process may be midway through its own extraction, so only files older than that are stale.
private const val STALE_AFTER_MILLIS = 60_000L

class EngineLoadException(message: String, cause: Throwable) : Exception(message, cause)

/** The one native library every engine is linked into. */
object EngineLibrary {
    const val ENGINES = "gojni"

    @Volatile
    private var loader: EngineLoader? = null

    /** Must precede the first touch of the generated bindings, whose own failure has no name. */
    fun ensureLoaded(context: Context) {
        val active = loader ?: synchronized(this) {
            loader ?: EngineLoader.forDevice(context.applicationContext ?: context).also { loader = it }
        }
        active.ensureLoaded()
    }
}

/** Only ABIs this process can map: a 64-bit library would fail to link in a 32-bit process. */
internal fun processAbis(is64Bit: Boolean, abis64: Array<String>, abis32: Array<String>): List<String> =
    (if (is64Bit) abis64 else abis32).toList()

internal class EngineLoader(
    private val systemLoad: (String) -> Unit,
    private val pathLoad: (String) -> Unit,
    private val abis: () -> List<String>,
    private val apks: () -> List<File>,
    private val temporaryDirectory: () -> File,
    private val now: () -> Long = System::currentTimeMillis
) {
    @Volatile
    private var loaded = false

    fun ensureLoaded() {
        if (loaded) return
        synchronized(this) {
            if (loaded) return
            try {
                systemLoad(EngineLibrary.ENGINES)
            } catch (e: UnsatisfiedLinkError) {
                loadFromApk(e)
            }
            loaded = true
        }
    }

    private fun loadFromApk(systemFailure: UnsatisfiedLinkError) {
        deleteStaleCopies()
        val entryName = { abi: String -> "lib/$abi/lib${EngineLibrary.ENGINES}.so" }
        var unreadable: IOException? = null
        try {
            for (abi in abis()) {
                for (apk in apks()) {
                    try {
                        ZipFile(apk).use { archive ->
                            val entry = archive.getEntry(entryName(abi)) ?: return@use
                            extractAndLoad(archive, entry)
                            return
                        }
                    } catch (e: IOException) {
                        // Another split may still hold the library, so this counts only if none does.
                        unreadable = unreadable ?: e
                    }
                }
            }
        } catch (e: UnsatisfiedLinkError) {
            throw EngineLoadException("The engines library ${EngineLibrary.ENGINES} could not be loaded", e)
        }
        unreadable?.let {
            throw EngineLoadException("The engines library ${EngineLibrary.ENGINES} could not be extracted", it)
        }
        throw EngineLoadException("The APK does not contain the engines library ${EngineLibrary.ENGINES}", systemFailure)
    }

    private fun extractAndLoad(archive: ZipFile, entry: ZipEntry) {
        val copy = File.createTempFile(TEMP_PREFIX, TEMP_SUFFIX, temporaryDirectory())
        try {
            copy.outputStream().use { output ->
                archive.getInputStream(entry).use { input -> input.copyTo(output) }
                output.fd.sync()
            }
            pathLoad(copy.absolutePath)
        } finally {
            copy.delete()
        }
    }

    private fun deleteStaleCopies() {
        val cutoff = now() - STALE_AFTER_MILLIS
        temporaryDirectory()
            .listFiles { file -> file.name.startsWith(TEMP_PREFIX) && file.name.endsWith(TEMP_SUFFIX) }
            ?.filter { it.lastModified() < cutoff }
            ?.forEach { it.delete() }
    }

    companion object {
        fun forDevice(context: Context) = EngineLoader(
            systemLoad = System::loadLibrary,
            pathLoad = System::load,
            abis = { processAbis(Process.is64Bit(), Build.SUPPORTED_64_BIT_ABIS, Build.SUPPORTED_32_BIT_ABIS) },
            apks = {
                val info = context.applicationInfo
                listOf(info.sourceDir).plus(info.splitSourceDirs.orEmpty()).map(::File)
            },
            temporaryDirectory = { context.codeCacheDir }
        )
    }
}
