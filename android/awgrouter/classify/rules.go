// Package classify turns a destination into a name and a name into a direction.
// The name comes from DNS answers, else from the first bytes of the flow (QUIC
// Initial, TLS ClientHello, HTTP request). An unnamed flow takes the default and is logged.
package classify

import (
	"encoding/json"
	"fmt"
	"net/netip"
	"strings"

	"verqis.local/netkit/dnsrecord"
	"verqis.local/netkit/geotable"
	"verqis.local/netkit/nameindex"
	"verqis.local/netkit/rulelist"

	"verqis-awg-router/geoip"
	"verqis-awg-router/router"
	"verqis.local/dpi"
)

type Kind string

const (
	KindDomain Kind = "domain"
	KindZone   Kind = "zone"

	// A country of `geoip.dat`, turned into ranges here and looked up per flow
	// instead of becoming routes on the interface.
	KindGeoIP Kind = "geoip"

	// A pattern over the whole name. It cannot be indexed, so it is walked only when the maps missed.
	KindRegex Kind = "regex"

	// An address rule reaches the classifier only on Android: an address list on
	// the interface would hide what it leaves out from the flow classifier, so
	// the interface carries everything and the policy travels whole.
	KindIP Kind = "ip"

	// An address rule that holds only inside a network [SetConnected] named,
	// such as the private ranges of the LAN bypass.
	KindConnected Kind = "connected"

	// The names and zones of a [rulelist] file, valued by the SHA-256 of its bytes.
	KindList Kind = "list"

	// A category of `geosite.dat`, whose names are asked after every other rule about a name.
	KindGeosite Kind = "geosite"
)

type Rule struct {
	Kind      Kind   `json:"kind"`
	Value     string `json:"value"`
	Direction string `json:"direction"`

	// The entry of [Policy.Strategies] this rule's flows are written with, or empty for the session's own.
	Profile string `json:"profile,omitempty"`

	// The digest of the subscription provider's table a [KindGeoIP] or [KindGeosite]
	// rule reads, empty for the device's own.
	Table string `json:"table,omitempty"`

	// [OriginTunnelSubnet] marks the rule the client adds for the tunnel's own network.
	Origin string `json:"origin,omitempty"`
}

// writtenRule is a rule as the client writes it. The condition is kept apart
// from [Rule] so that a lookup of a plain rule copies nothing more.
type writtenRule struct {
	Rule

	// Network holds the rule to "tcp" or "udp", and empty to both.
	Network string `json:"network,omitempty"`

	// Ports holds the rule to destination ports written as `443,6881-6889`, and empty to any.
	Ports string `json:"ports,omitempty"`
}

// OriginTunnelSubnet is the tunnel's own network, kept in it under the LAN bypass.
const OriginTunnelSubnet = "tunnelSubnet"

// OriginLocalNetwork is a network the LAN bypass leaves to the device's own.
const OriginLocalNetwork = "localNetwork"

