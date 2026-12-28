package wgextras

import (
	"testing"
	"time"
)

func coverPlan() CoverPlan {
	return CoverPlan{
		Mode:      CoverSteady,
		MinSize:   128,
		MaxSize:   1024,
		MinPeriod: 150 * time.Millisecond,
		MaxPeriod: 850 * time.Millisecond,
		QuietFor:  2 * time.Second,
	}
}

// A coverer that always draws the bottom of any band: the smallest packet and
// the shortest wait its plan allows. The tests about the draw itself replace
// this.
func steadyCoverer(plan CoverPlan) *Coverer {
	coverer := NewCoverer()
	coverer.random = func(int) int { return 0 }
	coverer.SetPlan(plan)
	return coverer
}

func TestCoverPlanRefusesWhatCannotBeSent(t *testing.T) {
	valid := coverPlan()
	if !valid.Valid() {
		t.Fatal("a whole profile is not valid")
	}

	off := valid
	off.Mode = CoverOff
	if off.Valid() {
		t.Fatal("a session nobody asked cover for has a valid plan")
	}

	inverted := valid
	inverted.MinSize, inverted.MaxSize = inverted.MaxSize, inverted.MinSize
	if inverted.Valid() {
		t.Fatal("a band whose floor is above its ceiling is valid")
	}

	tiny := valid
	tiny.MinSize = MinCoverSize - 1
	if tiny.Valid() {
		t.Fatal("a packet with no room for an echo request is valid")
	}

	huge := valid
	huge.MaxSize = MaxCoverSize + 1
	if huge.Valid() {
		t.Fatal("a packet above the floor of every tunnel is valid")
	}

	fast := valid
	fast.MinPeriod = MinCoverPeriod - time.Millisecond
	if fast.Valid() {
		t.Fatal("a cadence below the floor is valid")
	}

	slow := valid
	slow.MaxPeriod = MaxCoverPeriod + time.Millisecond
	if slow.Valid() {
		t.Fatal("a cadence above the ceiling is valid")
	}
}

// Silence is only read in quiet mode, so a steady profile carrying nonsense in
// that field is still a profile.
func TestCoverPlanReadsSilenceOnlyWhereItMeansSomething(t *testing.T) {
	steady := coverPlan()
	steady.QuietFor = 0
	if !steady.Valid() {
		t.Fatal("a steady profile was refused over a field it does not read")
	}

	quiet := coverPlan()
	quiet.Mode = CoverQuiet
	quiet.QuietFor = MaxCoverQuiet + time.Second
	if quiet.Valid() {
		t.Fatal("a silence longer than the ceiling is valid")
	}
}

func TestCoverSizeAndPeriodStayInsideTheBand(t *testing.T) {
	plan := coverPlan()
	coverer := NewCoverer()
	coverer.SetPlan(plan)

	at := time.Unix(1_800_000_000, 0)
	for sent := 0; sent < 500; sent++ {
		size, wait := coverer.Due(CoverReading{At: at, Real: 0})
		if size == 0 {
			t.Fatalf("nothing was due at the moment the cadence named (%d packets in)", sent)
		}
		if size < plan.MinSize || size > plan.MaxSize {
			t.Fatalf("a %d-byte packet is outside %d..%d", size, plan.MinSize, plan.MaxSize)
		}
		if wait < plan.MinPeriod || wait > plan.MaxPeriod {
			t.Fatalf("a wait of %s is outside %s..%s", wait, plan.MinPeriod, plan.MaxPeriod)
		}
		at = at.Add(wait)
	}
}

