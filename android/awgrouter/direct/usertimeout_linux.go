package direct

import (
	"net"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

// setUserTimeout bounds how long sent data may go unacknowledged before the
// kernel gives the connection up, zero restores the system's own bound.
func setUserTimeout(connection net.Conn, bound time.Duration) {
	raw, ok := connection.(syscall.Conn)
	if !ok {
		return
	}
	control, err := raw.SyscallConn()
	if err != nil {
		return
	}
	_ = control.Control(func(descriptor uintptr) {
		_ = unix.SetsockoptInt(
			int(descriptor), unix.IPPROTO_TCP, unix.TCP_USER_TIMEOUT, int(bound.Milliseconds()),
		)
	})
}
