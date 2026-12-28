package io.verqis.client

import android.content.Context
import io.verqis.client.awg.XrayDoor
import io.verqis.client.wireguard.RaisedHop
import io.verqis.client.xray.XrayChainEntry

/** The XRay first hop of the AmneziaWG process: one core per process, so one door for both engines there. */
class XrayEntryDoor(private val context: Context) : XrayDoor {

    private var entry: XrayChainEntry? = null

    @Synchronized
    override fun open(document: String, beneath: List<RaisedHop>, protect: (Int) -> Boolean) {
        entry = XrayChainEntry.start(context, document, beneath, protect)
    }

    @Synchronized
    override fun close() {
        entry?.stop()
        entry = null
    }
}
