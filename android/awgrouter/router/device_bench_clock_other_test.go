//go:build !windows

package router

import (
	"syscall"
	"time"
)

var clockOrigin = time.Now()

func preciseNow() time.Duration { return time.Since(clockOrigin) }

func processCPU() time.Duration {
	var usage syscall.Rusage
	if err := syscall.Getrusage(syscall.RUSAGE_SELF, &usage); err != nil {
		panic(err)
	}
	return time.Duration(usage.Utime.Nano() + usage.Stime.Nano())
}