// A band of one is allowed and draws itself: it is the shape of cover that
// hides the least, not one the generator has to refuse.
func TestCoverDrawsAFixedBandWithoutRandomness(t *testing.T) {
	plan := coverPlan()
	plan.MinSize, plan.MaxSize = 512, 512
	plan.MinPeriod, plan.MaxPeriod = time.Second, time.Second

	coverer := NewCoverer()
	coverer.SetPlan(plan)

	at := time.Unix(1_800_000_000, 0)
	size, wait := coverer.Due(CoverReading{At: at})
	if size != 512 || wait != time.Second {
		t.Fatalf("a fixed band drew %d bytes after %s, want 512 after 1s", size, wait)
	}
}

// The draw reaches both ends of a band: a coverer that settled on one end would pass for being inside it.
func TestCoverDrawsFromTheWholeBand(t *testing.T) {
	plan := coverPlan()
	at := time.Unix(1_800_000_000, 0)
	for name, test := range map[string]struct {
		random func(int) int
		size   int
		period time.Duration
	}{
		"the bottom": {func(int) int { return 0 }, plan.MinSize, plan.MinPeriod},
		"the top":    {func(span int) int { return span - 1 }, plan.MaxSize, plan.MaxPeriod},
	} {
		coverer := NewCoverer()
		coverer.random = test.random
		coverer.SetPlan(plan)

		size, wait := coverer.Due(CoverReading{At: at})

		if size != test.size || wait != test.period {
			t.Errorf("%s of the band drew %d bytes after %s, want %d after %s", name, size, wait, test.size, test.period)
		}
	}
}

func TestCoverSendsNothingBeforeTheCadenceHasPassed(t *testing.T) {
	plan := coverPlan()
	coverer := steadyCoverer(plan)

	at := time.Unix(1_800_000_000, 0)
	if size, _ := coverer.Due(CoverReading{At: at}); size == 0 {
		t.Fatal("the first packet waited for a cadence that had not started")
	}
	if size, wait := coverer.Due(CoverReading{At: at}); size != 0 || wait != plan.MinPeriod {
		t.Fatalf("a second packet went out at once (size %d, wait %s)", size, wait)
	}
	if size, _ := coverer.Due(CoverReading{At: at.Add(plan.MinPeriod)}); size == 0 {
		t.Fatal("the cadence passed and nothing was due")
	}
}

func TestCoverQuietSaysNothingUnderLoad(t *testing.T) {
	plan := coverPlan()
	plan.Mode = CoverQuiet
	coverer := steadyCoverer(plan)

	at := time.Unix(1_800_000_000, 0)
	var real uint64
	for tick := 0; tick < 20; tick++ {
		real += 4096
		at = at.Add(500 * time.Millisecond)
		if size, _ := coverer.Due(CoverReading{At: at, Real: real}); size != 0 {
			t.Fatalf("cover went out while the session was carrying traffic (tick %d)", tick)
		}
	}

	// Nothing goes out until the silence is as long as the profile asks for.
	at = at.Add(plan.QuietFor - time.Millisecond)
	if size, wait := coverer.Due(CoverReading{At: at, Real: real}); size != 0 || wait != time.Millisecond {
		t.Fatalf("cover went out a millisecond early (size %d, wait %s)", size, wait)
	}
	at = at.Add(time.Millisecond)
	if size, _ := coverer.Due(CoverReading{At: at, Real: real}); size == 0 {
		t.Fatal("the silence lasted long enough and no cover went out")
	}
}

// The first reading of a session is not traffic. Reading it as a burst would
// have quiet mode wait out a silence that had already been going on.
func TestCoverQuietDoesNotTakeTheFirstReadingForTraffic(t *testing.T) {
	plan := coverPlan()
	plan.Mode = CoverQuiet
	coverer := steadyCoverer(plan)

	at := time.Unix(1_800_000_000, 0)
	if size, wait := coverer.Due(CoverReading{At: at, Real: 900_000}); size != 0 || wait != plan.QuietFor {
		t.Fatalf("the first reading was not the start of silence (size %d, wait %s)", size, wait)
	}
	if size, _ := coverer.Due(CoverReading{At: at.Add(plan.QuietFor), Real: 900_000}); size == 0 {
		t.Fatal("a session that never spoke never got cover")
	}
}