// Policy is the name half of the client policy as Kotlin hands it over: the
// same rules the desktop resolver watches for, in the same punycode.
type Policy struct {
	Default string        `json:"default"`
	Rules   []writtenRule `json:"rules"`

	// Where the device's country table is, empty without a `geoip` rule.
	GeoIPPath string `json:"geoipPath"`

	// Where each subscription provider's table is, by the digest a `geoip` rule names it with.
	GeoIPTables map[string]string `json:"geoipTables"`

	// The same two for the `geosite` rules.
	GeositePath   string            `json:"geositePath"`
	GeositeTables map[string]string `json:"geositeTables"`

	// Where each list a `list` rule names is, by its digest.
	RuleLists map[string]string `json:"ruleLists"`

	// How the flows of the bypass direction are written.
	DPI json.RawMessage `json:"dpi,omitempty"`

	// The strategies a rule may name instead of the one above, one per service
	// that needs its own.
	Strategies map[string]json.RawMessage `json:"dpiStrategies,omitempty"`

	// How a nameless datagram past the tunnel is written, chosen by the shape of
	// its first datagram. A voice call's address came from a gateway, not DNS.
	Content []ContentDoc `json:"dpiContent,omitempty"`

	// Whether flows to a blocked Telegram datacenter are bridged over a
	// WebSocket. Telegram is reached by address, so this is a switch of its own.
	TelegramRelay bool `json:"telegramRelay,omitempty"`

	// The base domains of Cloudflare-fronted Telegram endpoints, tried before the direct one.
	TelegramFronting []string `json:"telegramFronting,omitempty"`

	// Hosts of Cloudflare Workers that open the datacenter themselves, tried
	// after [Policy.TelegramFronting].
	TelegramWorkers []string `json:"telegramWorkers,omitempty"`

	// Fronted base domains a community shares, tried after the person's own.
	TelegramCommunity []string `json:"telegramCommunity,omitempty"`

	// The sets the automatic climb walks, cheapest first. Without it a learned
	// name is written with [Policy.DPI].
	Climb []json.RawMessage `json:"dpiClimb,omitempty"`

	// ClimbMarks names each set of [Policy.Climb], rung by rung.
	ClimbMarks []string `json:"dpiClimbMarks,omitempty"`

	// The names this device learned to write with the bypass, whose presence
	// also requests further learning. Absent means no list, which differs from an
	// empty one, hence the pointer.
	Auto *AutoPolicy `json:"auto,omitempty"`

	// How the resolvers of the session are reached. Nothing here acts on it.
	DNSTransport string `json:"dnsTransport,omitempty"`

	// TunnelOnlyDNS forbids asking a resolver past the tunnel, even when every
	// one inside it is silent.
	TunnelOnlyDNS bool `json:"tunnelOnlyDns,omitempty"`

	// PlainDNSNames are zones the server catches only in a plain query inside the
	// tunnel, whatever the transport. Each covers the names under it.
	PlainDNSNames []string `json:"plainDnsNames,omitempty"`

	// ResolverRules name the resolver some names are asked at.
	ResolverRules []ResolverRule `json:"resolverRules,omitempty"`

	// ResolveBypassLocally asks a name that leaves past the tunnel at the network's resolver.
	ResolveBypassLocally bool `json:"resolveBypassLocally,omitempty"`

	// LocalNames asks the zones only the local network answers for at its resolver.
	LocalNames bool `json:"localNames,omitempty"`

	// DNSRecords are the names the session answers itself. Nothing here acts on them.
	DNSRecords []dnsrecord.Record `json:"dnsRecords,omitempty"`

	// PlainResolvers are refused every encrypted transport: public ones the system
	// would move all its names to, past the server's own resolver beside them.
	PlainResolvers []string `json:"plainResolvers,omitempty"`

	// STUNInTunnel sends a STUN binding request the rules sent past the tunnel
	// into it instead, so a page in the tunnel cannot learn the device's own
	// address through WebRTC.
	STUNInTunnel bool `json:"stunInTunnel,omitempty"`

	// StalledToTunnel sends a site that keeps dying past the tunnel into it, see [StalledList].
	StalledToTunnel bool `json:"stalledToTunnel,omitempty"`
}

// AutoPolicy is the learned half of the policy: names rather than rules.
type AutoPolicy struct {
	Names []AutoName `json:"names"`
}

// ContentDoc is one content rule as the client writes it: a shape and the name
// of the strategy the datagram in front of it is written with.
type ContentDoc struct {
	Match   string `json:"match"`
	Profile string `json:"profile,omitempty"`
}

