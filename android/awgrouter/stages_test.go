package awgrouter

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"

	"verqis.local/dpi"
)

// The stages ride the sample into a snapshot, with counts by path and set and no name or address.
func TestTheStagesTravelAsCountsAndNothingElse(t *testing.T) {
	var stages dpi.Stages
	stages.For("4t", "a1b2c3d4e5f6").Decide()
	stages.For("4t", "a1b2c3d4e5f6").End(dpi.OutcomeSilent)
	stages.For("6u", "blocked.example").Decide()
	stages.For("[2001:db8::1]:443", "policy").Decide()

	var wire []map[string]any
	if err := json.Unmarshal([]byte(stagesOnTheWire(stages.Report())), &wire); err != nil {
		t.Fatalf("the stages do not read back: %v", err)
	}
	if len(wire) != 3 {
		t.Fatalf("%d stages travelled, want three", len(wire))
	}
	allowed := []string{
		"engine", "path", "mark", "decided", "unopened", "treated", "short",
		"answered", "silent", "reset", "frozen", "injected",
	}
	for _, stage := range wire {
		if stage["engine"] != "router" {
			t.Errorf("a stage is named by %v", stage["engine"])
		}
		for key, value := range stage {
			if !slices.Contains(allowed, key) {
				t.Errorf("a stage carries %q", key)
			}
			if text, ok := value.(string); ok && strings.ContainsAny(text, ".:[]") {
				t.Errorf("a stage carries %q under %q", text, key)
			}
		}
	}
	if stagesOnTheWire(nil) != "" {
		t.Error("a session with no stages sent some")
	}
}
