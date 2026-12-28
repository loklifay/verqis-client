package nameindex

import (
	"encoding/json"
	"os"
	"slices"
	"testing"
)

// The cases the Dart matcher of the client is held to as well.
const casesPath = "testdata/name_rule_cases.json"

func TestTheSharedCases(t *testing.T) {
	content, err := os.ReadFile(casesPath)
	if err != nil {
		t.Fatal(err)
	}
	var parsed struct {
		Cases []struct {
			About string `json:"about"`
			Rules []struct {
				Kind  string `json:"kind"`
				Value string `json:"value"`

				// Network holds a rule to some flows, which a name alone never meets.
				Network string `json:"network"`
			} `json:"rules"`
			Asked   string `json:"asked"`
			Decides int    `json:"decides"`
		} `json:"cases"`
	}
	if err := json.Unmarshal(content, &parsed); err != nil {
		t.Fatal(err)
	}
	if len(parsed.Cases) == 0 {
		t.Fatal("no cases in the file")
	}
	for _, testCase := range parsed.Cases {
		t.Run(testCase.About, func(t *testing.T) {
			var index Index[int]
			ranks := map[string]int{}
			for number, rule := range testCase.Rules {
				if _, ranked := ranks[rule.Value]; !ranked {
					ranks[rule.Value] = number
				}
				if rule.Network != "" {
					continue
				}
				switch rule.Kind {
				case "domain":
					index.AddName(rule.Value, number)
				case "zone":
					index.AddZone(rule.Value, number)
				case "regex":
					if !index.AddPattern(rule.Value, ranks[rule.Value], number) {
						t.Fatalf("pattern %q refused", rule.Value)
					}
				default:
					t.Fatalf("unknown kind %q", rule.Kind)
				}
			}
			decides, found := index.Match(testCase.Asked)
			if !found {
				decides = -1
			}
			if decides != testCase.Decides {
				t.Errorf("rule %d decides %q, want %d", decides, testCase.Asked, testCase.Decides)
			}
			if same, _, sameFound := index.Find(testCase.Asked); sameFound != found || found && same != decides {
				t.Errorf("Find answers rule %d (%v) for %q, Match %d (%v)", same, sameFound, testCase.Asked, decides, found)
			}
		})
	}
}

func TestANameFromTheWireIsCanonical(t *testing.T) {
	var index Index[string]
	index.AddZone(" Example.COM. ", "zone")

	if got, found := index.Match("www.EXAMPLE.com."); !found || got != "zone" {
		t.Errorf("Match = %q, %v; want the zone", got, found)
	}
}

func TestAPatternRE2RefusesIsNotKept(t *testing.T) {
	var index Index[int]
	if index.AddPattern(`(?<=a)b`, 0, 1) {
		t.Error("a lookbehind RE2 cannot run was kept")
	}
	if _, found := index.Match("ab"); found {
		t.Error("a refused pattern decided a name")
	}
}

type fakeSet struct {
	names, zones []string
}

func (s fakeSet) HasName(name string) bool { return slices.Contains(s.names, name) }

func (s fakeSet) HasZone(zone string) bool { return slices.Contains(s.zones, zone) }

func TestARuleWrittenByHandBeatsASetAtTheSameValue(t *testing.T) {
	var index Index[string]
	index.AddSet(fakeSet{names: []string{"example.com"}, zones: []string{"example.com"}}, "set")
	index.AddName("example.com", "hand name")
	index.AddZone("example.com", "hand zone")

	if got, _ := index.Match("example.com"); got != "hand name" {
		t.Errorf("the name is decided by %q, want the hand name", got)
	}
	if got, _ := index.Match("www.example.com"); got != "hand zone" {
		t.Errorf("a name under the zone is decided by %q, want the hand zone", got)
	}
}

func TestADeeperZoneOfASetBeatsAShallowerZoneWrittenByHand(t *testing.T) {
	var index Index[string]
	index.AddZone("example.com", "hand")
	index.AddSet(fakeSet{zones: []string{"cdn.example.com"}}, "set")

	if got, _ := index.Match("a.cdn.example.com"); got != "set" {
		t.Errorf("decided by %q, want the set", got)
	}
	if got, _ := index.Match("www.example.com"); got != "hand" {
		t.Errorf("a name outside the set is decided by %q, want the hand zone", got)
	}
}

