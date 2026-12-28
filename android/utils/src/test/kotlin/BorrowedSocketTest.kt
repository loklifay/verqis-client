package io.verqis.client.util

import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileDescriptor
import java.io.FileOutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNetwork
import org.robolectric.util.ReflectionHelpers

@RunWith(RobolectricTestRunner::class)
class BorrowedSocketTest {

    @Test
    fun `the owner keeps its descriptor after the network is tied to it`() {
        val folder = TemporaryFolder().apply { create() }
        val file = File(folder.root, "socket")
        val owned = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_READ_WRITE)
        val network = ShadowNetwork.newInstance(7)

        network.bindBorrowedSocket(owned.fd)

        assertEquals(1, ReflectionHelpers.getField<Set<FileDescriptor>>(shadowOf(network), "boundFileDescriptors").size)
        assertTrue(owned.fileDescriptor.valid())
        FileOutputStream(owned.fileDescriptor).write(1)
        assertEquals(1L, file.length())
        owned.close()
        folder.delete()
    }
}
