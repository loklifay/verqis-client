package io.verqis.client.util

import android.net.Network
import android.os.ParcelFileDescriptor

/**
 * Ties a socket someone else owns to this network through a duplicate: the network is a mark
 * the duplicate shares, and adopting [descriptor] would close the owner's socket.
 */
fun Network.bindBorrowedSocket(descriptor: Int) {
    ParcelFileDescriptor.fromFd(descriptor).use { duplicate -> bindSocket(duplicate.fileDescriptor) }
}
