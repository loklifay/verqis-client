package geoip

import (
	"errors"
	"math/rand"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"testing"

	"verqis.local/netkit/geotable/geotabletest"
)

// The wire format is written here, as `geoip.dat` is fetched by the build and not in the repository.
var table = geotabletest.Table

func TestParseKeepsOnlyTheCountriesAsked(t *testing.T) {
	data := table(map[string][]string{
		"ru": {"5.8.0.0/16", "2a00:1148::/32"},
		"cn": {"1.2.4.0/24"},
	})

	set, err := Parse(data, []Wanted{{Code: "ru", Direction: "bypass"}})
	if err != nil {
		t.Fatalf("parse: %v", err)
	}
	if set.Count() != 2 {
		t.Fatalf("kept %d ranges, want 2", set.Count())
	}
	if _, found := set.Lookup(netip.MustParseAddr("1.2.4.5")); found {
		t.Fatal("a country nobody asked about was kept")
	}
}

func TestLookupAnswersTheDirectionOfTheCountry(t *testing.T) {
	data := table(map[string][]string{
		"ru": {"5.8.0.0/16"},
		"cn": {"1.2.4.0/24"},
	})

	set, err := Parse(data, []Wanted{
		{Code: "ru", Direction: "bypass"},
		{Code: "cn", Direction: "tunnel"},
	})
	if err != nil {
		t.Fatalf("parse: %v", err)
	}

	for _, probe := range []struct {
		address   string
		direction string
		found     bool
	}{
		{"5.8.0.1", "bypass", true},
		{"5.8.255.255", "bypass", true},
		{"5.9.0.0", "", false},
		{"5.7.255.255", "", false},
		{"1.2.4.7", "tunnel", true},
		{"8.8.8.8", "", false},
	} {
		direction, found := set.Lookup(netip.MustParseAddr(probe.address))
		if found != probe.found || (found && direction != probe.direction) {
			t.Fatalf("%s: got (%q, %v), want (%q, %v)",
				probe.address, direction, found, probe.direction, probe.found)
		}
	}
}

func TestLookupUnmapsBeforeItSearches(t *testing.T) {
	set, err := Parse(
		table(map[string][]string{"ru": {"5.8.0.0/16"}}),
		[]Wanted{{Code: "ru", Direction: "bypass"}},
	)
	if err != nil {
		t.Fatalf("parse: %v", err)
	}

	mapped := netip.AddrFrom16(netip.MustParseAddr("5.8.0.1").As16())
	if _, found := set.Lookup(mapped); !found {
		t.Fatal("a mapped v4 address was not recognised")
	}
}

func TestLookupSearchesTheRightFamily(t *testing.T) {
	set, err := Parse(
		table(map[string][]string{"ru": {"2a00:1148::/32"}}),
		[]Wanted{{Code: "ru", Direction: "tunnel"}},
	)
	if err != nil {
		t.Fatalf("parse: %v", err)
	}

	if _, found := set.Lookup(netip.MustParseAddr("2a00:1148::1")); !found {
		t.Fatal("the v6 range was not found")
	}
	if _, found := set.Lookup(netip.MustParseAddr("42.0.0.1")); found {
		t.Fatal("a v4 address matched a v6 range")
	}
}

func TestBinarySearchAgreesWithAWalk(t *testing.T) {
	random := rand.New(rand.NewSource(20260906))

	prefixes := make([]string, 0, 4096)
	written := make([]netip.Prefix, 0, 4096)
	for index := 0; index < 4096; index++ {
		address := netip.AddrFrom4([4]byte{
			byte(random.Intn(224)), byte(random.Intn(256)), byte(random.Intn(256)), byte(random.Intn(256)),
		})
		prefix := netip.PrefixFrom(address, 10+random.Intn(20)).Masked()
		prefixes = append(prefixes, prefix.String())
		written = append(written, prefix)
	}
	set, err := Parse(
		table(map[string][]string{"ru": prefixes}),
		[]Wanted{{Code: "ru", Direction: "bypass"}},
	)
	if err != nil {
		t.Fatalf("parse: %v", err)
	}

	for index := 0; index < 1000; index++ {
		address := netip.AddrFrom4([4]byte{
			byte(random.Intn(256)), byte(random.Intn(256)),
			byte(random.Intn(256)), byte(random.Intn(256)),
		})
		_, found := set.Lookup(address)

		walked := slices.ContainsFunc(written, func(prefix netip.Prefix) bool { return prefix.Contains(address) })
		if found != walked {
			t.Fatalf("%s: search says %v, walk says %v", address, found, walked)
		}
	}
}

