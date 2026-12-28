package classify

import (
	"net/netip"

	"verqis.local/netkit/nameindex"
	"verqis.local/netkit/ruleflow"

	"verqis-awg-router/router"
)

// Traffic is what a rule held to a protocol or ports is asked about. Without a port it
// asks about a name or an address alone, which a held rule never answers.
type Traffic struct {
	Protocol uint8
	Port     uint16
}

func streamTo(target netip.AddrPort) Traffic {
	return Traffic{Protocol: router.ProtocolTCP, Port: target.Port()}
}

// flows answers false for an echo too, whose identifier stands where a port would.
func (t Traffic) flows() bool {
	return t.Port != 0 && (t.Protocol == router.ProtocolTCP || t.Protocol == router.ProtocolUDP)
}

// condition holds a rule to part of its value's flows: a protocol, ports or both.
type condition struct {
	protocol uint8
	ranges   []ruleflow.Range
}

func (c *condition) holds(traffic Traffic) bool {
	if !traffic.flows() || c.protocol != 0 && c.protocol != traffic.Protocol {
		return false
	}
	return ruleflow.Within(c.ranges, traffic.Port)
}

// conditionOf reads the network and ports of one rule, and answers nil for a plain rule.
func conditionOf(network, ports string) (*condition, error) {
	protocol, ranges, err := ruleflow.Parse(network, ports)
	if err != nil || protocol == 0 && len(ranges) == 0 {
		return nil, err
	}
	return &condition{protocol: protocol, ranges: ranges}, nil
}

// value is what a held rule stands by among the plain ones.
func (m Match) value() nameindex.Value {
	switch m.Rule.Kind {
	case KindDomain:
		return nameindex.Value{By: nameindex.ByName, Text: m.Rule.Value}
	case KindZone:
		return nameindex.Value{By: nameindex.ByZone, Text: m.Rule.Value}
	case KindGeosite:
		return nameindex.Value{By: nameindex.ByCategory, Text: categoryKey(m.Rule)}
	}
	return nameindex.Value{By: nameindex.ByPattern, Text: m.Rule.Value}
}

// heldNames finds the most specific held name rule of a flow in the order
// [nameindex] walks. A value keeps every rule written for it, first written first.
type heldNames struct {
	lists nameindex.Lists[Match]

	// Where each expression and category stands among the others, by the first rule written with it.
	ranks map[string]int
}

func (h *heldNames) add(matched Match) {
	if matched.Rule.Kind == KindDomain {
		h.lists.AddName(matched.Rule.Value, matched)
	} else {
		h.lists.AddZone(matched.Rule.Value, matched)
	}
}

// addPattern answers false for a pattern RE2 refuses.
func (h *heldNames) addPattern(matched Match, rank int) bool {
	return h.lists.AddPattern(matched.Rule.Value, rank, matched)
}

func (h *heldNames) match(name string, traffic Traffic) (Match, bool) {
	return h.lists.First(name, func(rule Match) bool { return rule.when.holds(traffic) })
}
