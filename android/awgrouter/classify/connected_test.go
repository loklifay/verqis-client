package classify

import (
	"net/netip"
	"testing"
	"time"

	"verqis-awg-router/router"
)

const connectedPolicy = `{
  "default": "tunnel",
  "rules": [
    {"kind": "connected", "value": "192.168.0.0/16", "direction": "bypass"},
    {"kind": "connected", "value": "10.20.0.0/16", "direction": "bypass"},
    {"kind": "ip", "value": "10.0.0.0/8", "direction": "block"}
  ]
}`

// connectedTo names the networks of the process for one test and forgets them after it.
func connectedTo(t *testing.T, networks ...string) {
	t.Helper()
	prefixes := make([]netip.Prefix, 0, len(networks))
	for _, network := range networks {
		prefixes = append(prefixes, netip.MustParsePrefix(network))
	}
	SetConnected(prefixes)
	t.Cleanup(func() { connectedNetworks.Store(nil) })
}

func TestAConnectedRuleHoldsOnlyInsideTheNetworksNamed(t *testing.T) {
	rules := parsed(t, connectedPolicy)
	connectedTo(t, "192.168.1.0/24")

	got, matched := rules.MatchAddress(netip.MustParseAddr("192.168.1.23"))
	if !matched || got != router.DirectionDirect {
		t.Errorf("an address of the network = %v (matched %v), want past the tunnel", got, matched)
	}
	if _, matched := rules.MatchAddress(netip.MustParseAddr("192.168.2.23")); matched {
		t.Error("an address of the range on no network the device stands on was matched")
	}
}

func TestNoConnectedRuleHoldsBeforeTheNetworksAreNamed(t *testing.T) {
	rules := parsed(t, connectedPolicy)
	t.Cleanup(func() { connectedNetworks.Store(nil) })
	connectedNetworks.Store(nil)

	if _, matched := rules.MatchAddress(netip.MustParseAddr("192.168.1.23")); matched {
		t.Error("a connected rule held with no network named")
	}
}

func TestAConnectedRuleThatDoesNotHoldLeavesTheAddressToTheNextRule(t *testing.T) {
	rules := parsed(t, connectedPolicy)
	address := netip.MustParseAddr("10.20.5.5")

	connectedTo(t)
	if got, _ := rules.MatchAddress(address); got != router.DirectionBlock {
		t.Errorf("off the network = %v, want the wider rule's block", got)
	}
	connectedTo(t, "10.20.5.0/24")
	if got, _ := rules.MatchAddress(address); got != router.DirectionDirect {
		t.Errorf("on the network = %v, want past the tunnel", got)
	}
}

func TestAConnectedRuleIsExplainedAsAnAddressRule(t *testing.T) {
	rules := parsed(t, connectedPolicy)
	connectedTo(t, "192.168.1.0/24")

	matched, found := rules.MatchAddressRule(netip.MustParseAddr("192.168.1.23"))
	if !found || matched.Rule.Kind != KindIP || matched.Rule.Value != "192.168.0.0/16" {
		t.Errorf("explained by %+v (found %v), want the ip rule 192.168.0.0/16", matched.Rule, found)
	}
}

func TestANewNetworkJudgesTheNamesOfAnAddressAgain(t *testing.T) {
	classifier := NewClassifier(parsed(t, `{
	  "default": "tunnel",
	  "rules": [
	    {"kind": "connected", "value": "192.168.0.0/16", "direction": "bypass"},
	    {"kind": "domain", "value": "printer.example", "direction": "tunnel"}
	  ]
	}`), nil, nil, nil)
	address := netip.MustParseAddr("192.168.1.23")
	connectedTo(t)
	classifier.names.Observe(classifier.names.Network(), []Observation{
		{Name: "nas.example", Address: address, TTL: time.Minute},
		{Name: "printer.example", Address: address, TTL: time.Minute},
	})
	if _, known := classifier.names.Lookup(address); !known {
		t.Fatal("two names going the same way left the address without one")
	}

	connectedTo(t, "192.168.1.0/24")
	classifier.ConnectedChanged()

	if name, known := classifier.names.Lookup(address); known {
		t.Errorf("the address still answers with %q after its names parted", name)
	}
}
