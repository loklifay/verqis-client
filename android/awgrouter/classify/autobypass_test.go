package classify

import (
	"net/netip"
	"strconv"
	"strings"
	"testing"
	"time"

	"verqis-awg-router/router"
)

// learning is a classifier of a session with no tunnel: the default is past it,
// and the names it learns are written with the bypass from then on.
func learning(t *testing.T, seed []AutoName) *Classifier {
	t.Helper()
	document := `{"default":"bypass","rules":[{"kind":"zone","value":"example.com","direction":"bypass"}]}`
	return NewClassifier(parsed(t, document), nil, NewAutoList(seed, nil, 1), nil)
}

var noon = time.Date(2026, 9, 6, 12, 0, 0, 0, time.UTC)

// seeds is a list as it arrives from a previous session, every name on the
// first rung of the climb.
func seeds(names ...string) []AutoName {
	seed := make([]AutoName, 0, len(names))
	for _, name := range names {
		seed = append(seed, AutoName{Name: name, Path: PathTCP4})
	}
	return seed
}

// held answers the half of [AutoList.Rung] most of these tests ask about.
func held(list *AutoList, name string) bool {
	_, learned := list.Rung(name, PathTCP4)
	return learned
}

// fail is the two dead flows inside one window that move a name along.
func fail(list *AutoList, name string, at time.Time) bool {
	list.Note(name, PathTCP4, 0, at, list.Epoch())
	return list.Note(name, PathTCP4, 0, at.Add(time.Second), list.Epoch())
}

func TestANameIsLearnedOnTheSecondUnansweredFlow(t *testing.T) {
	list := NewAutoList(nil, nil, 1)

	if learned := list.Note("blocked.example", PathTCP4, 0, noon, list.Epoch()); learned {
		t.Error("one dead flow put the name on the list")
	}
	if held(list, "blocked.example") {
		t.Error("the name is written with the bypass after one dead flow")
	}

	if learned := list.Note("blocked.example", PathTCP4, 0, noon.Add(time.Second), list.Epoch()); !learned {
		t.Error("the second dead flow did not put the name on the list")
	}
	if !held(list, "blocked.example") {
		t.Error("the name is not written with the bypass after two dead flows")
	}
	// Reported once, or the client's list is rewritten on every later flow.
	if learned := list.Note("blocked.example", PathTCP4, 0, noon.Add(2*time.Second), list.Epoch()); learned {
		t.Error("a name already on the list was reported as newly learned")
	}
}

func TestFailuresOlderThanTheWindowDoNotAddUp(t *testing.T) {
	list := NewAutoList(nil, nil, 1)

	list.Note("slow.example", PathTCP4, 0, noon, list.Epoch())
	list.Note("slow.example", PathTCP4, 0, noon.Add(2*time.Minute), list.Epoch())

	if held(list, "slow.example") {
		t.Error("two failures two minutes apart were counted together")
	}

	// The second failure started a window of its own, so the next one lands inside it.
	list.Note("slow.example", PathTCP4, 0, noon.Add(2*time.Minute+time.Second), list.Epoch())
	if !held(list, "slow.example") {
		t.Error("two failures inside one window did not put the name on the list")
	}
}

func TestASeededNameIsWrittenFromTheFirstFlow(t *testing.T) {
	classifier := learning(t, seeds("learned.example"))

	direction := classifier.ForName("learned.example", to(netip.MustParseAddr("198.51.100.7")))
	if direction != router.DirectionDirectDPI {
		t.Errorf("a name learned by an earlier session goes %s", direction)
	}
}

func TestWhatIsLearnedOnlyEverUpgradesAPlainDirectFlow(t *testing.T) {
	document := `{"default":"tunnel","rules":[` +
		`{"kind":"domain","value":"past.example","direction":"bypass"},` +
		`{"kind":"domain","value":"written.example","direction":"bypassDpi"},` +
		`{"kind":"domain","value":"inside.example","direction":"tunnel"}]}`
	seed := seeds("past.example", "written.example", "inside.example", "unnamed.example")
	classifier := NewClassifier(parsed(t, document), nil, NewAutoList(seed, nil, 1), nil)

	for name, expected := range map[string]router.Direction{
		"past.example":    router.DirectionDirectDPI,
		"written.example": router.DirectionDirectDPI,
		"inside.example":  router.DirectionTunnel,
		"unnamed.example": router.DirectionTunnel,
	} {
		if direction := classifier.ForName(name, to(netip.MustParseAddr("198.51.100.7"))); direction != expected {
			t.Errorf("%s goes %s, wanted %s", name, direction, expected)
		}
	}
}

func TestASessionWithNoListLearnsNothing(t *testing.T) {
	var list *AutoList

	if learned := list.Note("blocked.example", PathTCP4, 0, noon, list.Epoch()); learned {
		t.Error("a session that does not learn reported a name")
	}
	if held(list, "blocked.example") || list.Names() != "" {
		t.Error("a session that does not learn holds a name")
	}
	list.Forget()

	classifier := NewClassifier(parsed(t, `{"default":"bypass"}`), nil, nil, nil)
	classifier.NoteUnreachable("blocked.example", to(anywhere), classifier.Epoch())
	if classifier.AutoNames() != "" {
		t.Errorf("a session that does not learn reports %q", classifier.AutoNames())
	}
}

