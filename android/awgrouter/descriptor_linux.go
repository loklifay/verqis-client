package awgrouter

import (
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// tunDevice is the descriptor the system handed over, driven by the tun code of `amneziawg-go`,
// which handles batching, offsets and the virtio header of offloads.
type tunDevice = tun.Device

func openDescriptor(descriptor int) (tunDevice, error) {
	device, _, err := tun.CreateUnmonitoredTUNFromFD(descriptor)
	return device, err
}