// Rules is a policy that has been checked and canonicalised once.
//
// [Rules.List] keeps the name rules in the written order, and the index beside
// it holds the same rules keyed for lookup.
type Rules struct {
	Default  router.Direction
	List     []Rule
	Prefixes []Prefix

	// Strategy is what the flows of [router.DirectionDirectDPI] are written
	// with. Empty means the direction behaves like the plain direct one.
	Strategy dpi.Strategy

	// Climb is the sets a learned name moves through, cheapest first. Empty is a
	// session with one set.
	Climb []dpi.Strategy

	// ClimbMarks names the sets of [Rules.Climb], so a learned rung follows its
	// set when the climb is reordered. Empty unless one per set was sent.
	ClimbMarks []string

	// Profiles are the strategies a rule may name instead of [Strategy], keyed as the client wrote them.
	profiles map[string]dpi.Strategy

	// Content is how a nameless datagram past the tunnel is written, by its shape.
	content []contentRule

	// TelegramRelay is whether flows to a blocked Telegram datacenter are
	// bridged over a WebSocket.
	TelegramRelay bool

	// TelegramFronting are the Cloudflare-fronted base domains the relay tries
	// before the direct endpoint.
	TelegramFronting []string

	// TelegramWorkers and TelegramCommunity follow it, in that order.
	TelegramWorkers   []string
	TelegramCommunity []string

	// Auto is the learned list the client sent, or nil. It is carried through
	// because what is learned belongs to a running session.
	Auto *AutoPolicy

	// DNSTransport is the word the client chose for reaching its resolvers,
	// carried through to the resolver.
	DNSTransport string

	// TunnelOnlyDNS is [Policy.TunnelOnlyDNS], carried through to the resolver.
	TunnelOnlyDNS bool

	// PlainDNSNames is [Policy.PlainDNSNames], carried through to the resolver.
	PlainDNSNames []string

	// ResolveBypassLocally and LocalNames are the policy's, never set under [Rules.TunnelOnlyDNS].
	ResolveBypassLocally bool
	LocalNames           bool

	resolvers nameindex.Index[ResolverRule]

	// DNSRecords is [Policy.DNSRecords], carried through to the resolver.
	DNSRecords dnsrecord.Records

	plainResolvers map[netip.Addr]struct{}

	// STUNInTunnel is [Policy.STUNInTunnel].
	STUNInTunnel bool

	// StalledToTunnel is [Policy.StalledToTunnel].
	StalledToTunnel bool

	names nameindex.Index[Match]

	// The name rules held to a protocol or ports, nil so a policy without one asks nothing more.
	held *heldNames

	// The country rules by table and code, in the written order.
	countries map[country][]Match

	// Why the rules dropped for an unreadable condition were dropped.
	unread []error

	// Whether anything in this policy points into the tunnel. A session without one is refused it.
	needsTunnel bool

	refusesNames bool
	tunnelsNames bool

	// The countries the policy named, read once when the session comes up.
	geo geoip.Tables
}

type Prefix struct {
	Prefix    netip.Prefix
	Direction router.Direction

	// Connected is a [KindConnected] rule.
	Connected bool

	// Origin is the rule's [Rule.Origin].
	Origin string

	when *condition
}

// Match is one rule of the policy together with what it decides.
type Match struct {
	Rule      Rule
	Direction router.Direction

	// Nil for a plain rule.
	when *condition
}

type country struct {
	table string
	code  string
}

