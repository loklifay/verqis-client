package enginecommon

import (
	"time"

	glog "gvisor.dev/gvisor/pkg/log"
)

// SilenceGvisor turns the logging of the stack off at the source, as it writes the addresses of forwarded flows.
func SilenceGvisor() {
	glog.SetTarget(silentEmitter{})
	glog.SetLevel(glog.Warning)
}

type silentEmitter struct{}

func (silentEmitter) Emit(int, glog.Level, time.Time, string, ...any) {}
