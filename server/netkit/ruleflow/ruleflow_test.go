package ruleflow

import (
	"slices"
	"testing"
)

func TestTheNetworkAndPortsOfARule(t *testing.T) {
	for _, test := range []struct {
		network, ports string
		protocol       uint8
		ranges         []Range
	}{
		{"", "", 0, nil},
		{"tcp", "", TCP, nil},
		{"udp", "443", UDP, []Range{{443, 443}}},
		{"", "443,6881-6889", 0, []Range{{443, 443}, {6881, 6889}}},
		{"udp", "1-65535", UDP, []Range{{1, 65535}}},
		{"", "80-80", 0, []Range{{80, 80}}},
	} {
		protocol, ranges, err := Parse(test.network, test.ports)
		if err != nil {
			t.Errorf("Parse(%q, %q): %v", test.network, test.ports, err)
			continue
		}
		if protocol != test.protocol || !slices.Equal(ranges, test.ranges) || (ranges == nil) != (test.ranges == nil) {
			t.Errorf("Parse(%q, %q) = %d, %v, want %d, %v",
				test.network, test.ports, protocol, ranges, test.protocol, test.ranges)
		}
	}
}

func TestWhatDoesNotReadIsNamedInTheError(t *testing.T) {
	const ports = "are not a list of ports and ranges"
	for _, test := range []struct{ network, ports, want string }{
		{"quic", "", `the network "quic" is neither tcp nor udp`},
		{"TCP", "0", `the network "TCP" is neither tcp nor udp`},
		{"udp", "0", `the ports "0" ` + ports},
		{"udp", "65536", `the ports "65536" ` + ports},
		{"", "443, 80", `the ports "443, 80" ` + ports},
		{"", "443,", `the ports "443," ` + ports},
		{"", "6889-6881", `the ports "6889-6881" ` + ports},
		{"", "0-443", `the ports "0-443" ` + ports},
		{"", "6881-", `the ports "6881-" ` + ports},
		{"", "+443", `the ports "+443" ` + ports},
		{"", "1-2-3", `the ports "1-2-3" ` + ports},
	} {
		protocol, ranges, err := Parse(test.network, test.ports)
		if err == nil || err.Error() != test.want || protocol != 0 || ranges != nil {
			t.Errorf("Parse(%q, %q) = %d, %v, %v, want %s", test.network, test.ports, protocol, ranges, err, test.want)
		}
	}
}

func TestAPortIsWithinItsRanges(t *testing.T) {
	ranges := []Range{{443, 443}, {6881, 6889}}
	for _, test := range []struct {
		ranges []Range
		port   uint16
		want   bool
	}{
		{nil, 65535, true},
		{ranges, 443, true},
		{ranges, 6881, true},
		{ranges, 6889, true},
		{ranges, 6890, false},
		{ranges, 80, false},
	} {
		if got := Within(test.ranges, test.port); got != test.want {
			t.Errorf("Within(%v, %d) = %v, want %v", test.ranges, test.port, got, test.want)
		}
	}
}