// ParseRules reads the policy document. An unreadable one is an error, so no rule silently stops applying.
func ParseRules(document string) (Rules, error) {
	var policy Policy
	if err := json.Unmarshal([]byte(document), &policy); err != nil {
		return Rules{}, fmt.Errorf("the traffic policy is not readable: %w", err)
	}

	strategy, err := dpi.ParseStrategy(policy.DPI)
	if err != nil {
		return Rules{}, fmt.Errorf("the DPI bypass strategy is not readable: %w", err)
	}

	climb := make([]dpi.Strategy, 0, len(policy.Climb))
	for index, document := range policy.Climb {
		rung, err := dpi.ParseStrategy(document)
		if err != nil {
			return Rules{}, fmt.Errorf("set %d of the DPI climb is not readable: %w", index, err)
		}
		climb = append(climb, rung)
	}

	profiles := make(map[string]dpi.Strategy, len(policy.Strategies))
	for name, document := range policy.Strategies {
		profile, err := dpi.ParseStrategy(document)
		if err != nil {
			return Rules{}, fmt.Errorf("the DPI strategy %q is not readable: %w", name, err)
		}
		profiles[name] = profile
	}

	content := make([]contentRule, 0, len(policy.Content))
	for _, document := range policy.Content {
		kind, known := contentKinds[strings.ToLower(strings.TrimSpace(document.Match))]
		if !known {
			return Rules{}, fmt.Errorf("the DPI content matcher %q is not one this router knows", document.Match)
		}
		profile := strategy
		if document.Profile != "" {
			named, ok := profiles[document.Profile]
			if !ok {
				return Rules{}, fmt.Errorf("the DPI content rule names an unknown strategy %q", document.Profile)
			}
			profile = named
		}
		content = append(content, contentRule{kind: kind, strategy: profile})
	}

	rules := Rules{
		Default:           directionOf(policy.Default, router.DirectionTunnel),
		Strategy:          strategy,
		Climb:             climb,
		ClimbMarks:        climbMarks(policy.ClimbMarks, len(climb)),
		profiles:          profiles,
		content:           content,
		TelegramRelay:     policy.TelegramRelay,
		TelegramFronting:  policy.TelegramFronting,
		TelegramWorkers:   policy.TelegramWorkers,
		TelegramCommunity: policy.TelegramCommunity,
		Auto:              policy.Auto,
		DNSTransport:      policy.DNSTransport,
		TunnelOnlyDNS:     policy.TunnelOnlyDNS,
		PlainDNSNames:     policy.PlainDNSNames,
		DNSRecords:        dnsrecord.New(policy.DNSRecords),
		STUNInTunnel:      policy.STUNInTunnel,
		StalledToTunnel:   policy.StalledToTunnel,
		countries:         map[country][]Match{},
	}
	rules.ResolveBypassLocally = policy.ResolveBypassLocally && !policy.TunnelOnlyDNS
	rules.LocalNames = policy.LocalNames && !policy.TunnelOnlyDNS
	rules.readResolvers(policy.ResolverRules)
	rules.readPlainResolvers(policy.PlainResolvers)
	rules.needsTunnel = rules.Default == router.DirectionTunnel
	var countries []geoip.Wanted
	var lists []Match
	categories := map[string][]Match{}
	ranks := map[string]int{}
	for _, written := range policy.Rules {
		rule := written.Rule
		// A condition left unread would widen the rule to every flow, so the rule goes instead.
		when, err := conditionOf(written.Network, written.Ports)
		if err != nil {
			rules.unread = append(rules.unread, fmt.Errorf("a %s rule was dropped: %w", rule.Kind, err))
			continue
		}
		switch rule.Kind {
		case KindDomain, KindZone:
			value := canonical(rule.Value)
			if value == "" {
				continue
			}
			kept := Rule{
				Kind:      rule.Kind,
				Value:     value,
				Direction: rule.Direction,
				Profile:   rule.Profile,
			}
			rules.List = append(rules.List, kept)
			matched := Match{Rule: kept, Direction: rules.direction(rule.Direction), when: when}
			rules.confine(matched.Direction)
			switch {
			case when != nil:
				rules.heldNames().add(matched)
			case rule.Kind == KindDomain:
				rules.names.AddName(value, matched)
			default:
				rules.names.AddZone(value, matched)
			}

		case KindRegex:
			rank, ranked := ranks[rule.Value]
			if !ranked {
				rank = len(ranks)
			}
			matched := Match{Rule: rule, Direction: directionOf(rule.Direction, rules.Default), when: when}
			// A pattern RE2 refuses is dropped, as the client checks the shared subset before storing it.
			if when == nil && rules.names.AddPattern(rule.Value, rank, matched) ||
				when != nil && rules.heldNames().addPattern(matched, rank) {
				ranks[rule.Value] = rank
				rules.direction(rule.Direction)
				rules.confine(matched.Direction)
				rules.List = append(rules.List, rule)
			}

		case KindIP, KindConnected:
			prefix, err := netip.ParsePrefix(rule.Value)
			if err != nil {
				continue
			}
			rules.Prefixes = append(rules.Prefixes, Prefix{
				Prefix:    prefix.Masked(),
				Direction: rules.direction(rule.Direction),
				Connected: rule.Kind == KindConnected,
				Origin:    rule.Origin,
				when:      when,
			})

		case KindList:
			if when != nil {
				rules.unread = append(rules.unread, fmt.Errorf("a list rule was dropped: a list is held to no network or ports"))
				continue
			}
			kept := Rule{Kind: KindList, Value: rule.Value, Direction: rule.Direction, Profile: rule.Profile}
			rules.List = append(rules.List, kept)
			matched := Match{Rule: kept, Direction: rules.direction(rule.Direction)}
			rules.confine(matched.Direction)
			lists = append(lists, matched)

		case KindGeosite:
			code := strings.ToLower(strings.TrimSpace(rule.Value))
			if code == "" {
				continue
			}
			kept := Rule{
				Kind: KindGeosite, Value: code, Direction: rule.Direction, Profile: rule.Profile, Table: rule.Table,
			}
			if _, ranked := ranks[categoryKey(kept)]; !ranked {
				ranks[categoryKey(kept)] = len(ranks)
			}
			rules.List = append(rules.List, kept)
			matched := Match{Rule: kept, Direction: rules.direction(rule.Direction), when: when}
			rules.confine(matched.Direction)
			if when != nil {
				rules.heldNames()
			}
			categories[rule.Table] = append(categories[rule.Table], matched)

		// Not in [Rules.List], which is the name half, so countries alone raise no slow path.
		case KindGeoIP:
			code := strings.ToLower(strings.TrimSpace(rule.Value))
			if code == "" {
				continue
			}
			countries = append(countries, geoip.Wanted{
				Table:     rule.Table,
				Code:      code,
				Direction: rule.Direction,
			})
			key := country{table: rule.Table, code: code}
			rules.countries[key] = append(rules.countries[key], Match{
				Rule: Rule{
					Kind:      KindGeoIP,
					Value:     code,
					Direction: rule.Direction,
					Table:     rule.Table,
				},
				Direction: rules.direction(rule.Direction),
				when:      when,
			})
		}
	}

	if rules.held != nil {
		rules.held.ranks = ranks
	}

	// A list that cannot be read fails the start, as a dropped list into the tunnel would send its names past it.
	for _, matched := range lists {
		path := policy.RuleLists[matched.Rule.Value]
		if path == "" {
			return Rules{}, fmt.Errorf("the rule list %s was given no file to read", matched.Rule.Value)
		}
		set, err := rulelist.Load(path, matched.Rule.Value)
		if err != nil {
			return Rules{}, fmt.Errorf("the rule list %s is not readable: %w", matched.Rule.Value, err)
		}
		rules.names.AddSet(set, matched)
	}

	for table, wanted := range categories {
		if err := rules.readCategories(policy, table, wanted, ranks); err != nil {
			return Rules{}, err
		}
	}

	// A country missing from the trimmed table matches nothing, but an unreadable table fails the start.
	if len(countries) > 0 {
		tables, err := geoip.LoadTables(countries, func(table string) (string, error) {
			path := policy.GeoIPPath
			if table != "" {
				path = policy.GeoIPTables[table]
			}
			if path == "" {
				return "", fmt.Errorf("a geoip rule was given no table to read")
			}
			return path, nil
		})
		if err != nil {
			return Rules{}, err
		}
		rules.geo = tables
	}
	return rules, nil
}

