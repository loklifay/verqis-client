// Package portmap lets the devices of an AmneziaWG server open public ports
// of the server toward themselves: only ports of the pool the owner delegated, only
// toward the caller's own tunnel address, and only as many as the policy grants it.
package portmap

import (
	"fmt"
	"iter"
	"slices"
	"strconv"
	"strings"
)

// Range is an inclusive span of ports.
type Range struct {
	From uint16 `json:"from"`
	To   uint16 `json:"to"`
}

// Pool is the set of public ports the owner delegated, kept sorted.
type Pool struct {
	ranges []Range
}

// ParsePool reads a comma list of single ports and from-to ranges.
func ParsePool(spec string) (Pool, error) {
	var ranges []Range
	for item := range strings.SplitSeq(spec, ",") {
		item = strings.TrimSpace(item)
		if item == "" {
			return Pool{}, fmt.Errorf("pool %q has an empty item", spec)
		}
		from, to, isRange := strings.Cut(item, "-")
		first, err := parsePort(from)
		if err != nil {
			return Pool{}, fmt.Errorf("pool item %q: %w", item, err)
		}
		last := first
		if isRange {
			if last, err = parsePort(to); err != nil {
				return Pool{}, fmt.Errorf("pool item %q: %w", item, err)
			}
			if last < first {
				return Pool{}, fmt.Errorf("pool item %q runs backwards", item)
			}
		}
		ranges = append(ranges, Range{From: first, To: last})
	}
	slices.SortFunc(ranges, func(a, b Range) int { return int(a.From) - int(b.From) })
	for index := 1; index < len(ranges); index++ {
		if ranges[index].From <= ranges[index-1].To {
			return Pool{}, fmt.Errorf("pool items %d-%d and %d-%d overlap",
				ranges[index-1].From, ranges[index-1].To, ranges[index].From, ranges[index].To)
		}
	}
	return Pool{ranges: ranges}, nil
}

func parsePort(text string) (uint16, error) {
	port, err := strconv.ParseUint(strings.TrimSpace(text), 10, 16)
	if err != nil || port == 0 {
		return 0, fmt.Errorf("%q is not a port", text)
	}
	return uint16(port), nil
}

func (p Pool) Contains(port uint16) bool {
	for _, span := range p.ranges {
		if port >= span.From && port <= span.To {
			return true
		}
	}
	return false
}

func (p Pool) Ranges() []Range {
	return slices.Clone(p.ranges)
}

// Ports walks the pool in ascending order.
func (p Pool) Ports() iter.Seq[uint16] {
	return func(yield func(uint16) bool) {
		for _, span := range p.ranges {
			for port := uint32(span.From); port <= uint32(span.To); port++ {
				if !yield(uint16(port)) {
					return
				}
			}
		}
	}
}
