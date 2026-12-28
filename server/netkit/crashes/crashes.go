// Package crashes keeps what ends an engine process in a file its next start
// reads, and turns a panic on the goroutine of an exported call into an error,
// as gomobile ends the process on a panic and Android does not restart the service.
package crashes

import (
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"runtime/debug"
	"sync"
	"time"
)

// TailBytes bounds what [Keep] hands back of an earlier process's file.
const TailBytes = 16 << 10

var (
	mutex sync.Mutex
	kept  *os.File
)

// Keep makes path the file the runtime writes a fatal error to and [Caught]
// writes a recovered panic to, and answers the tail of what an earlier process
// left there. Only the first call of a process takes effect.
func Keep(path string) (string, error) {
	mutex.Lock()
	defer mutex.Unlock()
	if kept != nil {
		return "", nil
	}
	earlier, err := tail(path)
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		return "", err
	}
	file, err := os.OpenFile(path, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return earlier, err
	}
	if err := debug.SetCrashOutput(file, debug.CrashOptions{}); err != nil {
		file.Close()
		return earlier, err
	}
	kept = file
	return earlier, nil
}

// Caught is deferred directly by an exported call returning an error: recover
// sees a panic only from the deferred function itself.
func Caught(err *error) {
	recovered := recover()
	if recovered == nil {
		return
	}
	*err = noted(recovered)
}

// CaughtText is [Caught] for a call that answers its error as text.
func CaughtText(answer *string) {
	recovered := recover()
	if recovered == nil {
		return
	}
	*answer = noted(recovered).Error()
}

func noted(recovered any) error {
	stack := debug.Stack()
	mutex.Lock()
	if kept != nil {
		fmt.Fprintf(kept, "%s recovered panic: %v\n%s\n", time.Now().UTC().Format(time.RFC3339), recovered, stack)
	}
	mutex.Unlock()
	return fmt.Errorf("panic: %v", recovered)
}

func tail(path string) (string, error) {
	file, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil {
		return "", err
	}
	if size := info.Size(); size > TailBytes {
		if _, err := file.Seek(size-TailBytes, io.SeekStart); err != nil {
			return "", err
		}
	}
	read, err := io.ReadAll(io.LimitReader(file, TailBytes))
	return string(read), err
}
