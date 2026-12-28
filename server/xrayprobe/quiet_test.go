package xrayprobe

import (
	"context"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"
)

const doorVariable = "XRAYPROBE_TEST_DOOR"

// In a process of its own: a core another test raised has replaced the log.
func TestADoorKnockedOnBeforeAnyCoreIsNotPrinted(t *testing.T) {
	if door := os.Getenv(doorVariable); door != "" {
		Knock(context.Background(), []string{door}, time.Second)
		return
	}
	door := listening(t, hangUp)
	command := exec.Command(os.Args[0], "-test.run=^"+t.Name()+"$")
	command.Env = append(os.Environ(), doorVariable+"="+door)

	printed, err := command.CombinedOutput()

	if err != nil {
		t.Fatalf("%v: %s", err, printed)
	}
	if strings.Contains(string(printed), door) {
		t.Fatalf("the door was printed: %s", printed)
	}
}
