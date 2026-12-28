package dpi

import (
	"syscall"

	"golang.org/x/sys/unix"
)

// The hop limit lives under a different option for each family, and both are
// settable without root.

func readHops(descriptor uintptr, sixed bool) (int, error) {
	if sixed {
		return syscall.GetsockoptInt(int(descriptor), syscall.IPPROTO_IPV6, syscall.IPV6_UNICAST_HOPS)
	}
	return syscall.GetsockoptInt(int(descriptor), syscall.IPPROTO_IP, syscall.IP_TTL)
}

func writeHops(descriptor uintptr, sixed bool, hops int) error {
	if sixed {
		return syscall.SetsockoptInt(int(descriptor), syscall.IPPROTO_IPV6, syscall.IPV6_UNICAST_HOPS, hops)
	}
	return syscall.SetsockoptInt(int(descriptor), syscall.IPPROTO_IP, syscall.IP_TTL, hops)
}

// sendOutOfBand writes one byte with the urgent pointer set, which a `net.Conn`
// cannot do.
func sendOutOfBand(descriptor uintptr, value byte) error {
	return syscall.Sendmsg(int(descriptor), []byte{value}, nil, nil, syscall.MSG_OOB)
}

// sendOutOfBandData sends [data] with the urgent flag, which marks the last byte
// taken as out-of-band, and answers how many were taken.
func sendOutOfBandData(descriptor uintptr, data []byte) (int, error) {
	return unix.SendmsgN(int(descriptor), data, nil, nil, unix.MSG_OOB)
}