func TestARangeInsideAnotherHidesNothingOfIt(t *testing.T) {
	set, err := Parse(
		table(map[string][]string{"ru": {
			"203.0.113.0/24", "203.0.113.64/26", "2001:db8::/32", "2001:db8:0:40::/58",
		}}),
		[]Wanted{{Code: "ru", Direction: "bypass"}},
	)
	if err != nil {
		t.Fatalf("parse: %v", err)
	}

	for address, want := range map[string]bool{
		"203.0.112.255":        false,
		"203.0.113.63":         true,
		"203.0.113.64":         true,
		"203.0.113.127":        true,
		"203.0.113.128":        true,
		"203.0.113.200":        true,
		"203.0.114.0":          false,
		"2001:db8:0:3f::1":     true,
		"2001:db8:0:40::":      true,
		"2001:db8:0:7f:ffff::": true,
		"2001:db8:0:80::":      true,
		"2001:db9::":           false,
	} {
		if _, found := set.Lookup(netip.MustParseAddr(address)); found != want {
			t.Errorf("%s found = %v, want %v", address, found, want)
		}
	}
}

func TestTheNarrowestOfSeveralCountriesIsAskedFirst(t *testing.T) {
	data := table(map[string][]string{
		"aa": {"203.0.113.0/24", "203.0.113.96/27", "198.51.100.0/24"},
		"bb": {"203.0.113.64/26", "198.51.100.0/24"},
	})

	for _, order := range [][]string{{"aa", "bb"}, {"bb", "aa"}} {
		set, err := Parse(data, []Wanted{{Code: order[0]}, {Code: order[1]}})
		if err != nil {
			t.Fatalf("parse: %v", err)
		}
		for address, want := range map[string][]string{
			"203.0.113.1":   {"aa"},
			"203.0.113.65":  {"bb", "aa"},
			"203.0.113.100": {"aa", "bb", "aa"},
			"203.0.113.200": {"aa"},
			"198.51.100.1":  order,
		} {
			if got := slices.Collect(set.Countries(netip.MustParseAddr(address))); !slices.Equal(got, want) {
				t.Errorf("%v: %s is in %v, want %v", order, address, got, want)
			}
		}
	}
}

func TestAnEmptyWantedListReadsNothing(t *testing.T) {
	set, err := Parse(table(map[string][]string{"ru": {"5.8.0.0/16"}}), nil)
	if err != nil {
		t.Fatalf("parse: %v", err)
	}
	if !set.Empty() {
		t.Fatal("a set nobody asked for is not empty")
	}
}

func TestTablesKeepTheSameCodeApart(t *testing.T) {
	paths := map[string]string{
		"":         writeTable(t, map[string][]string{"ru": {"5.8.0.0/16"}}),
		"provider": writeTable(t, map[string][]string{"ru": {"5.8.1.0/24", "77.88.0.0/16"}}),
	}
	tables, err := LoadTables([]Wanted{
		{Code: "ru", Direction: "bypass"},
		{Table: "provider", Code: "ru", Direction: "block"},
	}, func(name string) (string, error) { return paths[name], nil })
	if err != nil {
		t.Fatalf("load: %v", err)
	}
	if tables.Count() != 3 {
		t.Fatalf("kept %d ranges, want 3", tables.Count())
	}

	for address, want := range map[string][2]string{
		"5.8.0.1":   {"", "bypass"},
		"5.8.1.9":   {"", "bypass"},
		"77.88.0.1": {"provider", "block"},
	} {
		table, code, direction, found := tables.Country(netip.MustParseAddr(address))
		if !found || code != "ru" || table != want[0] || direction != want[1] {
			t.Errorf("%s = %q %q %q (found %v), want %q %q",
				address, table, code, direction, found, want[0], want[1])
		}
	}
}

func TestATableWithoutAPathFailsTheLoad(t *testing.T) {
	_, err := LoadTables([]Wanted{{Table: "provider", Code: "ru"}},
		func(string) (string, error) { return "", errors.New("no path") })
	if err == nil {
		t.Fatal("a table with no path was loaded")
	}
}

func writeTable(t *testing.T, countries map[string][]string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "geoip.dat")
	if err := os.WriteFile(path, table(countries), 0o600); err != nil {
		t.Fatalf("write the table: %v", err)
	}
	return path
}
