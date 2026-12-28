package dpi

import (
	"cmp"
	"maps"
	"slices"
	"sync"
	"sync/atomic"
)

// Shortfall names why a handshake got less than its strategy asked for, empty
// is all of it.
type Shortfall string

const (
	ShortNone Shortfall = ""

	// A cut was asked at a place this payload has none: a number past its end,
	// a landmark of a name it does not carry.
	ShortPosition Shortfall = "position"

	// The handshake could not be cut into records.
	ShortRecords Shortfall = "records"

	// A decoy was asked for and there was no name in the payload to replace.
	ShortName Shortfall = "name"

	// No segment ahead of the last held the whole name, so no decoy went out.
	ShortSegment Shortfall = "segment"

	// The hello could not be rebuilt under the chosen name, and its own name
	// was scrambled in place instead.
	ShortRebuild Shortfall = "rebuild"

	// The socket does not let the hop limit be set, or failed to for one trick.
	ShortSocket Shortfall = "socket"

	// Nothing of the strategy touched the handshake at all: it went out as a
	// plain one would.
	ShortUnapplied Shortfall = "unapplied"
)

var shortfalls = [...]Shortfall{
	ShortPosition, ShortRecords, ShortName, ShortSegment, ShortRebuild, ShortSocket, ShortUnapplied,
}

// Counts is what a session's bypass did to the handshakes it treated. No name
// or payload is kept: these travel into a diagnostics snapshot.
type Counts struct {
	treated, short atomic.Int64
	last           atomic.Pointer[Shortfall]
	reasons        [len(shortfalls)]atomic.Int64

	// within is the session's counts a [Stage]'s are part of.
	within *Counts
}

// Tally is [Counts] read once.
type Tally struct {
	Treated   int64
	Short     int64
	LastShort Shortfall
	// Reasons is [Tally.Short] by why, only the reasons that happened.
	Reasons map[Shortfall]int64
}

// note is safe on nil: a connection made without counts counts nothing.
func (c *Counts) note(short Shortfall) {
	for ; c != nil; c = c.within {
		c.treated.Add(1)
		if short == ShortNone {
			continue
		}
		c.short.Add(1)
		c.last.Store(&short)
		if index := slices.Index(shortfalls[:], short); index >= 0 {
			c.reasons[index].Add(1)
		}
	}
}

func (c *Counts) Read() Tally {
	if c == nil {
		return Tally{}
	}
	tally := Tally{Treated: c.treated.Load(), Short: c.short.Load()}
	if last := c.last.Load(); last != nil {
		tally.LastShort = *last
	}
	for index, reason := range shortfalls {
		if count := c.reasons[index].Load(); count > 0 {
			if tally.Reasons == nil {
				tally.Reasons = make(map[Shortfall]int64)
			}
			tally.Reasons[reason] = count
		}
	}
	return tally
}

// Outcome is how a flow written with the bypass ended up, counted once per
// flow and only for the flows watched for it.
type Outcome int

const (
	OutcomeUnopened Outcome = iota
	OutcomeAnswered
	OutcomeSilent
	OutcomeReset
	OutcomeFrozen
	OutcomeInjected
	outcomes
)

// Stage is what became of the flows one path wrote with one set: decided for
// the bypass, the handshake treated, and how the far end answered.
type Stage struct {
	counts  Counts
	decided atomic.Int64
	ended   [outcomes]atomic.Int64
}

// Decide counts one flow sent past the tunnel with the bypass. Safe on nil, as
// every method here.
func (s *Stage) Decide() {
	if s != nil {
		s.decided.Add(1)
	}
}

func (s *Stage) End(outcome Outcome) {
	if s != nil && outcome >= 0 && outcome < outcomes {
		s.ended[outcome].Add(1)
	}
}

// Counts is what a connection of this stage counts its handshakes on.
func (s *Stage) Counts() *Counts {
	if s == nil {
		return nil
	}
	return &s.counts
}

const (
	// How many stages a session keeps, past it a new set is counted as [stageOther].
	stagesLimit = 64

	// What a path or mark that is not a plain label is filed under, as anything else could be a name.
	stageOther = "other"

	labelLimit = 32
)

