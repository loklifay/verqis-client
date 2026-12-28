//go:build !linux

package dpi

import "syscall"

// Gifting pages is a Linux pipe and splice, elsewhere a real socket answers
// [ErrNoSocketControl].

func sendFake(syscall.RawConn, []byte, []byte, func()) (int, error) {
	return 0, ErrNoSocketControl
}
