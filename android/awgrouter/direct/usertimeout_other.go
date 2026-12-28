//go:build !linux

package direct

import (
	"net"
	"time"
)

func setUserTimeout(net.Conn, time.Duration) {}
