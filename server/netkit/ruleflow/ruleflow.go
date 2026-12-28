// Package ruleflow reads the protocol and the destination ports a traffic rule
// is held to, as the client writes them for the desktop service and for the
// Android classifier.
package ruleflow

import (
	"fmt"
	"strconv"
	"strings"
)

// The IP protocol numbers a rule names.
const (
	TCP uint8 = 6
	UDP uint8 = 17
)

// Range is a span of ports, both ends included.
type Range struct {
	From, To uint16
}

// Parse reads the `network` and `ports` keys of a rule, as `udp` and
// `443,6881-6889`. An empty network is protocol zero, and an empty list nil ranges.
func Parse(network, ports string) (uint8, []Range, error) {
	var protocol uint8
	switch network {
	case "":
	case "tcp":
		protocol = TCP
	case "udp":
		protocol = UDP
	default:
		return 0, nil, fmt.Errorf("the network %q is neither tcp nor udp", network)
	}
	ranges, err := Ports(ports)
	if err != nil {
		return 0, nil, err
	}
	return protocol, ranges, nil
}

// Ports reads the `ports` key alone.
func Ports(ports string) ([]Range, error) {
	if ports == "" {
		return nil, nil
	}
	var ranges []Range
	for written := range strings.SplitSeq(ports, ",") {
		from, to, spanned := strings.Cut(written, "-")
		if !spanned {
			to = from
		}
		first, firstRead := portOf(from)
		last, lastRead := portOf(to)
		if !firstRead || !lastRead || last < first {
			return nil, fmt.Errorf("the ports %q are not a list of ports and ranges", ports)
		}
		ranges = append(ranges, Range{From: first, To: last})
	}
	return ranges, nil
}

func portOf(written string) (uint16, bool) {
	port, err := strconv.ParseUint(written, 10, 16)
	return uint16(port), err == nil && port != 0
}

// Within answers whether [port] is in one of [ranges], which are any port when empty.
func Within(ranges []Range, port uint16) bool {
	if len(ranges) == 0 {
		return true
	}
	for _, span := range ranges {
		if port >= span.From && port <= span.To {
			return true
		}
	}
	return false
}
