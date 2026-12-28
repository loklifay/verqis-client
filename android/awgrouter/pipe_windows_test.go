package awgrouter

import (
	"os"
	"syscall"
	"testing"
)

// rawPipe hands out the write end as a bare handle with no [os.File] to close it again.
func rawPipe(t *testing.T) (*os.File, int32, func()) {
	t.Helper()
	var reader, writer syscall.Handle
	if err := syscall.CreatePipe(&reader, &writer, nil, 0); err != nil {
		t.Fatalf("no pipe to stand in for the interface: %v", err)
	}
	return os.NewFile(uintptr(reader), "reader"), int32(writer), func() { _ = syscall.CloseHandle(writer) }
}