// Steady mode is the one that does not care what else is happening.
func TestCoverSteadyKeepsSendingUnderLoad(t *testing.T) {
	coverer := steadyCoverer(coverPlan())

	at := time.Unix(1_800_000_000, 0)
	var real uint64
	for tick := 0; tick < 5; tick++ {
		real += 65536
		size, wait := coverer.Due(CoverReading{At: at, Real: real})
		if size == 0 {
			t.Fatalf("a steady profile went quiet under load (tick %d)", tick)
		}
		at = at.Add(wait)
	}
}

func TestCoverStopsWhenThePlanIsTakenAway(t *testing.T) {
	coverer := steadyCoverer(coverPlan())

	at := time.Unix(1_800_000_000, 0)
	if size, _ := coverer.Due(CoverReading{At: at}); size == 0 {
		t.Fatal("nothing went out under a valid plan")
	}

	coverer.SetPlan(CoverPlan{})
	size, wait := coverer.Due(CoverReading{At: at.Add(time.Hour)})
	if size != 0 {
		t.Fatal("cover outlived the plan that asked for it")
	}
	if wait != coverIdleWait {
		t.Fatalf("a stopped generator sleeps %s, want %s", wait, coverIdleWait)
	}
}

// A plan arriving mid-session starts its own cadence rather than inheriting
// the moment the one before it had drawn.
func TestCoverRestartsTheCadenceWithANewPlan(t *testing.T) {
	coverer := steadyCoverer(coverPlan())

	at := time.Unix(1_800_000_000, 0)
	coverer.Due(CoverReading{At: at})

	slower := coverPlan()
	slower.MinPeriod, slower.MaxPeriod = 5*time.Second, 5*time.Second
	coverer.SetPlan(slower)
	if size, _ := coverer.Due(CoverReading{At: at}); size == 0 {
		t.Fatal("a new plan waited out the cadence of the one it replaced")
	}
}

func TestCoverCapsTheBandToThePath(t *testing.T) {
	plan := coverPlan().Capped(600)
	if plan.MaxSize != 600 || plan.MinSize != 128 {
		t.Fatalf("a path of 600 gave the band %d..%d", plan.MinSize, plan.MaxSize)
	}

	// A path narrower than the floor collapses the band onto the ceiling.
	narrow := coverPlan().Capped(100)
	if narrow.MinSize != 100 || narrow.MaxSize != 100 {
		t.Fatalf("a path of 100 gave the band %d..%d", narrow.MinSize, narrow.MaxSize)
	}
	if !narrow.Valid() {
		t.Fatal("a band capped onto the path is not sendable")
	}

	// A path nobody measured, and one wider than the band, leave it alone.
	for _, path := range []int{0, MaxCoverSize + 500} {
		if capped := coverPlan().Capped(path); capped != coverPlan() {
			t.Fatalf("a path of %d changed the band", path)
		}
	}
}

func TestCoverModeSurvivesTheWire(t *testing.T) {
	for _, mode := range []CoverMode{CoverOff, CoverQuiet, CoverSteady} {
		if read := CoverModeNamed(mode.String()); read != mode {
			t.Fatalf("%s came back as %s", mode, read)
		}
	}
	if CoverModeNamed("Steady") != CoverOff {
		t.Fatal("a mode nobody spells is not off")
	}
}

func TestACoverPlanIsReadInBytesAndMilliseconds(t *testing.T) {
	plan := CoverPlanOf("quiet", 128, 1024, 150, 850, 2000)
	want := CoverPlan{
		Mode: CoverQuiet, MinSize: 128, MaxSize: 1024,
		MinPeriod: 150 * time.Millisecond, MaxPeriod: 850 * time.Millisecond, QuietFor: 2 * time.Second,
	}
	if plan != want {
		t.Fatalf("plan = %+v, want %+v", plan, want)
	}
}
