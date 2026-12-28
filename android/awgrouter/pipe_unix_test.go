//go:build !windows

package awgrouter

import (
	"os"
	"syscall"
	"testing"
)

// rawPipe hands out the write end as a bare descriptor with no [os.File] to close it again.
func rawPipe(t *testing.T) (*os.File, int32, func()) {
	t.Helper()
	ends := make([]int, 2)
	if err := syscall.Pipe(ends); err != nil {
		t.Fatalf("no pipe to stand in for the interface: %v", err)
	}
	return os.NewFile(uintptr(ends[0]), "reader"), int32(ends[1]), func() { _ = syscall.Close(ends[1]) }
}
