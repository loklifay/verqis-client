// Package nameindex finds the rule a name falls under, the same way for the desktop service and the Android
// classifier: the name itself, then its zones from the narrowest, then patterns in written order. The walk is over
// the name's labels, so ten thousand rules cost the same as one. What a rule says is the caller's.
package nameindex

import (
	"iter"
	"regexp"
	"slices"
	"strings"
)

// caseInsensitive prefixes every pattern, as the client does for XRay: names
// arrive in whatever case the asking program used.
const caseInsensitive = "(?i)"

// Index holds rules about names, each carrying what [T] its owner needs.
type Index[T any] struct {
	exact    map[string]T
	zones    map[string]T
	sets     []listedSet[T]
	patterns []pattern[T]

	// Asked last, as the XRay core asks them: a category says the least about one name.
	categories []category[T]
}

// NameSet is a read-only set of names and zones, such as a rule list kept in a
// file. It is asked with canonical values.
type NameSet interface {
	HasName(name string) bool
	HasZone(zone string) bool
}

// Category is a group of names matched in ways of its own. It is asked with a canonical name.
type Category interface {
	Holds(name string) bool
}

type category[T any] struct {
	code    string
	holds   Category
	rank    int
	payload T
}

// withCategory is [categories] with one more, ordered as [withPattern] orders patterns.
func withCategory[T any](categories []category[T], code string, holds Category, rank int, payload T) []category[T] {
	at := len(categories)
	for at > 0 && categories[at-1].rank > rank {
		at--
	}
	return slices.Insert(categories, at, category[T]{code: code, holds: holds, rank: rank, payload: payload})
}

type listedSet[T any] struct {
	set     NameSet
	payload T
}

type pattern[T any] struct {
	expression *regexp.Regexp
	rank       int
	payload    T
}

// withPattern is [patterns] with one more, lower ranks first and equal ones as added.
func withPattern[T any](patterns []pattern[T], expression string, rank int, payload T) ([]pattern[T], bool) {
	compiled, err := regexp.Compile(caseInsensitive + expression)
	if err != nil {
		return patterns, false
	}
	at := len(patterns)
	for at > 0 && patterns[at-1].rank > rank {
		at--
	}
	return slices.Insert(patterns, at, pattern[T]{expression: compiled, rank: rank, payload: payload}), true
}

// AddName keeps [payload] for [value] alone. The first rule written keeps a value two of them name.
func (i *Index[T]) AddName(value string, payload T) {
	if i.exact == nil {
		i.exact = map[string]T{}
	}
	keepFirst(i.exact, Canonical(value), payload)
}

// AddZone keeps [payload] for [value] and every name under it, the first
// written keeping a contested value.
func (i *Index[T]) AddZone(value string, payload T) {
	if i.zones == nil {
		i.zones = map[string]T{}
	}
	keepFirst(i.zones, Canonical(value), payload)
}

// AddSet keeps [payload] for what [set] holds. At an equal value the rules added
// by name or zone come first, then the sets in the order added.
func (i *Index[T]) AddSet(set NameSet, payload T) {
	i.sets = append(i.sets, listedSet[T]{set: set, payload: payload})
}

// AddPattern keeps [payload] for the names [expression] matches, without regard
// to case, and answers false for one RE2 refuses. The lowest [rank] is asked first:
// where the expression was first written, by a rule held to some flows too.
func (i *Index[T]) AddPattern(expression string, rank int, payload T) bool {
	patterns, kept := withPattern(i.patterns, expression, rank, payload)
	i.patterns = patterns
	return kept
}

// AddCategory keeps [payload] for the names [holds] takes that nothing else claimed. [code]
// names the category, and [rank] orders it among the others as it orders a pattern.
func (i *Index[T]) AddCategory(code string, holds Category, rank int, payload T) {
	i.categories = withCategory(i.categories, code, holds, rank, payload)
}

// Basis is the kind of value a name was matched by, a more specific one greater.
type Basis uint8