func TestTheNamesTravelOnePerLineInTheOrderTheyWereLearned(t *testing.T) {
	list := NewAutoList(seeds("first.example"), nil, 1)
	for _, name := range []string{"second.example", "third.example"} {
		list.Note(name, PathTCP4, 0, noon, list.Epoch())
		list.Note(name, PathTCP4, 0, noon, list.Epoch())
	}

	if names := list.Names(); names != "first.example\t0\t\t\t\t4t\thint\n"+
		"second.example\t0\t\t\t\t4t\tsilence\nthird.example\t0\t\t\t\t4t\tsilence" {
		t.Errorf("the list travels as %q", names)
	}
}

func TestNamesAreLearnedAfterCanonicalisation(t *testing.T) {
	list := NewAutoList(seeds("Seeded.Example."), nil, 1)

	if !held(list, "seeded.example") {
		t.Error("a seeded name is not found in the case the wire carries it")
	}

	list.Note("Blocked.Example", PathTCP4, 0, noon, list.Epoch())
	list.Note("blocked.example.", PathTCP4, 0, noon, list.Epoch())
	if !held(list, "BLOCKED.example") {
		t.Error("two spellings of one name were counted apart")
	}
}

func TestForgettingEmptiesTheListAndWhatWasCounting(t *testing.T) {
	list := NewAutoList(seeds("learned.example"), nil, 1)
	list.Note("counting.example", PathTCP4, 0, noon, list.Epoch())

	list.Forget()

	if held(list, "learned.example") || list.Names() != "" {
		t.Error("a forgotten list still holds a name")
	}
	// The half-counted name went with it.
	if learned := list.Note("counting.example", PathTCP4, 0, noon.Add(time.Second), list.Epoch()); learned {
		t.Error("a count that survived the clearing put a name back at once")
	}
}

func TestANetworkChangeForgetsWhatWasCountingButNotWhatWasLearned(t *testing.T) {
	list := NewAutoList(seeds("learned.example"), nil, 1)
	list.Note("counting.example", PathTCP4, 0, noon, list.Epoch())

	list.NetworkChanged()

	if !held(list, "learned.example") {
		t.Error("a network change forgot a learned name")
	}
	if learned := list.Note("counting.example", PathTCP4, 0, noon.Add(time.Second), list.Epoch()); learned {
		t.Error("a failure on the old network was counted with one on the new")
	}
	if learned := list.Note("counting.example", PathTCP4, 0, noon.Add(2*time.Second), list.Epoch()); !learned {
		t.Error("two failures on the new network did not put the name on the list")
	}
}

func TestTheListStopsGrowingAtItsBound(t *testing.T) {
	seed := make([]AutoName, 0, autoLimit+8)
	for index := range autoLimit + 8 {
		seed = append(seed, AutoName{Name: "name" + strconv.Itoa(index) + ".example", Path: PathTCP4})
	}
	list := NewAutoList(seed, nil, 1)

	if lines := strings.Count(list.Names(), "\n") + 1; lines != autoLimit {
		t.Errorf("the list holds %d names, wanted %d", lines, autoLimit)
	}
	if !held(list, "name0.example") {
		t.Error("the first name learned was thrown out to make room")
	}
}

func TestTheCountsStopGrowingAtTheirBound(t *testing.T) {
	list := NewAutoList(nil, nil, 1)
	list.Note("counting.example", PathTCP4, 0, noon, list.Epoch())
	for index := range autoPendingLimit + 100 {
		list.Note("flood"+strconv.Itoa(index)+".example", PathTCP4, 0, noon, list.Epoch())
	}

	if len(list.pending) != autoPendingLimit {
		t.Errorf("%d names are counting, wanted %d", len(list.pending), autoPendingLimit)
	}
	if learned := list.Note("counting.example", PathTCP4, 0, noon.Add(time.Second), list.Epoch()); !learned {
		t.Error("a full map kept a name already counting off the list")
	}

	later := noon.Add(autoWindow + time.Second)
	list.Note("late.example", PathTCP4, 0, later, list.Epoch())
	if learned := list.Note("late.example", PathTCP4, 0, later.Add(time.Second), list.Epoch()); !learned {
		t.Error("a new name was kept out after the old counts ran out")
	}
}