// Stages is the ledger of a session's [Stage]s by path and the mark of the
// set, and the session's own [Counts] they add up to.
type Stages struct {
	mutex  sync.Mutex
	stages map[stageKey]*Stage
	total  Counts
}

type stageKey struct{ path, mark string }

// For answers the stage of [path] and [mark], made the first time it is asked.
func (s *Stages) For(path, mark string) *Stage {
	key := stageKey{label(path), label(mark)}
	s.mutex.Lock()
	defer s.mutex.Unlock()
	if stage, held := s.stages[key]; held {
		return stage
	}
	if len(s.stages) >= stagesLimit {
		key.mark = stageOther
		if stage, held := s.stages[key]; held {
			return stage
		}
	}
	if s.stages == nil {
		s.stages = make(map[stageKey]*Stage)
	}
	stage := &Stage{}
	stage.counts.within = &s.total
	s.stages[key] = stage
	return stage
}

// Total is every handshake the session treated, whichever stage it was on.
func (s *Stages) Total() Tally { return s.total.Read() }

// label keeps lower-case letters and digits only.
func label(word string) string {
	if word == "" || len(word) > labelLimit {
		return stageOther
	}
	for _, char := range []byte(word) {
		if (char < 'a' || char > 'z') && (char < '0' || char > '9') {
			return stageOther
		}
	}
	return word
}

// StageReport is one [Stage] read once, as it travels into a diagnostics
// snapshot: counts by path and set, never a name, an address or a flow.
type StageReport struct {
	Path     string              `json:"path"`
	Mark     string              `json:"mark"`
	Decided  int64               `json:"decided,omitempty"`
	Unopened int64               `json:"unopened,omitempty"`
	Treated  int64               `json:"treated,omitempty"`
	Short    map[Shortfall]int64 `json:"short,omitempty"`
	Answered int64               `json:"answered,omitempty"`
	Silent   int64               `json:"silent,omitempty"`
	Reset    int64               `json:"reset,omitempty"`
	Frozen   int64               `json:"frozen,omitempty"`
	Injected int64               `json:"injected,omitempty"`
}

// Report reads every stage, ordered by path and mark.
func (s *Stages) Report() []StageReport {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	report := make([]StageReport, 0, len(s.stages))
	for key, stage := range s.stages {
		tally := stage.counts.Read()
		report = append(report, StageReport{
			Path:     key.path,
			Mark:     key.mark,
			Decided:  stage.decided.Load(),
			Unopened: stage.ended[OutcomeUnopened].Load(),
			Treated:  tally.Treated,
			Short:    tally.Reasons,
			Answered: stage.ended[OutcomeAnswered].Load(),
			Silent:   stage.ended[OutcomeSilent].Load(),
			Reset:    stage.ended[OutcomeReset].Load(),
			Frozen:   stage.ended[OutcomeFrozen].Load(),
			Injected: stage.ended[OutcomeInjected].Load(),
		})
	}
	slices.SortFunc(report, compareStages)
	return report
}

func compareStages(one, other StageReport) int {
	return cmp.Or(cmp.Compare(one.Path, other.Path), cmp.Compare(one.Mark, other.Mark))
}

// MergeStageReports adds up the reports of several ledgers by path and mark.
func MergeStageReports(reports ...[]StageReport) []StageReport {
	var merged []StageReport
	for _, report := range reports {
		for _, stage := range report {
			index, found := slices.BinarySearchFunc(merged, stage, compareStages)
			if !found {
				stage.Short = maps.Clone(stage.Short)
				merged = slices.Insert(merged, index, stage)
				continue
			}
			into := &merged[index]
			into.Decided += stage.Decided
			into.Unopened += stage.Unopened
			into.Treated += stage.Treated
			into.Answered += stage.Answered
			into.Silent += stage.Silent
			into.Reset += stage.Reset
			into.Frozen += stage.Frozen
			into.Injected += stage.Injected
			for reason, count := range stage.Short {
				if into.Short == nil {
					into.Short = make(map[Shortfall]int64)
				}
				into.Short[reason] += count
			}
		}
	}
	return merged
}
