package wghop

import (
	"bufio"
	"compress/gzip"
	"encoding/base64"
	"fmt"
	"io"
	"net/netip"
	"slices"
	"sort"
	"strings"
)

// maxStayBytes bounds what one server's list unpacks to: the ranges of every
// country together are under it.
const maxStayBytes = 16 << 20

// Stay is the addresses that leave from a server of the chain itself instead
// of going on to the next. The zero value holds none.
type Stay struct {
	ranges []addressRange
}

type addressRange struct{ first, last netip.Addr }

// ParseStay reads the client's list: a range a line, in gzip, in base64.
func ParseStay(packed string) (Stay, error) {
	if packed == "" {
		return Stay{}, nil
	}
	unpacked, err := gzip.NewReader(base64.NewDecoder(base64.StdEncoding, strings.NewReader(packed)))
	if err != nil {
		return Stay{}, fmt.Errorf("the addresses leaving from a server of the chain: %w", err)
	}
	var prefixes []netip.Prefix
	lines := bufio.NewScanner(io.LimitReader(unpacked, maxStayBytes))
	for lines.Scan() {
		prefix, err := netip.ParsePrefix(lines.Text())
		if err != nil {
			return Stay{}, fmt.Errorf("the addresses leaving from a server of the chain: %w", err)
		}
		prefixes = append(prefixes, prefix)
	}
	if err := lines.Err(); err != nil {
		return Stay{}, fmt.Errorf("the addresses leaving from a server of the chain: %w", err)
	}
	return StayOf(prefixes), nil
}

func StayOf(prefixes []netip.Prefix) Stay {
	ranges := make([]addressRange, 0, len(prefixes))
	for _, prefix := range prefixes {
		if prefix.IsValid() {
			ranges = append(ranges, addressRange{first: prefix.Masked().Addr(), last: lastOf(prefix)})
		}
	}
	slices.SortFunc(ranges, func(a, b addressRange) int { return a.first.Compare(b.first) })
	merged := ranges[:0]
	for _, next := range ranges {
		if count := len(merged); count > 0 && next.first.Compare(merged[count-1].last) <= 0 {
			if next.last.Compare(merged[count-1].last) > 0 {
				merged[count-1].last = next.last
			}
			continue
		}
		merged = append(merged, next)
	}
	return Stay{ranges: merged}
}

func lastOf(prefix netip.Prefix) netip.Addr {
	bytes := prefix.Masked().Addr().AsSlice()
	for bit := prefix.Bits(); bit < len(bytes)*8; bit++ {
		bytes[bit/8] |= 1 << (7 - bit%8)
	}
	last, _ := netip.AddrFromSlice(bytes)
	return last
}

func (s Stay) Empty() bool { return len(s.ranges) == 0 }

func (s Stay) Holds(address netip.Addr) bool {
	after := sort.Search(len(s.ranges), func(index int) bool { return s.ranges[index].first.Compare(address) > 0 })
	return after > 0 && s.ranges[after-1].last.Compare(address) >= 0
}
