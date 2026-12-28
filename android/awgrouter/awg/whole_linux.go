package awg

import "golang.org/x/sys/unix"

// sendWhole has the kernel leave the datagrams of a socket in one piece. Without it
// one wider than the path is cut up, once the kernel has learned the width.
func sendWhole(descriptor int, six, whole bool) error {
	level, option := unix.IPPROTO_IP, unix.IP_MTU_DISCOVER
	value := unix.IP_PMTUDISC_WANT
	if whole {
		value = unix.IP_PMTUDISC_PROBE
	}
	if six {
		level, option, value = unix.IPPROTO_IPV6, unix.IPV6_MTU_DISCOVER, unix.IPV6_PMTUDISC_WANT
		if whole {
			value = unix.IPV6_PMTUDISC_PROBE
		}
	}
	return unix.SetsockoptInt(descriptor, level, option, value)
}
