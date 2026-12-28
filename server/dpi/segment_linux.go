//go:build linux

package dpi

import "syscall"

// SetMaxSegment tells the kernel the largest segment this connection may send,
// for everything written, so a censor reading the first packet sees only that
// much of the handshake.
func SetMaxSegment(descriptor uintptr, segment int) error {
	return syscall.SetsockoptInt(
		int(descriptor), syscall.IPPROTO_TCP, syscall.TCP_MAXSEG, max(segment, minSegment),
	)
}

// minSegment is the kernel's TCP_MIN_MSS, a smaller one is refused with EINVAL.
const minSegment = 88
