package xrayprobe

import (
	"errors"
	"syscall"
)

// syscall.ECONNREFUSED is Go's own number on Windows, which no socket answers.
const wsaConnectionRefused = syscall.Errno(10061)

func refused(err error) bool { return errors.Is(err, wsaConnectionRefused) }
