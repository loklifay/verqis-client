package io.verqis.client.util

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class EngineLoaderTest {

    private val directory = Files.createTempDirectory("engines").toFile()
    private val codeCache = File(directory, "code_cache").apply { mkdirs() }
    private val pathsLoaded = mutableListOf<String>()

    @After
    fun tearDown() {
        directory.deleteRecursively()
    }

    private fun apk(name: String, vararg entries: String) = File(directory, name).apply {
        ZipOutputStream(outputStream()).use { zip ->
            for (entry in entries) {
                zip.putNextEntry(ZipEntry(entry))
                zip.write("$name:$entry".toByteArray())
                zip.closeEntry()
            }
        }
    }

    private fun failingSystemLoad(): (String) -> Unit = { throw UnsatisfiedLinkError("not found") }

    private fun loader(
        systemLoad: (String) -> Unit,
        abis: List<String> = listOf("arm64-v8a", "armeabi-v7a"),
        apks: List<File> = emptyList(),
        pathLoad: (String) -> Unit = { pathsLoaded += it }
    ) = EngineLoader(systemLoad, pathLoad, { abis }, { apks }, { codeCache })

    @Test
    fun `a system load runs once and leaves nothing in the code cache`() {
        var loads = 0
        val loader = loader({ assertEquals("gojni", it); loads++ })

        loader.ensureLoaded()
        loader.ensureLoaded()

        assertEquals(1, loads)
        assertEquals(0, codeCache.list()?.size)
    }

    @Test
    fun `a failed system load extracts from the split that holds the abi`() {
        val base = apk("base.apk", "assets/x")
        val split = apk("split.apk", "lib/arm64-v8a/libgojni.so")

        loader(failingSystemLoad(), apks = listOf(base, split)).ensureLoaded()

        assertEquals(1, pathsLoaded.size)
        assertFalse(File(pathsLoaded.single()).exists())
        assertEquals(0, codeCache.list()?.size)
    }

    /** The marker of every library loaded, read while its copy exists. */
    private fun loadedOf(abis: List<String>, apks: List<File>): List<String> {
        val markers = mutableListOf<String>()
        loader(failingSystemLoad(), abis, apks, pathLoad = { markers += File(it).readText() }).ensureLoaded()
        return markers
    }

    @Test
    fun `the first abi by preference wins in whichever archive it is`() {
        val v7 = apk("v7.apk", "lib/armeabi-v7a/libgojni.so")
        val v8 = apk("v8.apk", "lib/arm64-v8a/libgojni.so")

        for (apks in listOf(listOf(v7, v8), listOf(v8, v7))) {
            assertEquals(
                listOf("v8.apk:lib/arm64-v8a/libgojni.so"),
                loadedOf(listOf("arm64-v8a", "armeabi-v7a"), apks)
            )
            assertEquals(
                listOf("v7.apk:lib/armeabi-v7a/libgojni.so"),
                loadedOf(listOf("armeabi-v7a", "arm64-v8a"), apks)
            )
        }
        assertEquals(0, codeCache.list()?.size)
    }

    @Test
    fun `no entry in any archive says so names the library and retries`() {
        val base = apk("base.apk", "assets/x")
        var attempts = 0
        val loader = loader({ attempts++; throw UnsatisfiedLinkError("not found") }, apks = listOf(base))

        val failure = assertThrows(EngineLoadException::class.java) { loader.ensureLoaded() }
        assertThrows(EngineLoadException::class.java) { loader.ensureLoaded() }

        assertTrue(failure.message.orEmpty().contains("APK"))
        assertTrue(failure.message.orEmpty().contains("gojni"))
        assertTrue(failure.cause is UnsatisfiedLinkError)
        assertEquals(2, attempts)
        assertEquals(0, codeCache.list()?.size)
    }

    @Test
    fun `a link failure of the extracted copy keeps its cause and removes the copy`() {
        val base = apk("base.apk", "lib/arm64-v8a/libgojni.so")
        val link = UnsatisfiedLinkError("wrong ELF class")

        val failure = assertThrows(EngineLoadException::class.java) {
            loader(failingSystemLoad(), apks = listOf(base), pathLoad = { throw link }).ensureLoaded()
        }

        assertEquals(link, failure.cause)
        assertTrue(failure.message.orEmpty().contains("gojni"))
        assertFalse(failure.message.orEmpty().contains(directory.path))
        assertEquals(0, codeCache.list()?.size)
    }

    private fun unreadableApk() = File(directory, "broken.apk").apply { writeText("not a zip archive") }

    @Test
    fun `an unreadable archive does not end the search`() {
        val split = apk("split.apk", "lib/arm64-v8a/libgojni.so")

        loader(failingSystemLoad(), apks = listOf(unreadableApk(), split)).ensureLoaded()

        assertEquals(1, pathsLoaded.size)
    }

    @Test
    fun `an unreadable archive is reported when no archive yields the library`() {
        val failure = assertThrows(EngineLoadException::class.java) {
            loader(failingSystemLoad(), apks = listOf(unreadableApk(), apk("base.apk", "assets/x"))).ensureLoaded()
        }

        assertTrue(failure.cause is IOException)
        assertTrue(failure.message.orEmpty().contains("gojni"))
    }

    @Test
    fun `only the abis of the process's own bitness are tried`() {
        val abis64 = arrayOf("arm64-v8a")
        val abis32 = arrayOf("armeabi-v7a", "armeabi")

        assertEquals(listOf("arm64-v8a"), processAbis(true, abis64, abis32))
        assertEquals(listOf("armeabi-v7a", "armeabi"), processAbis(false, abis64, abis32))
    }

    @Test
    fun `an old copy is removed and a fresh one of another process is left alone`() {
        val stale = File(codeCache, "engines-1.so").apply {
            writeText("old")
            setLastModified(System.currentTimeMillis() - 3_600_000)
        }
        val fresh = File(codeCache, "engines-2.so").apply { writeText("fresh") }

        loader(failingSystemLoad(), apks = listOf(apk("base.apk", "lib/arm64-v8a/libgojni.so"))).ensureLoaded()

        assertFalse(stale.exists())
        assertTrue(fresh.exists())
    }

    @Test
    fun `concurrent callers load it once`() {
        val loads = AtomicInteger()
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val loader = loader({
            loads.incrementAndGet()
            entered.countDown()
            release.await()
        })
        val first = Thread { loader.ensureLoaded() }.apply { start() }
        assertTrue(entered.await(5, TimeUnit.SECONDS))
        val second = Thread { loader.ensureLoaded() }.apply { start() }

        release.countDown()
        first.join(5_000)
        second.join(5_000)
        assertFalse(first.isAlive || second.isAlive)

        assertEquals(1, loads.get())
    }
}