func TestANameOfASetBeatsAZoneWrittenByHandWithTheSameValue(t *testing.T) {
	var index Index[string]
	index.AddZone("example.com", "hand")
	index.AddSet(fakeSet{names: []string{"example.com"}}, "set")

	if got, _ := index.Match("Example.com."); got != "set" {
		t.Errorf("decided by %q, want the name of the set", got)
	}
}

func TestTheFirstSetAddedWinsOverTheSecond(t *testing.T) {
	var index Index[string]
	index.AddSet(fakeSet{zones: []string{"example.com"}}, "first")
	index.AddSet(fakeSet{zones: []string{"example.com"}}, "second")

	if got, _ := index.Match("www.example.com"); got != "first" {
		t.Errorf("decided by %q, want the first set", got)
	}
}

func TestAPatternIsAskedOnlyAfterTheSets(t *testing.T) {
	var index Index[string]
	index.AddPattern(`example`, 0, "pattern")
	index.AddSet(fakeSet{zones: []string{"com"}}, "set")

	if got, _ := index.Match("www.example.com"); got != "set" {
		t.Errorf("decided by %q, want the set", got)
	}
	if got, _ := index.Match("example.org"); got != "pattern" {
		t.Errorf("a name outside the set is decided by %q, want the pattern", got)
	}
}

// countingSet counts how often it is asked.
type countingSet struct {
	fakeSet
	names, zones int
}

func (s *countingSet) HasName(name string) bool { s.names++; return s.fakeSet.HasName(name) }
func (s *countingSet) HasZone(zone string) bool { s.zones++; return s.fakeSet.HasZone(zone) }

func TestFindNamesTheValueItMatchedInOneWalk(t *testing.T) {
	for _, testCase := range []struct {
		asked        string
		payload      string
		value        Value
		names, zones int
	}{
		{"API.example.com.", "set", Value{By: ByName, Text: "api.example.com"}, 1, 0},
		{"a.cdn.example.com", "set", Value{By: ByZone, Text: "cdn.example.com"}, 1, 2},
		{"a.b.example.com", "zone", Value{By: ByZone, Text: "example.com"}, 1, 2},
		{"hand.org", "name", Value{By: ByName, Text: "hand.org"}, 0, 0},
		{"video.net", "pattern", Value{By: ByPattern, Text: "Video"}, 1, 2},
		{"other.net", "", Value{}, 1, 2},
	} {
		var index Index[string]
		set := &countingSet{fakeSet: fakeSet{names: []string{"api.example.com"}, zones: []string{"cdn.example.com"}}}
		index.AddSet(set, "set")
		index.AddZone("example.com", "zone")
		index.AddName("hand.org", "name")
		index.AddPattern("Video", 0, "pattern")

		payload, value, found := index.Find(testCase.asked)

		if payload != testCase.payload || value != testCase.value || found != (testCase.payload != "") {
			t.Errorf("Find(%q) = %q, %+v, %v; want %q by %+v", testCase.asked, payload, value, found, testCase.payload, testCase.value)
		}
		if set.names != testCase.names || set.zones != testCase.zones {
			t.Errorf("%q: the set was asked for %d names and %d zones, want %d and %d",
				testCase.asked, set.names, set.zones, testCase.names, testCase.zones)
		}
	}
}

func TestAHeldValueOutranksAPlainOneNoMoreSpecific(t *testing.T) {
	ranks := map[string]int{"early": 0, "late": 1}
	for _, testCase := range []struct {
		held, plain Value
		want        bool
	}{
		{Value{ByName, "example.com"}, Value{ByZone, "example.com"}, true},
		{Value{ByZone, "example.com"}, Value{ByName, "example.com"}, false},
		{Value{ByName, "example.com"}, Value{ByName, "example.com"}, true},
		{Value{ByZone, "com"}, Value{ByPattern, "early"}, true},
		{Value{ByZone, "cdn.example.com"}, Value{ByZone, "example.com"}, true},
		{Value{ByZone, "example.com"}, Value{ByZone, "example.com"}, true},
		{Value{ByZone, "com"}, Value{ByZone, "example.com"}, false},
		{Value{ByPattern, "early"}, Value{ByPattern, "late"}, true},
		{Value{ByPattern, "late"}, Value{ByPattern, "late"}, true},
		{Value{ByPattern, "late"}, Value{ByPattern, "early"}, false},
	} {
		if got := testCase.held.Outranks(testCase.plain, ranks); got != testCase.want {
			t.Errorf("%+v outranks %+v = %v, want %v", testCase.held, testCase.plain, got, testCase.want)
		}
	}
}
