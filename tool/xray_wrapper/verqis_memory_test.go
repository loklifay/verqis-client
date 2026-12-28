// Copied into xray by tool/xray_sources.dart.
package xray

import (
	"math"
	"runtime"
	"runtime/debug"
	"strings"
	"testing"
)

func TestVerqisMemoryLimitStartsNothing(t *testing.T) {
	defer debug.SetGCPercent(debug.SetGCPercent(100))
	defer debug.SetMemoryLimit(debug.SetMemoryLimit(math.MaxInt64))

	const calls = 5
	for range calls {
		setMaxMemory(50 << 20)
	}

	buffer := make([]byte, 1<<20)
	traces := string(buffer[:runtime.Stack(buffer, true)])
	for trace := range strings.SplitSeq(traces, "\n\n") {
		if strings.Contains(trace, "nodep.") || strings.Contains(trace, "setMaxMemory") {
			t.Fatalf("the memory limit left a goroutine behind:\n%s", trace)
		}
	}
	if limit := debug.SetMemoryLimit(-1); limit != 50<<20 {
		t.Fatalf("the limit is %d", limit)
	}
	if percent := debug.SetGCPercent(100); percent != 100 {
		t.Fatalf("GOGC was lowered to %d", percent)
	}
}
