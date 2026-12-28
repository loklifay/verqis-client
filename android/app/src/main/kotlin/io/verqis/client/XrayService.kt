package io.verqis.client

import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelService

/** The process of the XRay core. */
class XrayService : TunnelService() {
    override val owner: ServiceOwner get() = ServiceOwner.XRAY
}