// readCategories keeps the [wanted] categories of one table. One missing from the trimmed table
// holds no name, but an unreadable table fails the start, as a dropped rule would send its names the default way.
func (r *Rules) readCategories(policy Policy, table string, wanted []Match, ranks map[string]int) error {
	path := policy.GeositePath
	if table != "" {
		path = policy.GeositeTables[table]
	}
	if path == "" {
		return fmt.Errorf("a geosite rule was given no table to read")
	}
	codes := make([]string, 0, len(wanted))
	for _, matched := range wanted {
		codes = append(codes, matched.Rule.Value)
	}
	found, err := geotable.LoadCategories(path, codes)
	if err != nil {
		return err
	}
	for _, matched := range wanted {
		key, category := categoryKey(matched.Rule), found[matched.Rule.Value]
		if matched.when != nil {
			r.held.lists.AddCategory(key, category, ranks[key], matched)
		} else {
			r.names.AddCategory(key, category, ranks[key], matched)
		}
	}
	return nil
}

// categoryKey tells a category from an expression, beside which it is ranked, and from its namesake in another table.
func categoryKey(rule Rule) string { return "geosite:" + rule.Table + ":" + rule.Value }

func (r *Rules) heldNames() *heldNames {
	if r.held == nil {
		r.held = &heldNames{}
	}
	return r.held
}