func TestANameClimbsToTheNextSetWhenTheOneItHasAnswersNothing(t *testing.T) {
	list := NewAutoList(nil, nil, 3)

	if !fail(list, "blocked.example", noon) {
		t.Fatal("two dead flows did not put the name on the list")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 0 {
		t.Errorf("a name just learned starts on rung %d", rung)
	}

	for wanted := 1; wanted < 3; wanted++ {
		if !fail(list, "blocked.example", noon.Add(time.Duration(wanted)*time.Minute)) {
			t.Fatalf("the name did not move up to set %d", wanted)
		}
		if rung, _ := list.Rung("blocked.example", PathTCP4); rung != wanted {
			t.Errorf("the name is on rung %d, wanted %d", rung, wanted)
		}
	}

	// The climb stops at the top.
	if fail(list, "blocked.example", noon.Add(time.Hour)) {
		t.Error("a name at the top of the climb was reported as moved")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 2 {
		t.Errorf("the name climbed past the last set, to %d", rung)
	}
}

func TestASingleSetLeavesALearnedNameWhereItWasPut(t *testing.T) {
	list := NewAutoList(nil, nil, 1)

	if !fail(list, "blocked.example", noon) {
		t.Fatal("two dead flows did not put the name on the list")
	}
	if fail(list, "blocked.example", noon.Add(time.Minute)) {
		t.Error("a name was moved in a session with one set")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 0 {
		t.Errorf("the name ended on rung %d", rung)
	}
}

func TestTheRungSurvivesTheSession(t *testing.T) {
	list := NewAutoList([]AutoName{{Name: "blocked.example", Rung: 2, Path: PathTCP4}}, nil, 4)

	if rung, learned := list.Rung("blocked.example", PathTCP4); !learned || rung != 2 {
		t.Errorf("a name came back on rung %d", rung)
	}
	if names := list.Names(); names != "blocked.example\t2\t\t\t\t4t\thint" {
		t.Errorf("the list travels as %q", names)
	}
}

func TestARungPastTheEndOfTheClimbIsTheLastSet(t *testing.T) {
	list := NewAutoList([]AutoName{{Name: "blocked.example", Rung: 9, Path: PathTCP4}}, nil, 3)

	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 2 {
		t.Errorf("the name came back on rung %d, wanted the last one", rung)
	}
}

func TestTheClimbDecidesHowALearnedNameIsWritten(t *testing.T) {
	document := `{"default":"bypass",` +
		`"dpi":{"tls":{"split":["1"]}},` +
		`"dpiClimb":[{"tls":{"split":["2"]}},{"tls":{"split":["3"]}}]}`
	rules := parsed(t, document)
	list := NewAutoList([]AutoName{{Name: "climbed.example", Rung: 1, Path: PathTCP4}}, nil, len(rules.Climb))
	classifier := NewClassifier(rules, nil, list, nil)

	if written := classifier.StrategyFor("climbed.example", to(anywhere), router.ProtocolTCP); written.TLS.Split[0].String() != "3" {
		t.Errorf("a name on the second rung is written with %v", written.TLS.Split)
	}
	if written := classifier.StrategyFor("nobody.example", to(anywhere), router.ProtocolTCP); written.TLS.Split[0].String() != "1" {
		t.Errorf("a name nobody learned is written with %v", written.TLS.Split)
	}
}

func TestWithoutAClimbEveryNameIsWrittenWithTheOneSet(t *testing.T) {
	rules := parsed(t, `{"default":"bypass","dpi":{"tls":{"split":["1"]}}}`)
	list := NewAutoList([]AutoName{{Name: "climbed.example", Rung: 3, Path: PathTCP4}}, nil, 0)
	classifier := NewClassifier(rules, nil, list, nil)

	if written := classifier.StrategyFor("climbed.example", to(anywhere), router.ProtocolTCP); written.TLS.Split[0].String() != "1" {
		t.Errorf("the name is written with %v", written.TLS.Split)
	}
}

// everything is a session with no tunnel that writes every flow with the
// bypass by default, one name kept by a rule of its own and a climb of two.
func everything(t *testing.T) *Classifier {
	t.Helper()
	document := `{"default":"bypassDpi",` +
		`"rules":[{"kind":"zone","value":"promised.example","direction":"bypassDpi"}],` +
		`"dpi":{"tls":{"split":["1"]}},` +
		`"dpiClimb":[{"tls":{"split":["2"]}},{"tls":{"split":["3"]}}]}`
	rules := parsed(t, document)
	return NewClassifier(rules, nil, NewAutoList(nil, nil, len(rules.Climb)), nil)
}

var anywhere = netip.MustParseAddr("198.51.100.7")

func TestANameTheDefaultBypassBrokeIsTriedPlainBeforeItClimbs(t *testing.T) {
	classifier := everything(t)
	const name = "old.example"

	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	if direction := classifier.DirectionFor(name, to(anywhere), router.ProtocolTCP); direction != router.DirectionDirect {
		t.Fatalf("a name silent with the default bypass goes %v, want plain", direction)
	}

	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	if direction := classifier.DirectionFor(name, to(anywhere), router.ProtocolTCP); direction != router.DirectionDirectDPI {
		t.Fatalf("a name silent plain as well goes %v", direction)
	}
	if written := classifier.StrategyFor(name, to(anywhere), router.ProtocolTCP); written.TLS.Split[0].String() != "2" {
		t.Errorf("it is written with %v, want the first set of the climb", written.TLS.Split)
	}
}

func TestANameARuleWritesWithTheBypassIsNeverTriedPlain(t *testing.T) {
	classifier := everything(t)
	const name = "promised.example"

	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())

	if direction := classifier.DirectionFor(name, to(anywhere), router.ProtocolTCP); direction != router.DirectionDirectDPI {
		t.Errorf("a name a rule promised goes %v", direction)
	}
}

func TestARuleHeldToAPortKeepsItsFlowsFromBeingTriedPlain(t *testing.T) {
	document := `{"default":"bypassDpi",` +
		`"rules":[{"kind":"domain","value":"promised.example","direction":"bypassDpi","network":"tcp","ports":"443","profile":"own"}],` +
		`"dpi":{"tls":{"split":["1"]}},` +
		`"dpiStrategies":{"own":{"tls":{"split":["4"]}}},` +
		`"dpiClimb":[{"tls":{"split":["2"]}},{"tls":{"split":["3"]}}]}`
	const name = "promised.example"
	ruled, other := to(anywhere), netip.AddrPortFrom(anywhere, 8443)

	for _, test := range []struct {
		target    netip.AddrPort
		direction router.Direction
		rung      int
	}{
		{ruled, router.DirectionDirectDPI, 0},
		{other, router.DirectionDirect, PlainRung},
	} {
		rules := parsed(t, document)
		raced := NewClassifier(rules, nil, NewAutoList(nil, nil, len(rules.Climb)), nil)
		raced.NoteUnreachable(name, test.target, raced.Epoch())
		attempt, offered := raced.Alternative(name, test.target)
		if !offered || attempt.Direction != test.direction {
			t.Errorf("port %d: the other way is %v (offered %v), want %v", test.target.Port(), attempt.Direction, offered, test.direction)
		}
		raced.Raced(attempt, RaceAlternative)

		silent := NewClassifier(rules, nil, NewAutoList(nil, nil, len(rules.Climb)), nil)
		silent.NoteUnreachable(name, test.target, silent.Epoch())
		silent.NoteUnreachable(name, test.target, silent.Epoch())

		for way, subject := range map[string]*Classifier{"a race": raced, "silence": silent} {
			if rung, learned := subject.auto.Rung(name, PathTCP4); !learned || rung != test.rung {
				t.Errorf("port %d: %s put the name on rung %d (%v), want %d", test.target.Port(), way, rung, learned, test.rung)
			}
			if got := subject.DirectionFor(name, ruled, router.ProtocolTCP); got != router.DirectionDirectDPI {
				t.Errorf("port %d: after %s the ruled flow goes %v", test.target.Port(), way, got)
			}
		}
		if test.rung == PlainRung {
			if written := silent.StrategyFor(name, ruled, router.ProtocolTCP); written.TLS.Split[0].String() != "4" {
				t.Errorf("the ruled flow is written with %v, want the set of its rule", written.TLS.Split)
			}
		}
	}
}

func TestAnAddressARuleWritesWithTheBypassIsNeverTriedPlain(t *testing.T) {
	countries := geoTable(t, map[string][]string{"ru": {"203.0.113.0/24"}})
	document := `{"default":"bypassDpi","geoipPath":` + strconv.Quote(countries) + `,` +
		`"rules":[{"kind":"ip","value":"198.51.100.0/24","direction":"bypassDpi"},` +
		`{"kind":"geoip","value":"ru","direction":"bypassDpi"}],` +
		`"dpi":{"tls":{"split":["1"]}},` +
		`"dpiClimb":[{"tls":{"split":["2"]}},{"tls":{"split":["3"]}}]}`
	rules := parsed(t, document)

	for _, test := range []struct {
		about   string
		address string
		want    router.Direction
	}{
		{"an address rule", "198.51.100.7", router.DirectionDirectDPI},
		{"a country rule", "203.0.113.7", router.DirectionDirect},
		{"no rule", "192.0.2.7", router.DirectionDirect},
	} {
		target := to(netip.MustParseAddr(test.address))
		for _, name := range []string{"", "old.example"} {
			learnAs := name
			if name == "" {
				learnAs = AddressKey(target.Addr())
			}
			classifier := NewClassifier(rules, nil, NewAutoList(nil, nil, len(rules.Climb)), nil)
			classifier.NoteUnreachable(learnAs, target, classifier.Epoch())
			if attempt, offered := classifier.Alternative(learnAs, target); !offered || attempt.Direction != test.want {
				t.Errorf("%s, named %q: the other way is %v (offered %v), want %v", test.about, name, attempt.Direction, offered, test.want)
			}
			classifier.NoteUnreachable(learnAs, target, classifier.Epoch())

			if got := classifier.DirectionFor(name, target, router.ProtocolTCP); got != test.want {
				t.Errorf("%s, named %q: after two silent flows it goes %v, want %v", test.about, name, got, test.want)
			}
		}
	}
}

func TestAPlainNameSurvivesTheSession(t *testing.T) {
	document := `{"default":"bypassDpi","dpi":{"tls":{"split":["1"]}}}`
	list := NewAutoList([]AutoName{{Name: "old.example", Rung: PlainRung, Path: PathTCP4}}, nil, 0)
	classifier := NewClassifier(parsed(t, document), nil, list, nil)

	if direction := classifier.DirectionFor("old.example", to(anywhere), router.ProtocolTCP); direction != router.DirectionDirect {
		t.Errorf("a seeded plain name goes %v", direction)
	}
	if names := list.Names(); names != "old.example\t-1\t\t\t\t4t\thint" {
		t.Errorf("the list travels as %q", names)
	}
}

func TestTheAlternativeIsTheNextWayForANameInDoubt(t *testing.T) {
	classifier := everything(t)
	const name = "old.example"

	if _, doubted := classifier.Alternative(name, to(anywhere)); doubted {
		t.Fatal("a name that never failed is raced")
	}
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	attempt, doubted := classifier.Alternative(name, to(anywhere))
	if !doubted || attempt.Direction != router.DirectionDirect {
		t.Fatalf("the alternative is %v (doubted %v), want plain", attempt.Direction, doubted)
	}

	classifier.Raced(attempt, RaceAlternative)
	if got := classifier.DirectionFor(name, to(anywhere), router.ProtocolTCP); got != router.DirectionDirect {
		t.Errorf("the name that answered plain goes %v", got)
	}
}

func TestTheStatedWayAnsweringClearsTheDoubt(t *testing.T) {
	classifier := everything(t)
	const name = "fine.example"

	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	attempt, _ := classifier.Alternative(name, to(anywhere))
	classifier.Raced(attempt, RaceStated)
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())

	if direction := classifier.DirectionFor(name, to(anywhere), router.ProtocolTCP); direction != router.DirectionDirectDPI {
		t.Errorf("one failure after a won race moved the name to %v", direction)
	}
}

func TestAFlowWithNoNameIsLearnedByItsAddress(t *testing.T) {
	classifier := learning(t, nil)
	key := AddressKey(anywhere)

	classifier.NoteUnreachable(key, to(anywhere), classifier.Epoch())
	classifier.NoteUnreachable(key, to(anywhere), classifier.Epoch())

	if direction := classifier.ForName("", to(anywhere)); direction != router.DirectionDirectDPI {
		t.Errorf("a nameless flow to a learned address goes %v", direction)
	}
	other := netip.MustParseAddr("198.51.100.8")
	if direction := classifier.ForName("", to(other)); direction != router.DirectionDirect {
		t.Errorf("a nameless flow to another address goes %v", direction)
	}
	if names := classifier.AutoNames(); names != "" {
		t.Errorf("the address travelled to the client as %q", names)
	}
}

func TestAfterANetworkChangeAFailingNameClimbsAgainFromItsStart(t *testing.T) {
	list := NewAutoList([]AutoName{{Name: "blocked.example", Rung: 2, Path: PathTCP4}}, nil, 3)

	list.NetworkChanged()

	if !fail(list, "blocked.example", noon) {
		t.Fatal("a name at the top failing on a new network stayed where it was")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 0 {
		t.Errorf("the climb started again on rung %d, want 0", rung)
	}
	if !fail(list, "blocked.example", noon.Add(time.Minute)) {
		t.Fatal("the name did not climb on from its start")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 1 {
		t.Errorf("the name is on rung %d after a second failure, want 1: the restart is owed once", rung)
	}
}

func TestANetworkSeenBeforeGivesItsRungsBack(t *testing.T) {
	list := NewAutoList([]AutoName{
		{Name: "blocked.example", Rung: 2, Path: PathTCP4},
		{Name: "other.example", Rung: 2, Path: PathTCP4},
	}, nil, 3)

	list.NetworkChanged()
	adopted := []AutoName{
		{Name: "Blocked.Example", Rung: 1, Path: PathTCP4, Source: SourceRace},
		{Name: "new.example", Rung: -1, Path: PathTCP4},
	}
	if !list.Adopt(adopted) {
		t.Fatal("adopting other rungs changed nothing")
	}
	// A name this network never saw stays a hint.
	if names := list.Names(); names != "blocked.example\t1\t\t\t\t4t\trace\n"+
		"other.example\t2\t\t\t\t4t\thint\nnew.example\t-1\t\t\t\t4t\tseed" {
		t.Errorf("the list travels as %q", names)
	}

	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 1 {
		t.Errorf("the adopted name is on rung %d, want 1", rung)
	}
	if rung, held := list.Rung("new.example", PathTCP4); !held || rung != PlainRung {
		t.Errorf("a name learned only on that network is %d (%v), want plain", rung, held)
	}
	if !fail(list, "blocked.example", noon) {
		t.Fatal("the adopted name failing did not move")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 2 {
		t.Errorf("the adopted name went to rung %d, want to climb on to 2", rung)
	}
	fail(list, "other.example", noon)
	if rung, _ := list.Rung("other.example", PathTCP4); rung != 0 {
		t.Errorf("a name the network never saw went to rung %d, want its start", rung)
	}
	if list.Adopt([]AutoName{{Name: "new.example", Rung: -1, Path: PathTCP4}}) {
		t.Error("adopting the rungs already held reported a change")
	}
}

func TestANameAnsweringAfterANetworkChangeKeepsItsRung(t *testing.T) {
	list := NewAutoList([]AutoName{{Name: "blocked.example", Rung: 2, Path: PathTCP4}}, nil, 3)

	list.NetworkChanged()

	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 2 {
		t.Errorf("a network change alone moved the name to rung %d", rung)
	}
	if next, moves := list.Next("blocked.example", PathTCP4, 0); !moves || next != 0 {
		t.Errorf("the way to race a doubted name is rung %d (%v), want its start", next, moves)
	}
}

func TestANameTheDefaultBypassWroteIsTriedPlainOnANewNetwork(t *testing.T) {
	classifier := everything(t)
	const name = "old.example"
	for range 6 {
		classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	}
	if rung, _ := classifier.auto.Rung(name, PathTCP4); rung != 1 {
		t.Fatalf("the name climbed to rung %d, want the top", rung)
	}

	classifier.NetworkChanged()
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())

	if direction := classifier.DirectionFor(name, to(anywhere), router.ProtocolTCP); direction != router.DirectionDirect {
		t.Errorf("a name silent at the top on a new network goes %v, want plain", direction)
	}
}

func TestARaceMovesANameOnlyFromTheRungItWasRunFrom(t *testing.T) {
	list := NewAutoList(seeds("blocked.example"), nil, 4)
	to, moves := list.Next("blocked.example", PathTCP4, 0)
	if !moves || to != 1 {
		t.Fatalf("the next rung is %d (%v)", to, moves)
	}

	if !list.Advance("blocked.example", PathTCP4, 0, to, list.Epoch()) {
		t.Fatal("the first race did not move the name")
	}
	if list.Advance("blocked.example", PathTCP4, 0, to, list.Epoch()) {
		t.Error("the second race from the same rung moved the name again")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 1 {
		t.Errorf("the name is on rung %d, want 1", rung)
	}
}

func TestANameIsRacedOneFlowAtATime(t *testing.T) {
	classifier := everything(t)
	const name = "old.example"
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())

	attempt, offered := classifier.Alternative(name, to(anywhere))
	if !offered {
		t.Fatal("a name in doubt was not raced")
	}
	if _, again := classifier.Alternative(name, to(anywhere)); again {
		t.Error("a second race of the name was offered while the first ran")
	}
	classifier.Raced(attempt, RaceUnanswered)
	if _, after := classifier.Alternative(name, to(anywhere)); !after {
		t.Error("the name was not raced again once the first race ended")
	}
}

func TestAnOutcomeFromBeforeANetworkChangeIsNotCounted(t *testing.T) {
	classifier := everything(t)
	const name = "old.example"
	before := classifier.Epoch()
	classifier.NoteUnreachable(name, to(anywhere), before)
	attempt, _ := classifier.Alternative(name, to(anywhere))

	classifier.NetworkChanged()
	classifier.NoteUnreachable(name, to(anywhere), before)
	classifier.NoteUnreachable(name, to(anywhere), before)
	classifier.Raced(attempt, RaceAlternative)

	if _, learned := classifier.auto.Rung(name, PathTCP4); learned {
		t.Error("flows of the network left behind taught the name")
	}
}

func TestTheListTakesNoOutcomeOfAStateThatIsGone(t *testing.T) {
	list := NewAutoList(nil, nil, 3)
	before := list.Epoch()
	list.NetworkChanged()
	list.Note("new.example", PathTCP4, 0, noon, list.Epoch())

	list.Note("old.example", PathTCP4, 0, noon, before)
	list.Note("old.example", PathTCP4, 0, noon.Add(time.Second), before)
	list.Settle("new.example", PathTCP4, before)
	list.Advance("raced.example", PathTCP4, 0, 0, before)
	list.NoteFrozen("frozen.example", PathTCP4, 0, noon, before)

	if held(list, "old.example") || held(list, "raced.example") {
		t.Error("an outcome of the network left behind moved a name")
	}
	if !list.Doubted("new.example", PathTCP4, noon.Add(time.Second)) {
		t.Error("an answer of the network left behind cleared a failure on this one")
	}
}

func TestANameThatServedAPageIsNoLongerInDoubt(t *testing.T) {
	classifier := everything(t)
	const name = "fine.example"
	classifier.NoteUnreachable(name, to(anywhere), classifier.Epoch())

	classifier.Answered(name, anywhere, classifier.Epoch())

	if classifier.Doubted(name, anywhere) {
		t.Error("a name that served a page is still in doubt")
	}
}

func TestOneForgottenNameLeavesTheRest(t *testing.T) {
	list := NewAutoList([]AutoName{{Name: "a.example", Rung: 1, Path: PathTCP4}, {Name: "b.example", Path: PathTCP4}}, nil, 3)
	before := list.Epoch()

	list.ForgetName("A.example")

	if held(list, "a.example") {
		t.Error("the forgotten name is still written with the bypass")
	}
	if rung, learned := list.Rung("b.example", PathTCP4); !learned || rung != 0 {
		t.Errorf("the other name went to %d (%v)", rung, learned)
	}
	if names := list.Names(); names != "b.example\t0\t\t\t\t4t\thint" {
		t.Errorf("the list travels as %q", names)
	}
	if list.Epoch() == before {
		t.Error("forgetting a name did not move the epoch")
	}
}

// One name over three paths: IPv6 is cut until it climbs while IPv4 and QUIC pass.
func TestWhatOnePathLearnsLeavesTheOthersAsTheyWere(t *testing.T) {
	document := `{"default":"bypass",` +
		`"rules":[{"kind":"zone","value":"example.com","direction":"bypass"}],` +
		`"dpi":{"tls":{"split":["1"]}},` +
		`"dpiClimb":[{"tls":{"split":["2"]},"blockQuic":true},{"tls":{"split":["3"]},"blockQuic":true}]}`
	rules := parsed(t, document)
	classifier := NewClassifier(rules, nil, NewAutoList(nil, nil, len(rules.Climb)), nil)
	const name = "example.com"
	v4 := netip.MustParseAddr("198.51.100.7")
	v6 := netip.MustParseAddr("2001:db8::7")

	for range 4 {
		classifier.NoteUnreachable(name, to(v6), classifier.Epoch())
	}

	if direction := classifier.DirectionFor(name, to(v6), router.ProtocolTCP); direction != router.DirectionDirectDPI {
		t.Fatalf("IPv6 over TCP goes %v after it climbed", direction)
	}
	if written := classifier.StrategyFor(name, to(v6), router.ProtocolTCP); written.TLS.Split[0].String() != "3" {
		t.Errorf("IPv6 over TCP is written with %v, want the second set", written.TLS.Split)
	}
	if direction := classifier.DirectionFor(name, to(v4), router.ProtocolTCP); direction != router.DirectionDirect {
		t.Errorf("IPv4 over TCP goes %v, want plain as the policy says", direction)
	}
	if _, learned := classifier.auto.Rung(name, PathTCP4); learned {
		t.Error("IPv4 over TCP learned what IPv6 failed")
	}
	if direction := classifier.DirectionFor(name, to(v6), router.ProtocolUDP); direction != router.DirectionDirect {
		t.Errorf("QUIC over IPv6 goes %v, want plain as the policy says", direction)
	}
	direction, _ := classifier.Decide(
		flowTo(router.ProtocolUDP, "[2001:db8::7]:443"),
		mustDecode(t, clientInitialV1),
	)
	if direction == router.DirectionBlock {
		t.Error("a climb learned over TCP blocked the QUIC initial of the name")
	}
	if names := classifier.AutoNames(); names != "example.com\t1\t\t\t\t6t\tsilence" {
		t.Errorf("the list travels as %q", names)
	}
}

// A name kept from before paths were told apart is a hint on both TCP families.
func TestANameWithoutAPathIsOnlyAHint(t *testing.T) {
	list := NewAutoList([]AutoName{{Name: "blocked.example", Rung: 2}}, nil, 3)

	for _, path := range []Path{PathTCP4, PathTCP6} {
		if rung, learned := list.Rung("blocked.example", path); !learned || rung != 2 {
			t.Errorf("over %v the hint is rung %d (%v), want 2", path, rung, learned)
		}
	}
	if _, learned := list.Rung("blocked.example", PathUDP4); learned {
		t.Error("a hint learned over TCP was applied to QUIC")
	}
	if names := list.Names(); names != "blocked.example\t2\t\t\t\t4t\thint\nblocked.example\t2\t\t\t\t6t\thint" {
		t.Errorf("the list travels as %q", names)
	}

	if !fail(list, "blocked.example", noon) {
		t.Fatal("a failing hint did not move")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 0 {
		t.Errorf("the hint failing went to rung %d, want its start", rung)
	}
	if rung, _ := list.Rung("blocked.example", PathTCP6); rung != 2 {
		t.Errorf("a failure over IPv4 moved IPv6 to rung %d", rung)
	}
}

func TestANameKeepsItsSetWhenTheClimbIsReordered(t *testing.T) {
	first := `{"default":"bypass","dpi":{"tls":{"split":["1"]}},` +
		`"dpiClimb":[{"tls":{"split":["2"]}},{"tls":{"split":["3"]}},{"tls":{"split":["4"]}}],` +
		`"dpiClimbMarks":["two","three","four"]}`
	rules := parsed(t, first)
	list := NewAutoList([]AutoName{
		{Name: "kept.example", Rung: 1, Path: PathTCP4, Strategy: "three"},
		{Name: "lost.example", Rung: 2, Path: PathTCP4, Strategy: "gone"},
	}, rules.ClimbMarks, len(rules.Climb))
	classifier := NewClassifier(rules, nil, list, nil)
	if rung, _ := list.Rung("lost.example", PathTCP4); rung != 0 {
		t.Errorf("a name whose set left the climb came back on rung %d, want the first", rung)
	}

	reordered := `{"default":"bypass","dpi":{"tls":{"split":["1"]}},` +
		`"dpiClimb":[{"tls":{"split":["2"]}},{"tls":{"split":["4"]}},{"tls":{"split":["3"]}}],` +
		`"dpiClimbMarks":["two","four","three"]}`
	classifier.SetRules(parsed(t, reordered))

	if written := classifier.StrategyFor("kept.example", to(anywhere), router.ProtocolTCP); written.TLS.Split[0].String() != "3" {
		t.Errorf("after the climb was reordered the name is written with %v, want the set it climbed to", written.TLS.Split)
	}
	if names := list.Names(); !strings.HasPrefix(names, "kept.example\t2\t\tthree\t\t4t\thint\n") {
		t.Errorf("the list travels as %q", names)
	}
}

func TestANameWhoseSetLeftTheClimbIsAHint(t *testing.T) {
	list := NewAutoList(nil, []string{"two", "three"}, 2)
	list.Adopt([]AutoName{{Name: "proved.example", Rung: 1, Path: PathTCP4, Strategy: "three", Source: SourceSilence}})
	if names := list.Names(); !strings.HasSuffix(names, "\tsilence") {
		t.Fatalf("the adopted name travels as %q", names)
	}

	list.Reclimb([]string{"two", "four"}, 2)

	if names := list.Names(); !strings.HasSuffix(names, "\thint") {
		t.Errorf("after its set left the climb the name travels as %q", names)
	}
}

func TestTheListASessionStartsFromIsAHint(t *testing.T) {
	list := NewAutoList([]AutoName{{Name: "blocked.example", Rung: 2, Path: PathTCP4, Source: SourceSilence}}, nil, 3)

	if rung, learned := list.Rung("blocked.example", PathTCP4); !learned || rung != 2 {
		t.Fatalf("the seeded name is on rung %d (%v), want 2", rung, learned)
	}
	if !fail(list, "blocked.example", noon) {
		t.Fatal("a failing seeded name did not move")
	}
	if rung, _ := list.Rung("blocked.example", PathTCP4); rung != 0 {
		t.Errorf("the seeded name went to rung %d, want its start", rung)
	}
}

// freeze is the two frozen flows inside one window that mark a name.
func freeze(list *AutoList, name string, at time.Time) bool {
	list.NoteFrozen(name, PathTCP4, 0, at, list.Epoch())
	return list.NoteFrozen(name, PathTCP4, 0, at.Add(time.Second), list.Epoch())
}

// The bypass shapes the handshake, so a name freezing on the last set is
// one a box counting body bytes holds, and the client offers the tunnel for it.
func TestANameThatFreezesOnTheLastSetIsMarkedFrozen(t *testing.T) {
	list := NewAutoList(nil, nil, 1)
	fail(list, "frozen.example", noon)

	if list.NoteFrozen("frozen.example", PathTCP4, 0, noon.Add(time.Minute), list.Epoch()) {
		t.Error("one frozen flow marked the name")
	}
	if !list.NoteFrozen("frozen.example", PathTCP4, 0, noon.Add(time.Minute+time.Second), list.Epoch()) {
		t.Fatal("two frozen flows on the last set did not mark the name")
	}
	if names := list.Names(); names != "frozen.example\t0\t\t\t\t4t\tsilence\tfrozen" {
		t.Errorf("the frozen name travels as %q", names)
	}
	if freeze(list, "frozen.example", noon.Add(time.Hour)) {
		t.Error("a name already marked was reported as changed")
	}
}

func TestANameThatFreezesBelowTheTopClimbsInstead(t *testing.T) {
	list := NewAutoList(nil, nil, 3)
	fail(list, "frozen.example", noon)

	if !freeze(list, "frozen.example", noon.Add(time.Minute)) {
		t.Fatal("a name that froze below the top did not move")
	}
	if rung, _ := list.Rung("frozen.example", PathTCP4); rung != 1 {
		t.Errorf("the name is on rung %d, want 1", rung)
	}
	if names := list.Names(); strings.HasSuffix(names, "\tfrozen") {
		t.Errorf("a name with a set left to try travels as %q", names)
	}
}

func TestANameFirstFrozenIsLearnedRatherThanMarked(t *testing.T) {
	list := NewAutoList(nil, nil, 1)

	if !freeze(list, "frozen.example", noon) {
		t.Fatal("two frozen flows did not put the name on the list")
	}
	if names := list.Names(); names != "frozen.example\t0\t\t\t\t4t\tsilence" {
		t.Errorf("the name travels as %q", names)
	}
}

func TestAFrozenNameThatServedAPageIsNoLongerMarked(t *testing.T) {
	list := NewAutoList(nil, nil, 1)
	fail(list, "frozen.example", noon)
	freeze(list, "frozen.example", noon.Add(time.Minute))

	list.Settle("frozen.example", PathTCP4, list.Epoch())

	if names := list.Names(); strings.HasSuffix(names, "\tfrozen") {
		t.Errorf("after a page got through the name travels as %q", names)
	}
}

func TestTheFrozenMarkSurvivesTheSession(t *testing.T) {
	list := NewAutoList([]AutoName{{Name: "frozen.example", Path: PathTCP4, Source: SourceSilence, Frozen: true}}, nil, 1)

	if names := list.Names(); names != "frozen.example\t0\t\t\t\t4t\thint\tfrozen" {
		t.Errorf("the seeded name travels as %q", names)
	}

	list.Adopt([]AutoName{{Name: "frozen.example", Path: PathTCP4, Source: SourceSilence}})

	if names := list.Names(); !strings.HasSuffix(names, "\tfrozen") {
		t.Errorf("adopting the same rung lost the mark: %q", names)
	}
}
