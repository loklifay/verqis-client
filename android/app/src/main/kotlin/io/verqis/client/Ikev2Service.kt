package io.verqis.client

import io.verqis.client.service.ServiceOwner
import io.verqis.client.service.TunnelService

/** The process that watches the system's IKEv2 profile. */
class Ikev2Service : TunnelService() {
    override val owner: ServiceOwner get() = ServiceOwner.IKEV2
}
