package crashes

import (
	"errors"
	"os"
	"path/filepath"
	"runtime/debug"
	"strings"
	"testing"
)

func panics() (err error) {
	defer Caught(&err)
	panic(errors.New("as an error"))
}

func panicsAsText() (answer string) {
	defer CaughtText(&answer)
	panic("as text")
}

func returns() (err error) {
	defer Caught(&err)
	return errors.New("its own")
}

func TestKeptFileCarriesWhatTheLastProcessLeft(t *testing.T) {
	path := filepath.Join(t.TempDir(), "crash.txt")
	// Windows will not remove a file the runtime still holds.
	t.Cleanup(func() {
		mutex.Lock()
		defer mutex.Unlock()
		_ = debug.SetCrashOutput(nil, debug.CrashOptions{})
		if kept != nil {
			kept.Close()
			kept = nil
		}
	})
	if err := os.WriteFile(path, []byte(strings.Repeat("x", TailBytes)+"fatal error: the end"), 0o600); err != nil {
		t.Fatal(err)
	}

	earlier, err := Keep(path)
	if err != nil {
		t.Fatal(err)
	}
	if len(earlier) != TailBytes || !strings.HasSuffix(earlier, "fatal error: the end") {
		t.Fatalf("earlier = %d bytes ending %q, want the last %d", len(earlier), earlier[len(earlier)-20:], TailBytes)
	}

	if err := panics(); err == nil || !strings.HasPrefix(err.Error(), "panic: ") {
		t.Fatalf("a panic answered %v, want an error", err)
	}
	if answer := panicsAsText(); answer != "panic: as text" {
		t.Fatalf("a panic answered %q as text", answer)
	}
	if err := returns(); err == nil || err.Error() != "its own" {
		t.Fatalf("a call that did not panic answered %v", err)
	}

	again, err := Keep(filepath.Join(t.TempDir(), "other.txt"))
	if err != nil || again != "" {
		t.Fatalf("a second Keep answered %q, %v", again, err)
	}
	written, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(written), "fatal error: the end") {
		t.Fatal("the earlier process's trace stayed in the file")
	}
	if strings.Count(string(written), "recovered panic: ") != 2 || !strings.Contains(string(written), "panicsAsText") {
		t.Fatalf("the file holds %q, want both recovered panics with their stacks", written)
	}
}