const (
	ByCategory Basis = iota
	ByPattern
	ByZone
	ByName
)

// Value is what a name was matched by: the name itself, one of its zones, both
// canonical, an expression or the code of a category, both as they were added.
type Value struct {
	By   Basis
	Text string
}

// Outranks answers whether a rule held to some flows decides them over the [plain] one
// of the same name: its value is no less specific. [ranks] orders the expressions and the categories.
func (v Value) Outranks(plain Value, ranks map[string]int) bool {
	if v.By != plain.By {
		return v.By > plain.By
	}
	switch v.By {
	case ByZone:
		return len(v.Text) >= len(plain.Text)
	case ByPattern, ByCategory:
		return ranks[v.Text] <= ranks[plain.Text]
	}
	// Two names that match one name are one value.
	return true
}

// Match answers what the most specific rule about [name] carries: the name
// beats its zones, a narrower zone a wider one, and a pattern is looked at
// only when no name or zone claimed the name.
func (i *Index[T]) Match(name string) (T, bool) {
	target := Canonical(name)
	if payload, found := i.exact[target]; found {
		return payload, true
	}
	for _, listed := range i.sets {
		if listed.set.HasName(target) {
			return listed.payload, true
		}
	}
	for suffix := target; suffix != ""; {
		if payload, found := i.zones[suffix]; found {
			return payload, true
		}
		for _, listed := range i.sets {
			if listed.set.HasZone(suffix) {
				return listed.payload, true
			}
		}
		dot := strings.IndexByte(suffix, '.')
		if dot < 0 {
			break
		}
		suffix = suffix[dot+1:]
	}
	for _, candidate := range i.patterns {
		if candidate.expression.MatchString(target) {
			return candidate.payload, true
		}
	}
	for _, candidate := range i.categories {
		if candidate.holds.Holds(target) {
			return candidate.payload, true
		}
	}
	var none T
	return none, false
}

// Find is [Index.Match] that also says which value the name was matched by, inside
// a set too. [Index.Match] keeps its own walk, as a shared one costs it a fifth more.
func (i *Index[T]) Find(name string) (T, Value, bool) {
	target := Canonical(name)
	for value := range valuesOf(target) {
		if payload, found := i.at(value); found {
			return payload, value, true
		}
	}
	for _, candidate := range i.patterns {
		if candidate.expression.MatchString(target) {
			return candidate.payload, Value{By: ByPattern, Text: candidate.expression.String()[len(caseInsensitive):]}, true
		}
	}
	for _, candidate := range i.categories {
		if candidate.holds.Holds(target) {
			return candidate.payload, Value{By: ByCategory, Text: candidate.code}, true
		}
	}
	var none T
	return none, Value{}, false
}

// at answers what the name or the zone [value] itself carries.
func (i *Index[T]) at(value Value) (T, bool) {
	written, holds := i.exact, NameSet.HasName
	if value.By == ByZone {
		written, holds = i.zones, NameSet.HasZone
	}
	if payload, found := written[value.Text]; found {
		return payload, true
	}
	for _, listed := range i.sets {
		if holds(listed.set, value.Text) {
			return listed.payload, true
		}
	}
	var none T
	return none, false
}

// valuesOf yields canonical [name] as a name, then its zones from the narrowest.
func valuesOf(name string) iter.Seq[Value] {
	return func(yield func(Value) bool) {
		if !yield(Value{By: ByName, Text: name}) {
			return
		}
		for zone := name; zone != ""; _, zone, _ = strings.Cut(zone, ".") {
			if !yield(Value{By: ByZone, Text: zone}) {
				return
			}
		}
	}
}

// Canonical is a name as rules are stored: no surrounding space or trailing
// dot, and lower case. Names arrive from the wire with the dot.
func Canonical(name string) string {
	return strings.ToLower(strings.TrimSuffix(strings.TrimSpace(name), "."))
}

func keepFirst[T any](held map[string]T, value string, payload T) {
	if _, taken := held[value]; !taken {
		held[value] = payload
	}
}
