package io.verqis.client.flutter

import android.content.ContentProvider
import android.content.ContentUris
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import java.io.File
import java.io.IOException
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
internal class DownloadsWriterTest {

    @Test
    fun `a taken name gets the next number before its extension`() {
        val folder = Files.createTempDirectory("downloads").toFile()
        File(folder, "AmneziaVPN.backup").writeText("first")
        File(folder, "AmneziaVPN (1).backup").writeText("second")

        assertEquals("AmneziaVPN (2).backup", freeFileIn(folder, "AmneziaVPN.backup").name)
        assertEquals("licences", freeFileIn(folder, "licences").name)
    }

    @Test
    fun `an extension the system does not know is saved as bytes, so nothing is appended to it`() {
        assertEquals("text/plain", downloadsTypeOf("sites.TXT"))
        assertEquals("application/octet-stream", downloadsTypeOf("AmneziaVPN.backup"))
        assertEquals("application/octet-stream", downloadsTypeOf("wg0"))
    }

    class FakeDownloads : ContentProvider() {
        var publishes = 1
        var failure: RuntimeException? = null
        var deleted = 0
        private val file = File.createTempFile("downloads", null)

        override fun onCreate(): Boolean = true

        override fun insert(uri: Uri, values: ContentValues?): Uri = ContentUris.withAppendedId(uri, 7)

        override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor =
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.parseMode(mode))

        override fun update(uri: Uri, values: ContentValues?, selection: String?, arguments: Array<out String>?): Int {
            failure?.let { throw it }
            return publishes
        }

        override fun delete(uri: Uri, selection: String?, arguments: Array<out String>?): Int = ++deleted

        override fun query(
            uri: Uri,
            projection: Array<out String>?,
            selection: String?,
            arguments: Array<out String>?,
            order: String?
        ): Cursor = MatrixCursor(projection).apply { addRow(arrayOf("backup (1).vpn")) }

        override fun getType(uri: Uri): String? = null
    }

    private fun downloads(): FakeDownloads =
        Robolectric.buildContentProvider(FakeDownloads::class.java).create(MediaStore.AUTHORITY).get()

    private fun save(): String = saveIntoDownloads(RuntimeEnvironment.getApplication(), "backup.vpn", byteArrayOf(1, 2, 3))

    @Test
    fun `a published file is told under the name the system gave it`() {
        val downloads = downloads()

        assertEquals("backup (1).vpn", save())
        assertEquals(0, downloads.deleted)
    }

    @Test
    fun `a file the system did not publish is a failure and is taken back`() {
        val downloads = downloads().apply { publishes = 0 }

        assertThrows(IOException::class.java) { save() }
        assertEquals(1, downloads.deleted)
    }

    @Test
    fun `a refused publication is the failure told, and the file is taken back`() {
        val refusal = SecurityException("Not yours")
        val downloads = downloads().apply { failure = refusal }

        assertSame(refusal, assertThrows(SecurityException::class.java) { save() })
        assertEquals(1, downloads.deleted)
    }
}
