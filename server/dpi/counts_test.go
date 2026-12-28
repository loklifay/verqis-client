package dpi

import (
	"encoding/json"
	"maps"
	"strings"
	"testing"
)

// A handshake counted on a stage is a handshake of the session too: the line
// the snapshot always had must not lose what the stages now count apart.
func TestAStageAddsToTheSessionTally(t *testing.T) {
	var stages Stages
	stage := stages.For("4t", "a1b2c3d4e5f6")
	stage.Decide()
	stage.Counts().note(ShortNone)
	stage.Counts().note(ShortSegment)
	stage.End(OutcomeAnswered)
	stages.For("6t", "policy").Counts().note(ShortRebuild)

	if tally := stages.Total(); tally.Treated != 3 || tally.Short != 2 || tally.LastShort != ShortRebuild {
		t.Errorf("the session counted %+v, want three treated and two short, the last rebuilt", tally)
	}
	report := stages.Report()
	if len(report) != 2 {
		t.Fatalf("reported %d stages, want two", len(report))
	}
	want := StageReport{
		Path:     "4t",
		Mark:     "a1b2c3d4e5f6",
		Decided:  1,
		Treated:  2,
		Short:    map[Shortfall]int64{ShortSegment: 1},
		Answered: 1,
	}
	if got := report[0]; got.Path != want.Path || got.Mark != want.Mark || got.Decided != want.Decided ||
		got.Treated != want.Treated || !maps.Equal(got.Short, want.Short) || got.Answered != want.Answered {
		t.Errorf("the first stage reads %+v, want %+v", got, want)
	}
}

// Each flow ends one way, and the ways are told apart.
func TestEveryOutcomeIsCountedApart(t *testing.T) {
	var stages Stages
	stage := stages.For("4u", "content")
	for _, outcome := range []Outcome{
		OutcomeUnopened, OutcomeAnswered, OutcomeAnswered, OutcomeSilent,
		OutcomeReset, OutcomeFrozen, OutcomeInjected,
	} {
		stage.End(outcome)
	}
	got := stages.Report()[0]
	if got.Unopened != 1 || got.Answered != 2 || got.Silent != 1 || got.Reset != 1 || got.Frozen != 1 || got.Injected != 1 {
		t.Errorf("the outcomes read %+v", got)
	}
}

// The mark is the client's label of a set, and the ledger is what reaches a
// snapshot somebody sends: anything that is not a plain label — a name, an
// address — is filed under one word instead of being carried.
func TestWhatIsNotALabelIsNeverCarried(t *testing.T) {
	var stages Stages
	for _, mark := range []string{"blocked.example", "192.0.2.7", "2001:db8::1", "Mixed", strings.Repeat("a", 33), ""} {
		stages.For("4t", mark).Decide()
	}
	stages.For("[2001:db8::1]", "policy").Decide()

	encoded, err := json.Marshal(stages.Report())
	if err != nil {
		t.Fatal(err)
	}
	for _, leaked := range []string{"example", "192.0.2", "2001", "db8", "Mixed", strings.Repeat("a", 33)} {
		if strings.Contains(string(encoded), leaked) {
			t.Errorf("the report carries %q: %s", leaked, encoded)
		}
	}
	if report := stages.Report(); len(report) != 2 || report[0].Mark != stageOther || report[0].Decided != 6 {
		t.Errorf("the stages read %+v, want every mark that is no label under one", report)
	}
}

// A session that keeps changing its sets would otherwise grow the ledger
// without end.
func TestTheStagesAreBounded(t *testing.T) {
	var stages Stages
	for index := range stagesLimit + 10 {
		stages.For("4t", "m"+strings.Repeat("0", index%30)+string(rune('a'+index%26))).Decide()
	}
	report := stages.Report()
	if len(report) > stagesLimit+1 {
		t.Errorf("the ledger holds %d stages", len(report))
	}
	var decided int64
	for _, stage := range report {
		decided += stage.Decided
	}
	if decided != stagesLimit+10 {
		t.Errorf("%d flows were counted of %d", decided, stagesLimit+10)
	}
}

// The tun session and the proxy port keep a ledger each, and a snapshot shows
// one line per path and set.
func TestTwoLedgersAreReportedAsOne(t *testing.T) {
	var one, other Stages
	one.For("4t", "policy").Decide()
	one.For("4t", "policy").Counts().note(ShortName)
	other.For("4t", "policy").Decide()
	other.For("4t", "policy").Counts().note(ShortName)
	other.For("6t", "policy").Decide()

	merged := MergeStageReports(one.Report(), other.Report())
	if len(merged) != 2 {
		t.Fatalf("merged into %d stages, want two", len(merged))
	}
	if got := merged[0]; got.Path != "4t" || got.Decided != 2 || got.Treated != 2 || got.Short[ShortName] != 2 {
		t.Errorf("the merged stage reads %+v", got)
	}
}

// A connection made without a stage counts nothing and does not fail.
func TestANilStageCountsNothing(t *testing.T) {
	var stage *Stage
	stage.Decide()
	stage.End(OutcomeSilent)
	if stage.Counts() != nil {
		t.Error("a nil stage handed out counts")
	}
}
