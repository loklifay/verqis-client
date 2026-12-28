//go:build !linux

package awgrouter

import (
	"errors"

	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// The artifact runs only on Android. This half lets the package build where the tests run.
type tunDevice = tun.Device

func openDescriptor(int) (tunDevice, error) {
	return nil, errors.New("a tunnel descriptor is only handed over on Android")
}
