package io.verqis.client

import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelService

/** The process of the WireGuard-family engines and of local sessions. */
class AwgService : TunnelService() {
    override val owner: ServiceOwner get() = ServiceOwner.AWG
}
