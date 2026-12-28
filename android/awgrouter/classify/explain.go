package classify

import (
	"net/netip"

	"verqis-awg-router/router"
)

// Why a flow went where it went.
const (
	ReasonRule     = "rule"
	ReasonDefault  = "default"
	ReasonResolver = "resolver"

	// The tunnel's own network, named by [Explanation.Prefix].
	ReasonTunnelSubnet = "tunnelSubnet"
)

// Explanation is what the classifier does with a flow to one address, and the
// part of the policy that made it so.
type Explanation struct {
	// Empty where only a name was asked about.
	Address   string `json:"address,omitempty"`
	Direction string `json:"direction"`
	Reason    string `json:"reason"`
	Rule      *Rule  `json:"rule,omitempty"`
	Prefix    string `json:"prefix,omitempty"`

	// The name is on the list this session learned to write with the bypass,
	// which is what turned a plain bypass into the written one.
	Learned bool `json:"learned,omitempty"`

	// The site kept dying past the tunnel and this session moved it inside.
	Moved bool `json:"moved,omitempty"`
}

// Explain answers what a flow named [name] to each of [addresses] would take by the
// steps of [Classifier.Decide], or by the one given alone. No rule held to a protocol
// or ports answers, and the map of names is not read, as reading counts as a use.
func (c *Classifier) Explain(name string, addresses []netip.Addr) []Explanation {
	if len(addresses) == 0 {
		return []Explanation{c.explainName(name)}
	}
	explanations := make([]Explanation, 0, len(addresses))
	for _, address := range addresses {
		explanation := c.explainAddress(name, address.Unmap())
		explanation.Address = address.Unmap().String()
		explanations = append(explanations, explanation)
	}
	return explanations
}

func (c *Classifier) explainName(name string) Explanation {
	rules := c.rules.Load()
	if matched, found := rules.MatchRule(name); found {
		return c.learned(name, netip.Addr{}, ruled(matched))
	}
	return c.learned(name, netip.Addr{}, Explanation{
		Direction: wordOf(rules.Default),
		Reason:    ReasonDefault,
	})
}

func (c *Classifier) explainAddress(name string, target netip.Addr) Explanation {
	rules := c.rules.Load()
	if c.local != nil && c.local.Owns(target) {
		return Explanation{Direction: wordOf(router.DirectionLocal), Reason: ReasonResolver}
	}
	if name != "" {
		if matched, found := rules.MatchRule(name); found {
			return c.learned(name, target, ruled(matched))
		}
	}
	if matched, found := rules.MatchAddressRule(target); found {
		return c.learned(name, target, ruled(matched))
	}
	return c.learned(name, target, Explanation{
		Direction: wordOf(rules.Default),
		Reason:    ReasonDefault,
	})
}

// learned is the upgrade [Classifier.resolve] makes. A stream to [target] is
// explained, as streams are what learn, and with no address a name learned on any path.
func (c *Classifier) learned(name string, target netip.Addr, explanation Explanation) Explanation {
	if directionOf(explanation.Direction, router.DirectionTunnel).PastTheTunnel() && c.movesIntoTunnel(name, target, Traffic{}) {
		explanation.Direction = wordOf(router.DirectionTunnel)
		explanation.Moved = true
		return explanation
	}
	if name == "" || explanation.Direction != wordOf(router.DirectionDirect) {
		return explanation
	}
	learned := c.auto.Learned(name)
	if path, known := PathOf(target, router.ProtocolTCP); known {
		_, learned = c.auto.Rung(name, path)
	}
	if learned {
		explanation.Direction = wordOf(router.DirectionDirectDPI)
		explanation.Learned = true
	}
	return explanation
}

func ruled(matched Match) Explanation {
	rule := matched.Rule
	rule.Direction = wordOf(matched.Direction)
	if rule.Origin == OriginTunnelSubnet {
		return Explanation{Direction: rule.Direction, Reason: ReasonTunnelSubnet, Prefix: rule.Value}
	}
	return Explanation{
		Direction: rule.Direction,
		Reason:    ReasonRule,
		Rule:      &rule,
	}
}
