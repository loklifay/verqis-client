package portmap

import (
	"maps"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"testing"
)

func TestThePolicySkipsWhatItCannotRead(t *testing.T) {
	policy, skipped := ParsePolicy("# owner's devices\r\n10.8.1.5 3\n\n10.8.1.6 0 # unlimited\n" +
		"10.8.1.7\nfd00::5 1\n10.8.1.8 -1\n10.8.1.9 two\n10.8.1.5 9\n10.8.1.10 1 extra\n")
	want := Policy{netip.MustParseAddr("10.8.1.5"): 3, netip.MustParseAddr("10.8.1.6"): 0}
	if !maps.Equal(policy, want) {
		t.Fatalf("policy = %v", policy)
	}
	if !slices.Equal(skipped, []int{5, 6, 7, 8, 9, 10}) {
		t.Fatalf("skipped = %v", skipped)
	}
}

func TestThePolicyFileIsReadAgainOnlyWhenItChanges(t *testing.T) {
	path := filepath.Join(t.TempDir(), "policy")
	var logs []string
	logf := func(format string, args ...any) { logs = append(logs, format) }
	file := policyFile{path: path}

	if !file.refresh(logf) || len(file.policy) != 0 {
		t.Fatal("a missing file is not an empty policy")
	}
	if file.refresh(logf) {
		t.Fatal("a file still missing changed")
	}
	if err := os.WriteFile(path, []byte("10.8.1.5 1\nnonsense\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if !file.refresh(logf) || file.policy[netip.MustParseAddr("10.8.1.5")] != 1 {
		t.Fatalf("policy = %v", file.policy)
	}
	if len(logs) != 1 {
		t.Fatalf("logs = %v", logs)
	}
	if file.refresh(logf) || len(logs) != 1 {
		t.Fatal("an unchanged file was read again")
	}
	if err := os.WriteFile(path, []byte("10.8.1.5 2\n10.8.1.6 1\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if !file.refresh(logf) || len(file.policy) != 2 {
		t.Fatalf("policy = %v", file.policy)
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if !file.refresh(logf) || len(file.policy) != 0 {
		t.Fatal("a removed file still allows")
	}
}