// direction reads what one rule says, and remembers a policy that points into
// the tunnel on the way past.
func (r *Rules) direction(name string) router.Direction {
	chosen := directionOf(name, r.Default)
	if chosen == router.DirectionTunnel {
		r.needsTunnel = true
	}
	return chosen
}

func (r *Rules) confine(direction router.Direction) {
	switch direction {
	case router.DirectionBlock:
		r.refusesNames = true
	case router.DirectionTunnel:
		r.tunnelsNames = true
	}
}

// Confines answers whether a flow whose name went unread could break a rule by
// taking [direction].
func (r Rules) Confines(direction router.Direction) bool {
	switch direction {
	case router.DirectionBlock:
		return false
	case router.DirectionTunnel:
		return r.refusesNames
	}
	return r.refusesNames || r.tunnelsNames
}

// NeedsTunnel is whether acting on this policy needs a tunnel: its default
// points into one, or a rule does.
func (r Rules) NeedsTunnel() bool { return r.needsTunnel }

// Empty asks whether any rule is about a name. Address rules never need a hold
// or a terminated connection, so they do not count.
func (r Rules) Empty() bool { return len(r.List) == 0 }

// Match answers where a name goes, and whether any rule said so. The most
// specific rule wins (`ads.example.ru` beats `ru`), and patterns come last.
func (r Rules) Match(name string) (router.Direction, bool) {
	if matched, found := r.MatchRule(name); found {
		return matched.Direction, true
	}
	return r.Default, false
}

// MatchRule is [Rules.Match] that also says which rule answered. It asks
// without a flow, so a rule held to a protocol or ports never answers.
func (r Rules) MatchRule(name string) (Match, bool) {
	return r.names.Match(name)
}

// MatchFlowRule is [Rules.MatchRule] for one flow. A held rule that holds the
// flow is a candidate beside the plain ones and wins only at an equal value.
func (r *Rules) MatchFlowRule(name string, traffic Traffic) (Match, bool) {
	if r.held == nil || !traffic.flows() {
		return r.names.Match(name)
	}
	plain, by, found := r.names.Find(name)
	held, heldFound := r.held.match(canonical(name), traffic)
	if heldFound && (!found || held.value().Outranks(by, r.held.ranks)) {
		return held, true
	}
	return plain, found
}

// ProfileFor answers the strategy the rule of a name's flow named, and whether it named one.
func (r Rules) ProfileFor(name string, traffic Traffic) (dpi.Strategy, bool) {
	if name == "" || len(r.profiles) == 0 {
		return dpi.Strategy{}, false
	}
	matched, found := r.MatchFlowRule(name, traffic)
	if !found || matched.Rule.Profile == "" {
		return dpi.Strategy{}, false
	}
	strategy, ok := r.profiles[matched.Rule.Profile]
	return strategy, ok
}

// MatchContent answers the strategy for a nameless datagram past the tunnel,
// chosen by its own shape, and false when nothing matched.
func (r Rules) MatchContent(payload []byte) (dpi.Strategy, bool) {
	for _, rule := range r.content {
		if rule.kind.match(payload) {
			return rule.strategy, true
		}
	}
	return dpi.Strategy{}, false
}

