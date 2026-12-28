package nameindex

import (
	"iter"
	"strings"
)

// Lists is [Index] for values that carry more than one rule, such as rules held
// to a protocol or ports: every rule written for a value is kept, first written first.
type Lists[T any] struct {
	exact    map[string][]T
	zones    map[string][]T
	sets     []listedSet[T]
	patterns []pattern[T]

	categories []category[T]
}

func (l *Lists[T]) AddName(value string, payload T) {
	if l.exact == nil {
		l.exact = map[string][]T{}
	}
	value = Canonical(value)
	l.exact[value] = append(l.exact[value], payload)
}

func (l *Lists[T]) AddZone(value string, payload T) {
	if l.zones == nil {
		l.zones = map[string][]T{}
	}
	value = Canonical(value)
	l.zones[value] = append(l.zones[value], payload)
}

// AddSet keeps [payload] for what [set] holds, asked as [Index.AddSet] is.
func (l *Lists[T]) AddSet(set NameSet, payload T) {
	l.sets = append(l.sets, listedSet[T]{set: set, payload: payload})
}

// AddPattern keeps patterns by [rank] as [Index.AddPattern] does, and answers
// false for an expression RE2 refuses.
func (l *Lists[T]) AddPattern(expression string, rank int, payload T) bool {
	patterns, kept := withPattern(l.patterns, expression, rank, payload)
	l.patterns = patterns
	return kept
}

// AddCategory keeps [payload] as [Index.AddCategory] does.
func (l *Lists[T]) AddCategory(code string, holds Category, rank int, payload T) {
	l.categories = withCategory(l.categories, code, holds, rank, payload)
}

func (l *Lists[T]) Empty() bool {
	return len(l.exact) == 0 && len(l.zones) == 0 && len(l.sets) == 0 && len(l.patterns) == 0 && len(l.categories) == 0
}

// First answers the most specific rule about [name] that [accept] takes, in the
// walk of [Index.Match]. A pattern is tried only after [accept] took its rule.
func (l *Lists[T]) First(name string, accept func(T) bool) (T, bool) {
	for payload := range l.walk(Canonical(name), accept) {
		return payload, true
	}
	var none T
	return none, false
}

// Matching yields every rule about [name], most specific first.
func (l *Lists[T]) Matching(name string) iter.Seq[T] {
	return l.walk(Canonical(name), func(T) bool { return true })
}

func (l *Lists[T]) walk(target string, accept func(T) bool) iter.Seq[T] {
	return func(yield func(T) bool) {
		for _, payload := range l.exact[target] {
			if accept(payload) && !yield(payload) {
				return
			}
		}
		for _, listed := range l.sets {
			if accept(listed.payload) && listed.set.HasName(target) && !yield(listed.payload) {
				return
			}
		}
		for suffix := target; suffix != ""; {
			for _, payload := range l.zones[suffix] {
				if accept(payload) && !yield(payload) {
					return
				}
			}
			for _, listed := range l.sets {
				if accept(listed.payload) && listed.set.HasZone(suffix) && !yield(listed.payload) {
					return
				}
			}
			dot := strings.IndexByte(suffix, '.')
			if dot < 0 {
				break
			}
			suffix = suffix[dot+1:]
		}
		for _, candidate := range l.patterns {
			if accept(candidate.payload) && candidate.expression.MatchString(target) && !yield(candidate.payload) {
				return
			}
		}
		for _, candidate := range l.categories {
			if accept(candidate.payload) && candidate.holds.Holds(target) && !yield(candidate.payload) {
				return
			}
		}
	}
}
