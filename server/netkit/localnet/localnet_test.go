package localnet

import (
	"net/netip"
	"slices"
	"testing"
)

func prefixes(texts ...string) []netip.Prefix {
	parsed := make([]netip.Prefix, 0, len(texts))
	for _, text := range texts {
		parsed = append(parsed, netip.MustParsePrefix(text))
	}
	return parsed
}

func TestACandidateIsNarrowedToTheSubnetsItMeets(t *testing.T) {
	candidates := prefixes("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "fc00::/7")

	for _, test := range []struct {
		name      string
		connected []netip.Prefix
		want      []netip.Prefix
	}{
		{"a home network", prefixes("192.168.1.0/24"), prefixes("192.168.1.0/24")},
		{"a network wider than the candidate", prefixes("192.168.0.0/15"), prefixes("192.168.0.0/16")},
		{"the candidate itself", prefixes("10.0.0.0/8"), prefixes("10.0.0.0/8")},
		{"two networks of one candidate", prefixes("10.20.0.0/16", "10.0.5.0/24"), prefixes("10.0.5.0/24", "10.20.0.0/16")},
		{"a unique-local network", prefixes("fd12:3456::/64"), prefixes("fd12:3456::/64")},
		{"a public network", prefixes("203.0.113.0/24", "2001:db8::/64"), nil},
		{"no network", nil, nil},
	} {
		t.Run(test.name, func(t *testing.T) {
			if got := Narrow(candidates, test.connected); !slices.Equal(got, test.want) {
				t.Errorf("Narrow() = %v, want %v", got, test.want)
			}
		})
	}
}

func TestACandidateInsideASubnetStaysItself(t *testing.T) {
	got := Narrow(prefixes("10.20.5.0/24"), prefixes("10.20.0.0/16"))

	if want := prefixes("10.20.5.0/24"); !slices.Equal(got, want) {
		t.Errorf("Narrow() = %v, want %v", got, want)
	}
}

func TestASubnetOfTheOtherFamilyNarrowsNothing(t *testing.T) {
	if got := Narrow(prefixes("::/0"), prefixes("10.0.0.0/8")); got != nil {
		t.Errorf("Narrow() = %v, want nothing", got)
	}
}

func TestTwoAdaptersOnOneSubnetGiveItOnce(t *testing.T) {
	got := Narrow(prefixes("192.168.0.0/16"), prefixes("192.168.1.0/24", "192.168.1.0/24"))

	if want := prefixes("192.168.1.0/24"); !slices.Equal(got, want) {
		t.Errorf("Narrow() = %v, want %v", got, want)
	}
}

func TestTheSubnetsAreTheAddressesMaskedToTheirOnLinkLength(t *testing.T) {
	got := Subnets(prefixes(
		"192.168.1.23/24",
		"2001:db8:1:2::abcd/64",
		"2001:db8:1:2::1234/64",
		"10.8.0.5/32",
		"::ffff:172.20.3.4/112",
	))

	want := prefixes("10.8.0.5/32", "172.20.0.0/16", "192.168.1.0/24", "2001:db8:1:2::/64")
	if !slices.Equal(got, want) {
		t.Errorf("Subnets() = %v, want %v", got, want)
	}
}

func TestAnAddressEveryAdapterHasIsNoNetwork(t *testing.T) {
	got := Subnets(prefixes(
		"127.0.0.1/8",
		"::1/128",
		"169.254.10.20/16",
		"fe80::1/64",
		"0.0.0.0/0",
		"192.168.1.5/0",
	))

	if len(got) != 0 {
		t.Errorf("Subnets() = %v, want none", got)
	}
}