// MatchAddress answers where an address goes, longest prefix first. It is asked
// after the name, as the desktop resolves.
func (r Rules) MatchAddress(address netip.Addr) (router.Direction, bool) {
	if matched, found := r.MatchAddressRule(address); found {
		return matched.Direction, true
	}
	return r.Default, false
}

// MatchAddressRule is [Rules.MatchAddress] that also says which rule answered:
// the prefix as it was written, or the country the address belongs to. It asks
// without a flow, as [Rules.MatchRule] does.
func (r Rules) MatchAddressRule(address netip.Addr) (Match, bool) {
	return r.MatchAddressFlowRule(address, Traffic{})
}

// MatchAddressFlowRule is [Rules.MatchAddressRule] for one flow, held rules
// taking part as in [Rules.MatchFlowRule].
func (r *Rules) MatchAddressFlowRule(address netip.Addr, traffic Traffic) (Match, bool) {
	unmapped := address.Unmap()
	best, bestHeld := -1, false
	var matched Match

	for _, rule := range r.Prefixes {
		held := rule.when != nil
		if !rule.Prefix.Contains(unmapped) || held && !rule.when.holds(traffic) {
			continue
		}
		// Two prefixes of one length that both contain the address are one value.
		if bits := rule.Prefix.Bits(); bits < best || bits == best && (bestHeld || !held) {
			continue
		}
		if rule.Connected && !connectedHolds(unmapped) {
			continue
		}
		best, bestHeld = rule.Prefix.Bits(), held
		// The client knows no connected kind and tells a local network by its value.
		matched = Match{
			Rule:      Rule{Kind: KindIP, Value: rule.Prefix.String(), Origin: rule.Origin},
			Direction: rule.Direction,
			when:      rule.when,
		}
	}
	if best >= 0 {
		return matched, true
	}

	// A country is asked last, as a prefix written by hand is more specific.
	for _, table := range r.geo {
		for code := range table.Set.Countries(unmapped) {
			if matched, found := pick(r.countries[country{table: table.Name, code: code}], traffic); found {
				return matched, true
			}
		}
	}
	return Match{}, false
}

// pick answers the first held rule of one value that holds the flow, else the
// last plain one, as [geoip.Set] keeps a repeated country.
func pick(rules []Match, traffic Traffic) (Match, bool) {
	var plain Match
	found := false
	for _, rule := range rules {
		switch {
		case rule.when == nil:
			plain, found = rule, true
		case rule.when.holds(traffic):
			return rule, true
		}
	}
	return plain, found
}

// GeoCount is how many country ranges this policy holds.
func (r Rules) GeoCount() int { return r.geo.Count() }

// directionOf maps an unknown word to the fallback, so a newer client's policy still starts a session.
func directionOf(name string, fallback router.Direction) router.Direction {
	switch name {
	case "tunnel":
		return router.DirectionTunnel
	case "bypass":
		return router.DirectionDirect
	case "bypassDpi":
		return router.DirectionDirectDPI
	case "block":
		return router.DirectionBlock
	default:
		return fallback
	}
}

// wordOf is [directionOf] the other way round, in the words the client reads.
func wordOf(direction router.Direction) string {
	switch direction {
	case router.DirectionTunnel:
		return "tunnel"
	case router.DirectionDirect:
		return "bypass"
	case router.DirectionDirectDPI:
		return "bypassDpi"
	case router.DirectionBlock:
		return "block"
	case router.DirectionLocal:
		return "local"
	default:
		return "unknown"
	}
}

func climbMarks(marks []string, rungs int) []string {
	if len(marks) != rungs {
		return nil
	}
	return marks
}

// Names arrive from the wire with a trailing dot and in any case, while rules
// are stored in punycode and lower case.
func canonical(name string) string { return nameindex.Canonical(name) }
