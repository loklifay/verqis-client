package router

import (
	"syscall"
	"time"
	"unsafe"
)

// The runtime's clock on Windows moves with the timer interrupt, which is far
// coarser than one packet's trip through the engine.
var (
	performanceCounter   = syscall.NewLazyDLL("kernel32.dll").NewProc("QueryPerformanceCounter")
	performanceFrequency = func() int64 {
		var frequency int64
		syscall.NewLazyDLL("kernel32.dll").NewProc("QueryPerformanceFrequency").Call(uintptr(unsafe.Pointer(&frequency)))
		return frequency
	}()
)

func preciseNow() time.Duration {
	var counter int64
	performanceCounter.Call(uintptr(unsafe.Pointer(&counter)))
	return time.Duration(counter/performanceFrequency*int64(time.Second) + counter%performanceFrequency*int64(time.Second)/performanceFrequency)
}

func processCPU() time.Duration {
	var creation, exit, kernel, user syscall.Filetime
	if err := syscall.GetProcessTimes(syscall.Handle(^uintptr(0)), &creation, &exit, &kernel, &user); err != nil {
		panic(err)
	}
	ticks := func(time syscall.Filetime) int64 { return int64(time.HighDateTime)<<32 | int64(time.LowDateTime) }
	return time.Duration((ticks(kernel) + ticks(user)) * 100)
}
