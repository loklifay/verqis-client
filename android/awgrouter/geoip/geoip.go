// Package geoip answers which of the countries a policy names an address belongs to, from the XRay tables.
//
// Reading `geoip.dat` here keeps twenty thousand ranges out of a JNI crossing and a second copy in memory.
package geoip

import (
	"cmp"
	"fmt"
	"iter"
	"net/netip"
	"os"
	"slices"
	"sort"
	"strings"

	"verqis.local/netkit/geotable"
)

// Set is the countries a policy asked for, ready to be asked about an address.
//
// The ranges of all wanted countries are held in one slice per family, sorted by [nested].
type Set struct {
	v4 []Range
	v6 []Range

	// Where each wanted country goes, by code.
	directions map[string]string
}

// Range is one prefix of one country.
//
// It is a pair of bounds, as the lookup binary-searches the lower bounds.
type Range struct {
	From netip.Addr
	To   netip.Addr
	Code string

	// Where the narrowest range around this one stands in its slice, or -1.
	outer int
}

// Wanted is one country a policy names, and where its addresses go.
type Wanted struct {
	// The digest of a subscription provider's table, or empty for the device's own.
	Table     string
	Code      string
	Direction string
}

// Tables is one [Set] per table a policy named, asked in the order the rules
// first named them. Two tables may carry the same code with different ranges.
type Tables []Table

// Table is the countries a policy wanted from one table.
type Table struct {
	Name string
	Set  *Set
}

// LoadTables reads every table [wanted] names from the path [pathOf] gives it.
func LoadTables(wanted []Wanted, pathOf func(table string) (string, error)) (Tables, error) {
	var tables Tables
	byTable := map[string][]Wanted{}
	for _, entry := range wanted {
		if _, seen := byTable[entry.Table]; !seen {
			tables = append(tables, Table{Name: entry.Table})
		}
		byTable[entry.Table] = append(byTable[entry.Table], entry)
	}
	for index := range tables {
		path, err := pathOf(tables[index].Name)
		if err != nil {
			return nil, err
		}
		set, err := Load(path, byTable[tables[index].Name])
		if err != nil {
			return nil, err
		}
		tables[index].Set = set
	}
	return tables, nil
}

// Country answers which table and which of its wanted countries an address
// belongs to, and where that country goes.
func (t Tables) Country(address netip.Addr) (table, code, direction string, found bool) {
	for _, entry := range t {
		if code, found := entry.Set.Country(address); found {
			return entry.Name, code, entry.Set.directions[code], true
		}
	}
	return "", "", "", false
}

// Count is [Set.Count] over every table.
func (t Tables) Count() int {
	total := 0
	for _, entry := range t {
		total += entry.Set.Count()
	}
	return total
}

// Load reads [path] and keeps the ranges of [wanted].
//
// A code the trimmed file does not carry matches nothing and is no error. A file that cannot be read is.
func Load(path string, wanted []Wanted) (*Set, error) {
	if len(wanted) == 0 {
		return &Set{}, nil
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read the geoip table: %w", err)
	}
	return Parse(data, wanted)
}

// Parse is [Load] on bytes already in hand.
func Parse(data []byte, wanted []Wanted) (*Set, error) {
	directions := make(map[string]string, len(wanted))
	asked := make(map[string]bool, len(wanted))
	written := make(map[string]int, len(wanted))
	for _, entry := range wanted {
		code := strings.ToLower(entry.Code)
		if !asked[code] {
			written[code] = len(written)
		}
		directions[code] = entry.Direction
		asked[code] = true
	}
	countries, err := geotable.Countries(data, asked)
	if err != nil {
		return nil, err
	}

	set := &Set{directions: directions}
	for code, prefixes := range countries {
		for _, prefix := range prefixes {
			entry := Range{From: prefix.Addr(), To: lastOf(prefix), Code: code}
			if entry.From.Is4() {
				set.v4 = append(set.v4, entry)
			} else {
				set.v6 = append(set.v6, entry)
			}
		}
	}
	set.v4 = nested(set.v4, written)
	set.v6 = nested(set.v6, written)
	return set, nil
}

// Empty asks whether the set can decide anything, so the classifier can skip the lookup.
func (s *Set) Empty() bool { return s == nil || (len(s.v4) == 0 && len(s.v6) == 0) }

// Lookup answers where an address goes and whether any country claimed it.
func (s *Set) Lookup(address netip.Addr) (string, bool) {
	code, found := s.Country(address)
	if !found {
		return "", false
	}
	return s.directions[code], true
}

// Country answers the first of [Set.Countries].
func (s *Set) Country(address netip.Addr) (string, bool) {
	for code := range s.Countries(address) {
		return code, true
	}
	return "", false
}

// Countries answers every wanted country whose ranges hold an address, the narrowest
// range first and, of equal ones, the country written first.
func (s *Set) Countries(address netip.Addr) iter.Seq[string] {
	return func(yield func(string) bool) {
		if s == nil {
			return
		}
		unmapped := address.Unmap()
		ranges := s.v6
		if unmapped.Is4() {
			ranges = s.v4
		}
		// Every range around the address starts at or below it, and so encloses the last one that does.
		last := sort.Search(len(ranges), func(i int) bool {
			return ranges[i].From.Compare(unmapped) > 0
		}) - 1
		for at := last; at >= 0; at = ranges[at].outer {
			if ranges[at].To.Compare(unmapped) >= 0 && !yield(ranges[at].Code) {
				return
			}
		}
	}
}

func (s *Set) Count() int {
	if s == nil {
		return 0
	}
	return len(s.v4) + len(s.v6)
}

// nested sorts ranges by lower bound with a wider one before those inside it, and links each to the one around it.
// Two prefixes are nested or apart, so a range inside one of its own country adds nothing and is dropped.
func nested(ranges []Range, written map[string]int) []Range {
	slices.SortFunc(ranges, func(one, other Range) int {
		return cmp.Or(
			one.From.Compare(other.From),
			other.To.Compare(one.To),
			written[other.Code]-written[one.Code],
		)
	})
	kept := ranges[:0]
	for _, entry := range ranges {
		outer := len(kept) - 1
		for outer >= 0 && kept[outer].To.Compare(entry.From) < 0 {
			outer = kept[outer].outer
		}
		if outer >= 0 && kept[outer].Code == entry.Code {
			continue
		}
		entry.outer = outer
		kept = append(kept, entry)
	}
	return kept
}

// lastOf is the highest address of a prefix.
func lastOf(prefix netip.Prefix) netip.Addr {
	bytes := prefix.Addr().AsSlice()
	for index := prefix.Bits(); index < len(bytes)*8; index++ {
		bytes[index/8] |= 1 << (7 - index%8)
	}
	address, _ := netip.AddrFromSlice(bytes)
	return address
}
