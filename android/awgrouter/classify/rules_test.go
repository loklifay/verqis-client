package classify

import (
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/nameindex"
	"verqis.local/netkit/rulelist"

	"verqis-awg-router/router"
	"verqis.local/netkit/geotable/geotabletest"
)

const zonePolicy = `{
  "default": "bypass",
  "rules": [
    {"kind": "zone", "value": "ru", "direction": "tunnel"},
    {"kind": "domain", "value": "ads.example.ru", "direction": "bypass"},
    {"kind": "zone", "value": "xn--p1ai", "direction": "tunnel"},
    {"kind": "a kind of a newer client", "value": "category-ads", "direction": "bypass"}
  ]
}`

func parsed(t *testing.T, document string) Rules {
	t.Helper()
	rules, err := ParseRules(document)
	if err != nil {
		t.Fatalf("the policy did not parse: %v", err)
	}
	return rules
}

// A category of names is matched inside the XRay core alone, so keeping it here would promise a rule that never fires.
func TestAKindThisRouterCannotActOnIsDropped(t *testing.T) {
	rules := parsed(t, zonePolicy)
	if len(rules.List) != 3 {
		t.Fatalf("rules = %v", rules.List)
	}
	if rules.Default != router.DirectionDirect {
		t.Errorf("default = %v, want direct", rules.Default)
	}
}

func TestTheLongestMatchWins(t *testing.T) {
	rules := parsed(t, zonePolicy)

	for name, want := range map[string]router.Direction{
		"example.ru":            router.DirectionTunnel,
		"www.example.ru":        router.DirectionTunnel,
		"ads.example.ru":        router.DirectionDirect,
		"xn--e1afmkfd.xn--p1ai": router.DirectionTunnel,
	} {
		got, matched := rules.Match(name)
		if !matched || got != want {
			t.Errorf("%s = %v (matched %v), want %v", name, got, matched, want)
		}
	}
}

func TestAZoneIsNotASuffixOfLetters(t *testing.T) {
	rules := parsed(t, zonePolicy)

	for _, name := range []string{"example.com", "notru", "example.ru.com"} {
		if direction, matched := rules.Match(name); matched {
			t.Errorf("%s matched with %v", name, direction)
		}
	}
}

func TestNamesAreComparedAfterCanonicalisation(t *testing.T) {
	rules := parsed(t, zonePolicy)

	if _, matched := rules.Match("WWW.Example.RU."); !matched {
		t.Error("a name with a trailing dot and capitals did not match")
	}
}

func TestAnUnreadablePolicyIsRefused(t *testing.T) {
	if _, err := ParseRules("not a document"); err == nil {
		t.Error("rubbish parsed as a policy")
	}
}

func TestAPolicyWithoutNameRulesIsEmpty(t *testing.T) {
	rules := parsed(t, `{"default":"tunnel","rules":[{"kind":"ip","value":"10.0.0.0/8","direction":"bypass"}]}`)
	if !rules.Empty() {
		t.Errorf("rules = %v", rules.List)
	}
	if direction, matched := rules.Match("example.ru"); matched || direction != router.DirectionTunnel {
		t.Errorf("match = %v, %v", direction, matched)
	}
}

func TestPlainResolversKeepStreamsOffTheSlowPath(t *testing.T) {
	rules := parsed(t, `{"default":"tunnel","plainResolvers":["1.0.0.1","not an address"]}`)
	if !rules.Empty() {
		t.Error("a resolver asked openly alone counts as a rule about a name")
	}
	if len(rules.unread) != 1 {
		t.Errorf("unread = %v, want the one that is no address", rules.unread)
	}
}

func TestTunnelOnlyDNSIsCarriedToTheResolver(t *testing.T) {
	if !parsed(t, `{"default":"tunnel","tunnelOnlyDns":true}`).TunnelOnlyDNS {
		t.Error("the promise to keep every query inside the tunnel was dropped")
	}
	if parsed(t, `{"default":"tunnel"}`).TunnelOnlyDNS {
		t.Error("a policy that never asked keeps queries inside the tunnel")
	}
}

func TestPlainDNSNamesAreCarriedToTheResolver(t *testing.T) {
	got := parsed(t, `{"default":"tunnel","plainDnsNames":["chatgpt.com","claude.ai"]}`).PlainDNSNames
	if !slices.Equal(got, []string{"chatgpt.com", "claude.ai"}) {
		t.Errorf("plain names = %v", got)
	}
	if parsed(t, `{"default":"tunnel"}`).PlainDNSNames != nil {
		t.Error("a policy that named none asks names in the open")
	}
}

func TestSTUNInTunnelIsRead(t *testing.T) {
	if !parsed(t, `{"default":"tunnel","stunInTunnel":true}`).STUNInTunnel {
		t.Error("the promise to keep binding requests inside the tunnel was dropped")
	}
	if parsed(t, `{"default":"tunnel"}`).STUNInTunnel {
		t.Error("a policy that never asked keeps binding requests inside the tunnel")
	}
}

func TestAddressRulesAreMatchedLongestPrefixFirst(t *testing.T) {
	rules := parsed(t, `{
		"default": "bypass",
		"rules": [
			{"kind": "ip", "value": "198.51.100.0/24", "direction": "tunnel"},
			{"kind": "ip", "value": "198.51.100.7/32", "direction": "bypass"},
			{"kind": "ip", "value": "2001:db8::/32", "direction": "tunnel"},
			{"kind": "ip", "value": "not an address", "direction": "tunnel"}
		]
	}`)

	if len(rules.Prefixes) != 3 {
		t.Fatalf("prefixes = %v", rules.Prefixes)
	}
	for address, want := range map[string]router.Direction{
		"198.51.100.1": router.DirectionTunnel,
		"198.51.100.7": router.DirectionDirect,
		"2001:db8::a":  router.DirectionTunnel,
	} {
		got, matched := rules.MatchAddress(netip.MustParseAddr(address))
		if !matched || got != want {
			t.Errorf("%s = %v (matched %v), want %v", address, got, matched, want)
		}
	}
	if _, matched := rules.MatchAddress(netip.MustParseAddr("203.0.113.1")); matched {
		t.Error("an address no rule is about found one")
	}
}

// The client states IPv6 through the tunnel as a `::/0` rule, which must decide IPv6 alone.
func TestADefaultRouteRuleDecidesOneFamilyOnly(t *testing.T) {
	rules := parsed(t, `{
		"default": "bypass",
		"rules": [{"kind": "ip", "value": "::/0", "direction": "tunnel"}]
	}`)

	if direction, matched := rules.MatchAddress(netip.MustParseAddr("2001:db8::1")); !matched || direction != router.DirectionTunnel {
		t.Errorf("IPv6 = %v (matched %v), want tunnel", direction, matched)
	}
	if _, matched := rules.MatchAddress(netip.MustParseAddr("198.51.100.1")); matched {
		t.Error("the IPv6 default route matched an IPv4 address")
	}
}

// The client appends its injected `::/0` last, so a user's own one matches first.
func TestAUserPrefixBeatsTheInjectedDefaultRoute(t *testing.T) {
	rules := parsed(t, `{
		"default": "bypass",
		"rules": [
			{"kind": "ip", "value": "::/0", "direction": "bypass"},
			{"kind": "ip", "value": "::/0", "direction": "tunnel"}
		]
	}`)

	if direction, matched := rules.MatchAddress(netip.MustParseAddr("2001:db8::1")); !matched || direction != router.DirectionDirect {
		t.Errorf("IPv6 = %v (matched %v), want bypass", direction, matched)
	}
}

func TestAPolicyOfAddressesAloneNamesNothing(t *testing.T) {
	rules := parsed(t, `{
		"default": "tunnel",
		"rules": [{"kind": "ip", "value": "10.0.0.0/8", "direction": "bypass"}]
	}`)
	if !rules.Empty() {
		t.Error("address rules were counted as name rules")
	}
}

const patternPolicy = `{
  "default": "tunnel",
  "rules": [
    {"kind": "regex", "value": "^.+\\.googlevideo\\.com$", "direction": "bypass"},
    {"kind": "regex", "value": "(", "direction": "bypass"},
    {"kind": "domain", "value": "rr1.googlevideo.com", "direction": "tunnel"},
    {"kind": "zone", "value": "ads.example.ru", "direction": "bypass"},
    {"kind": "domain", "value": "ads.example.ru", "direction": "tunnel"}
  ]
}`

func TestAPatternMatchesTheWholeName(t *testing.T) {
	rules := parsed(t, patternPolicy)

	for name, want := range map[string]router.Direction{
		"r5---sn-4g5e6nzs.googlevideo.com": router.DirectionDirect,
		"RR2.GoogleVideo.Com":              router.DirectionDirect,
		"googlevideo.com":                  router.DirectionTunnel,
	} {
		got, _ := rules.Match(name)
		if got != want {
			t.Errorf("%s = %v, want %v", name, got, want)
		}
	}
}

func TestANameBeatsAPattern(t *testing.T) {
	rules := parsed(t, patternPolicy)

	if direction, matched := rules.Match("rr1.googlevideo.com"); !matched ||
		direction != router.DirectionTunnel {
		t.Errorf("the name rule lost to the pattern: %v %v", direction, matched)
	}
}

func TestANameBeatsTheZoneOfTheSameValue(t *testing.T) {
	rules := parsed(t, patternPolicy)

	if direction, _ := rules.Match("ads.example.ru"); direction != router.DirectionTunnel {
		t.Errorf("ads.example.ru = %v, want the name rule", direction)
	}
	if direction, _ := rules.Match("img.ads.example.ru"); direction != router.DirectionDirect {
		t.Errorf("img.ads.example.ru = %v, want the zone rule", direction)
	}
}

// The client checks patterns against the shared subset, so a refused one comes from a hand-written document.
func TestAPatternRE2RefusesIsDropped(t *testing.T) {
	rules := parsed(t, patternPolicy)

	for _, rule := range rules.List {
		if rule.Kind == KindRegex && rule.Value == "(" {
			t.Fatal("an uncompilable pattern was kept")
		}
	}
}

// The subset the client accepts has to compile here.
func TestTheSharedSubsetCompiles(t *testing.T) {
	for _, expression := range []string{
		`^.+\.googlevideo\.com$`,
		`.*\.(cdn|static)\.example\.(com|net)$`,
		`^ads?[0-9]{1,3}\.`,
		`(?:www\.)?example\.com`,
		`[a-z0-9-]+\.example\.(?:co\.uk|com)`,
		`\bexample\b`,
		`^[^.]+\.example\.com$`,
	} {
		var index nameindex.Index[int]
		if !index.AddPattern(expression, 0, 0) {
			t.Errorf("%s did not compile", expression)
		}
	}
}

// geoTable writes the table a country rule reads, as `geoip.dat` is not in the repository.
func geoTable(t *testing.T, countries map[string][]string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "geoip.dat")
	if err := os.WriteFile(path, geotabletest.Table(countries), 0o600); err != nil {
		t.Fatalf("write the table: %v", err)
	}
	return path
}

func TestACountryRuleDecidesTheAddressesOfThatCountry(t *testing.T) {
	path := geoTable(t, map[string][]string{
		"ru": {"5.8.0.0/16"},
		"cn": {"1.2.4.0/24"},
	})
	rules := parsed(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(path)+`,
		"rules": [{"kind": "geoip", "value": "ru", "direction": "bypass"}]
	}`)

	if rules.GeoCount() != 1 {
		t.Fatalf("ranges = %d, want 1", rules.GeoCount())
	}
	direction, matched := rules.MatchAddress(netip.MustParseAddr("5.8.0.1"))
	if !matched || direction != router.DirectionDirect {
		t.Fatalf("5.8.0.1 = %v (matched %v), want direct", direction, matched)
	}
	if _, matched := rules.MatchAddress(netip.MustParseAddr("1.2.4.5")); matched {
		t.Error("a country nobody asked about decided an address")
	}
}

func TestAWrittenPrefixBeatsTheCountryAroundIt(t *testing.T) {
	path := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	rules := parsed(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(path)+`,
		"rules": [
			{"kind": "geoip", "value": "ru", "direction": "bypass"},
			{"kind": "ip", "value": "5.8.1.0/24", "direction": "tunnel"}
		]
	}`)

	direction, matched := rules.MatchAddress(netip.MustParseAddr("5.8.1.9"))
	if !matched || direction != router.DirectionTunnel {
		t.Fatalf("5.8.1.9 = %v (matched %v), want tunnel", direction, matched)
	}
}

func TestACountryWhoseRuleIsHeldToOtherFlowsLeavesTheOneAroundIt(t *testing.T) {
	path := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}, "by": {"5.8.1.0/24"}})
	rules := parsed(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(path)+`,
		"rules": [
			{"kind": "geoip", "value": "by", "direction": "block", "network": "udp", "ports": "443"},
			{"kind": "geoip", "value": "ru", "direction": "bypass"}
		]
	}`)

	for traffic, want := range map[Traffic]router.Direction{
		{Protocol: router.ProtocolUDP, Port: 443}: router.DirectionBlock,
		{Protocol: router.ProtocolTCP, Port: 443}: router.DirectionDirect,
	} {
		matched, found := rules.MatchAddressFlowRule(netip.MustParseAddr("5.8.1.9"), traffic)
		if !found || matched.Direction != want {
			t.Errorf("%+v = %v (matched %v), want %v", traffic, matched.Direction, found, want)
		}
	}
}

// The trimmed table carries eight sets.
func TestACountryOutsideTheTableMatchesNothing(t *testing.T) {
	path := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	rules := parsed(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(path)+`,
		"rules": [{"kind": "geoip", "value": "jp", "direction": "bypass"}]
	}`)

	if rules.GeoCount() != 0 {
		t.Fatalf("ranges = %d, want none", rules.GeoCount())
	}
	if _, matched := rules.MatchAddress(netip.MustParseAddr("5.8.0.1")); matched {
		t.Error("a country that is not in the table decided an address")
	}
}

func TestACountryRuleWithoutATableIsAnError(t *testing.T) {
	if _, err := ParseRules(`{
		"default": "tunnel",
		"rules": [{"kind": "geoip", "value": "ru", "direction": "bypass"}]
	}`); err == nil {
		t.Fatal("a country rule with no table was accepted")
	}

	if _, err := ParseRules(`{
		"default": "tunnel",
		"geoipPath": "/nowhere/geoip.dat",
		"rules": [{"kind": "geoip", "value": "ru", "direction": "bypass"}]
	}`); err == nil {
		t.Fatal("a table that is not there was accepted")
	}
}

func TestACountryRuleReadsTheTableItNames(t *testing.T) {
	device := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	provider := geoTable(t, map[string][]string{"ru": {"77.88.0.0/16"}, "ir": {"2.144.0.0/14"}})
	rules := parsed(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(device)+`,
		"geoipTables": {"`+providerDigest+`": `+strconv.Quote(provider)+`},
		"rules": [
			{"kind": "geoip", "value": "ru", "direction": "bypass"},
			{"kind": "geoip", "value": "ir", "direction": "block", "table": "`+providerDigest+`"}
		]
	}`)

	for address, want := range map[string]router.Direction{
		"5.8.0.1":   router.DirectionDirect,
		"2.144.0.1": router.DirectionBlock,
	} {
		got, matched := rules.MatchAddress(netip.MustParseAddr(address))
		if !matched || got != want {
			t.Errorf("%s = %v (matched %v), want %v", address, got, matched, want)
		}
	}
	if _, matched := rules.MatchAddress(netip.MustParseAddr("77.88.0.1")); matched {
		t.Error("the provider's ru answered for a rule about the device's")
	}
	matched, _ := rules.MatchAddressRule(netip.MustParseAddr("2.144.0.1"))
	if matched.Rule.Table != providerDigest {
		t.Errorf("the country was explained from table %q", matched.Rule.Table)
	}
}

func TestACountryRuleWhoseTableHasNoPathIsAnError(t *testing.T) {
	device := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	if _, err := ParseRules(`{
		"default": "tunnel",
		"geoipPath": ` + strconv.Quote(device) + `,
		"rules": [{"kind": "geoip", "value": "ir", "direction": "bypass", "table": "` + providerDigest + `"}]
	}`); err == nil {
		t.Fatal("a rule about a table nobody placed was accepted")
	}
}

const providerDigest = "5f0d6f7e2c1b3a4d9e8f7a6b5c4d3e2f1a0b9c8d7e6f5a4b3c2d1e0f9a8b7c6d"

func TestAPolicyOfCountriesAloneNamesNothing(t *testing.T) {
	path := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	rules := parsed(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(path)+`,
		"rules": [{"kind": "geoip", "value": "ru", "direction": "bypass"}]
	}`)

	if !rules.Empty() {
		t.Error("a policy of countries alone asked for the slow path")
	}
}

const bypassPolicy = `{
  "default": "tunnel",
  "rules": [
    {"kind": "domain", "value": "youtube.com", "direction": "bypassDpi"},
    {"kind": "zone", "value": "example.com", "direction": "bypass"}
  ],
  "dpi": {
    "tls": {"split": ["1", "midsld"], "disorder": true},
    "datagram": {"fake": {"payload": "random", "repeats": 2}}
  }
}`

func TestANameCanBeSentPastTheTunnelWithTheBypass(t *testing.T) {
	rules := parsed(t, bypassPolicy)

	for name, want := range map[string]router.Direction{
		"youtube.com":     router.DirectionDirectDPI,
		"www.example.com": router.DirectionDirect,
	} {
		got, matched := rules.Match(name)
		if !matched || got != want {
			t.Errorf("%s = %v (matched %v), wanted %v", name, got, matched, want)
		}
	}
	if _, matched := rules.Match("anything.else"); matched {
		t.Error("a name no rule names was matched anyway")
	}
}

func TestTheStrategyArrivesWithTheRules(t *testing.T) {
	rules := parsed(t, bypassPolicy)

	if rules.Strategy.Empty() {
		t.Fatal("the policy carried a strategy and the rules did not")
	}
	if !rules.Strategy.TLS.Disorder || len(rules.Strategy.TLS.Split) != 2 {
		t.Errorf("the handshake half came out as %+v", rules.Strategy.TLS)
	}
	if rules.Strategy.Datagram.Fake == nil || rules.Strategy.Datagram.Fake.Repeats != 2 {
		t.Errorf("the datagram half came out as %+v", rules.Strategy.Datagram)
	}
}

func TestAnUnreadableStrategyIsRefused(t *testing.T) {
	if _, err := ParseRules(`{"default": "tunnel", "dpi": {"tls": {"split": ["nowhere"]}}}`); err == nil {
		t.Error("a strategy with a position nobody can resolve was accepted")
	}
}

func TestAPolicyWithoutABypassCarriesNoStrategy(t *testing.T) {
	if rules := parsed(t, zonePolicy); !rules.Strategy.Empty() {
		t.Error("a policy that named no bypass produced a strategy anyway")
	}
}

func TestAPolicyKnowsWhetherItNeedsATunnel(t *testing.T) {
	for name, document := range map[string]string{
		"a default that points into it": `{"default": "tunnel", "rules": []}`,
		"a name that does": `{"default": "bypass", "rules": [
			{"kind": "domain", "value": "example.com", "direction": "tunnel"}
		]}`,
		"a zone that does": `{"default": "bypass", "rules": [
			{"kind": "zone", "value": "ru", "direction": "tunnel"}
		]}`,
		"a pattern that does": `{"default": "bypass", "rules": [
			{"kind": "regex", "value": "^video\\.", "direction": "tunnel"}
		]}`,
		"an address that does": `{"default": "bypass", "rules": [
			{"kind": "ip", "value": "10.0.0.0/8", "direction": "tunnel"}
		]}`,
		"a rule that says nothing under a default that does": `{"rules": [
			{"kind": "domain", "value": "example.com", "direction": ""}
		]}`,
	} {
		t.Run(name, func(t *testing.T) {
			if !parsed(t, document).NeedsTunnel() {
				t.Error("the policy was expected to need a tunnel")
			}
		})
	}

	for name, document := range map[string]string{
		"nothing at all": `{"default": "bypass", "rules": []}`,
		"names sent past it": `{"default": "bypass", "rules": [
			{"kind": "domain", "value": "example.com", "direction": "bypassDpi"},
			{"kind": "zone", "value": "ru", "direction": "bypass"}
		]}`,
		"names refused": `{"default": "bypass", "rules": [
			{"kind": "domain", "value": "example.com", "direction": "block"},
			{"kind": "ip", "value": "198.51.100.0/24", "direction": "block"}
		]}`,
	} {
		t.Run(name, func(t *testing.T) {
			if parsed(t, document).NeedsTunnel() {
				t.Error("the policy was expected to need no tunnel")
			}
		})
	}
}

func TestACountryPointingIntoTheTunnelNeedsOne(t *testing.T) {
	path := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	document := `{"default": "bypass", "geoipPath": ` + strconv.Quote(path) + `,
		"rules": [{"kind": "geoip", "value": "ru", "direction": "tunnel"}]}`
	if !parsed(t, document).NeedsTunnel() {
		t.Error("the policy was expected to need a tunnel")
	}
}

// No list means no learning, while an empty list means learn from nothing.
func TestTheLearnedListIsAbsentRatherThanEmptyWhenNobodyAskedForOne(t *testing.T) {
	if rules := parsed(t, `{"default": "bypass"}`); rules.Auto != nil {
		t.Error("a policy that asked for no learning carried a list")
	}

	rules := parsed(t, `{"default": "bypass", "auto": {"names": []}}`)
	if rules.Auto == nil {
		t.Fatal("a policy that asked to learn from nothing carried no list")
	}
	if len(rules.Auto.Names) != 0 {
		t.Errorf("an empty list arrived holding %v", rules.Auto.Names)
	}

	seeded := parsed(t, `{"default": "bypass", "auto": {"names": [`+
		`{"name": "blocked.example", "path": "9z"},`+
		`{"name": "climbed.example", "rung": 2, "path": "6t", "strategy": "mark", "source": "race"}]}}`)
	if seeded.Auto == nil || len(seeded.Auto.Names) != 2 {
		t.Fatalf("the names of an earlier session did not arrive: %v", seeded.Auto)
	}
	climbed := AutoName{Name: "climbed.example", Rung: 2, Path: PathTCP6, Strategy: "mark", Source: SourceRace}
	if seeded.Auto.Names[1] != climbed {
		t.Errorf("a name came back as %+v", seeded.Auto.Names[1])
	}
	// A path this router does not know makes a hint, not an unreadable policy.
	if seeded.Auto.Names[0].Path != 0 {
		t.Errorf("an unknown path was read as %v", seeded.Auto.Names[0].Path)
	}
}

func TestARefusedNameKeepsItsDirection(t *testing.T) {
	rules := parsed(t, `{
		"default": "tunnel",
		"rules": [
			{"kind": "zone", "value": "example.com", "direction": "block"},
			{"kind": "domain", "value": "keep.example.com", "direction": "bypass"}
		]
	}`)

	for name, want := range map[string]router.Direction{
		"example.com":        router.DirectionBlock,
		"www.example.com":    router.DirectionBlock,
		"keep.example.com":   router.DirectionDirect,
		"example.com.uk.net": router.DirectionTunnel,
	} {
		got, _ := rules.Match(name)
		if got != want {
			t.Errorf("%s = %v, want %v", name, got, want)
		}
	}
}

func TestARefusedAddressAndCountryKeepTheirDirection(t *testing.T) {
	path := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	rules := parsed(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(path)+`,
		"rules": [
			{"kind": "geoip", "value": "ru", "direction": "block"},
			{"kind": "ip", "value": "5.8.1.0/24", "direction": "tunnel"},
			{"kind": "ip", "value": "198.51.100.0/24", "direction": "block"}
		]
	}`)

	for address, want := range map[string]router.Direction{
		"5.8.0.1":      router.DirectionBlock,
		"5.8.1.9":      router.DirectionTunnel,
		"198.51.100.7": router.DirectionBlock,
	} {
		got, matched := rules.MatchAddress(netip.MustParseAddr(address))
		if !matched || got != want {
			t.Errorf("%s = %v (matched %v), want %v", address, got, matched, want)
		}
	}
}

const servicesPolicy = `{
  "default": "bypass",
  "rules": [
    {"kind": "domain", "value": "youtube.com", "direction": "bypassDpi", "profile": "youtube"},
    {"kind": "domain", "value": "discord.com", "direction": "bypassDpi", "profile": "discord"},
    {"kind": "domain", "value": "plain.example.com", "direction": "bypassDpi"}
  ],
  "dpi": {"tls": {"split": ["midsld"]}},
  "dpiStrategies": {
    "youtube": {"tls": {"split": ["1"], "fake": true, "fakeName": "www.google.com"}, "blockQuic": true},
    "discord": {"tls": {"split": ["sld"]}, "datagram": {"fake": {"payload": "zero"}}}
  },
  "dpiContent": [
    {"match": "stun", "profile": "discord"},
    {"match": "discord", "profile": "discord"}
  ]
}`

func TestARuleNamesItsOwnStrategy(t *testing.T) {
	rules := parsed(t, servicesPolicy)

	youtube, named := rules.ProfileFor("youtube.com", Traffic{})
	if !named || !youtube.TLS.Fake || youtube.TLS.FakeName != "www.google.com" {
		t.Errorf("the youtube strategy came out as %+v (named %v)", youtube.TLS, named)
	}
	discord, named := rules.ProfileFor("discord.com", Traffic{})
	if !named || discord.Datagram.Fake == nil {
		t.Errorf("the discord strategy came out as %+v (named %v)", discord, named)
	}
	if _, named := rules.ProfileFor("plain.example.com", Traffic{}); named {
		t.Error("a rule with no profile named a strategy anyway")
	}
	if _, named := rules.ProfileFor("nobody.example.org", Traffic{}); named {
		t.Error("a name no rule names claimed a strategy")
	}
}

func TestAContentRuleMatchesByShape(t *testing.T) {
	rules := parsed(t, servicesPolicy)

	stun := []byte{0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xa4, 0x42}
	stun = append(stun, make([]byte, 12)...)
	if strategy, ok := rules.MatchContent(stun); !ok || strategy.Datagram.Fake == nil {
		t.Errorf("a STUN binding request matched %+v (ok %v)", strategy, ok)
	}

	notContent := []byte("GET / HTTP/1.1\r\n\r\n")
	if _, ok := rules.MatchContent(notContent); ok {
		t.Error("something that is not a known shape matched a content rule anyway")
	}
}

// A quarter of arbitrary datagrams start with the two bits a long header sets,
// so the QUIC shape must be an Initial of a known version and no other long header.
func TestAQUICContentRuleMatchesAnInitialOnly(t *testing.T) {
	rules := parsed(t, `{
  "default": "bypass",
  "dpiStrategies": {"quic": {"datagram": {"fake": {"repeats": 2}}}},
  "dpiContent": [{"match": "quic", "profile": "quic"}]
}`)
	connectionID := []byte{1, 2, 3, 4, 5, 6, 7, 8}
	for name, version := range map[string]uint32{"version 1": quicVersion1, "version 2": quicVersion2} {
		if _, ok := rules.MatchContent(buildInitial(t, version, connectionID, 0, []byte{1, 0, 0, 4})); !ok {
			t.Errorf("an Initial of %s did not match", name)
		}
	}

	handshake := buildInitial(t, quicVersion1, connectionID, 0, []byte{1, 0, 0, 4})
	handshake[0] = handshake[0]&0xcf | 0x20
	game := append([]byte{0xc7, 0x00, 0x00, 0x00, 0x2a}, make([]byte, 40)...)
	for name, datagram := range map[string][]byte{"a Handshake packet": handshake, "a game datagram": game} {
		if _, ok := rules.MatchContent(datagram); ok {
			t.Errorf("%s matched the QUIC rule", name)
		}
	}
}

func TestAContentRuleWithoutItsStrategyIsRefused(t *testing.T) {
	if _, err := ParseRules(`{
		"default": "bypass",
		"dpiContent": [{"match": "stun", "profile": "nowhere"}]
	}`); err == nil {
		t.Error("a content rule naming an unknown strategy was accepted")
	}
	if _, err := ParseRules(`{
		"default": "bypass",
		"dpiContent": [{"match": "smoke-signals"}]
	}`); err == nil {
		t.Error("a content matcher this router does not know was accepted")
	}
}

func TestTheTelegramRelayFlagIsRead(t *testing.T) {
	if parsed(t, `{"default":"bypass","telegramRelay":true}`).TelegramRelay != true {
		t.Error("the telegram relay flag did not survive the policy")
	}
	if parsed(t, `{"default":"bypass"}`).TelegramRelay != false {
		t.Error("a policy without the flag came out asking for the relay")
	}
}

const heldPolicy = `{
  "default": "bypass",
  "rules": [
    {"kind": "zone", "value": "youtube.com", "direction": "tunnel"},
    {"kind": "zone", "value": "youtube.com", "direction": "block", "network": "udp", "ports": "443"},
    {"kind": "zone", "value": "youtube.com", "direction": "bypass", "network": "udp", "ports": "443,8443"},
    {"kind": "zone", "value": "torrent.example", "direction": "block", "ports": "6881-6889"},
    {"kind": "zone", "value": "example", "direction": "tunnel"},
    {"kind": "domain", "value": "voice.example", "direction": "bypass", "network": "udp"},
    {"kind": "zone", "value": "games.example", "direction": "block", "network": "tcp"},
    {"kind": "domain", "value": "lobby.games.example", "direction": "bypass"},
    {"kind": "zone", "value": "video.example", "direction": "block", "network": "udp"}
  ]
}`

// icmp is an echo, whose identifier the router keeps where a port would be.
const icmp = 1

func TestAHeldRuleDecidesOnlyTheFlowsItHolds(t *testing.T) {
	rules := parsed(t, heldPolicy)

	for _, testCase := range []struct {
		name     string
		protocol uint8
		port     uint16
		want     router.Direction
	}{
		{"www.youtube.com", router.ProtocolUDP, 443, router.DirectionBlock},
		{"www.youtube.com", router.ProtocolTCP, 443, router.DirectionTunnel},
		{"www.youtube.com", router.ProtocolUDP, 80, router.DirectionTunnel},
		{"www.youtube.com", router.ProtocolUDP, 8443, router.DirectionDirect},
		{"a.torrent.example", router.ProtocolTCP, 6881, router.DirectionBlock},
		{"a.torrent.example", router.ProtocolUDP, 6889, router.DirectionBlock},
		{"a.torrent.example", router.ProtocolTCP, 6890, router.DirectionTunnel},
		{"a.torrent.example", icmp, 6881, router.DirectionTunnel},
		{"voice.example", router.ProtocolUDP, 3478, router.DirectionDirect},
		{"voice.example", router.ProtocolTCP, 443, router.DirectionTunnel},
		{"lobby.games.example", router.ProtocolTCP, 443, router.DirectionDirect},
		{"play.games.example", router.ProtocolTCP, 443, router.DirectionBlock},
		{"play.games.example", router.ProtocolUDP, 443, router.DirectionTunnel},
		{"clips.video.example", router.ProtocolUDP, 443, router.DirectionBlock},
		{"clips.video.example", router.ProtocolTCP, 443, router.DirectionTunnel},
	} {
		matched, found := rules.MatchFlowRule(testCase.name, Traffic{Protocol: testCase.protocol, Port: testCase.port})
		if !found || matched.Direction != testCase.want {
			t.Errorf("%s %d/%d = %v (found %v), want %v",
				testCase.name, testCase.protocol, testCase.port, matched.Direction, found, testCase.want)
		}
	}
}

func TestAHeldRuleAloneLetsTheOtherFlowsFallThrough(t *testing.T) {
	rules := parsed(t, `{
		"default": "tunnel",
		"rules": [{"kind": "zone", "value": "youtube.com", "direction": "block", "network": "udp", "ports": "443"}]
	}`)

	if matched, found := rules.MatchFlowRule("www.youtube.com", Traffic{Protocol: router.ProtocolUDP, Port: 443}); !found ||
		matched.Direction != router.DirectionBlock || matched.when == nil {
		t.Errorf("QUIC = %+v (found %v), want the held rule", matched, found)
	}
	if matched, found := rules.MatchFlowRule("www.youtube.com", Traffic{Protocol: router.ProtocolTCP, Port: 443}); found {
		t.Errorf("TCP was decided by %+v, want the default", matched.Rule)
	}
}

func TestAQuestionWithoutAFlowIgnoresHeldRules(t *testing.T) {
	rules := parsed(t, heldPolicy)

	for name, want := range map[string]router.Direction{
		"www.youtube.com":     router.DirectionTunnel,
		"a.torrent.example":   router.DirectionTunnel,
		"voice.example":       router.DirectionTunnel,
		"play.games.example":  router.DirectionTunnel,
		"clips.video.example": router.DirectionTunnel,
	} {
		if got, matched := rules.Match(name); !matched || got != want {
			t.Errorf("%s = %v (matched %v), want %v", name, got, matched, want)
		}
		if got, matched := rules.MatchFlowRule(name, Traffic{Protocol: router.ProtocolUDP}); !matched || got.Direction != want {
			t.Errorf("%s without a port = %v (matched %v), want %v", name, got.Direction, matched, want)
		}
	}
}

func TestAHeldPatternRanksByItsExpression(t *testing.T) {
	rules := parsed(t, `{
		"default": "tunnel",
		"rules": [
			{"kind": "regex", "value": "^cdn\\.", "direction": "bypass"},
			{"kind": "regex", "value": "\\.test$", "direction": "bypassDpi", "network": "udp"},
			{"kind": "regex", "value": "^cdn\\.", "direction": "block", "network": "udp"}
		]
	}`)
	quic := Traffic{Protocol: router.ProtocolUDP, Port: 443}

	for name, want := range map[string]router.Direction{
		"cdn.site.test": router.DirectionBlock,
		"img.site.test": router.DirectionDirectDPI,
	} {
		if got, _ := rules.MatchFlowRule(name, quic); got.Direction != want {
			t.Errorf("%s = %v, want %v", name, got.Direction, want)
		}
	}
	if got, _ := rules.MatchFlowRule("cdn.site.test", Traffic{Protocol: router.ProtocolTCP, Port: 443}); got.Direction != router.DirectionDirect {
		t.Errorf("a stream = %v, want the plain pattern", got.Direction)
	}
}

func TestAHeldPrefixCompetesByLength(t *testing.T) {
	rules := parsed(t, `{
		"default": "bypass",
		"rules": [
			{"kind": "ip", "value": "198.51.100.0/24", "direction": "tunnel"},
			{"kind": "ip", "value": "198.51.100.0/24", "direction": "block", "network": "udp", "ports": "443"},
			{"kind": "ip", "value": "198.51.100.128/25", "direction": "bypass"},
			{"kind": "ip", "value": "198.51.0.0/16", "direction": "block", "network": "tcp"},
			{"kind": "ip", "value": "198.51.100.7/32", "direction": "block", "network": "tcp", "ports": "22"}
		]
	}`)

	for _, testCase := range []struct {
		address  string
		protocol uint8
		port     uint16
		want     router.Direction
		found    bool
	}{
		{"198.51.100.7", router.ProtocolUDP, 443, router.DirectionBlock, true},
		{"198.51.100.7", router.ProtocolTCP, 443, router.DirectionTunnel, true},
		{"198.51.100.7", router.ProtocolTCP, 22, router.DirectionBlock, true},
		{"198.51.100.200", router.ProtocolUDP, 443, router.DirectionDirect, true},
		{"198.51.7.1", router.ProtocolTCP, 80, router.DirectionBlock, true},
		{"198.51.7.1", router.ProtocolUDP, 80, 0, false},
	} {
		matched, found := rules.MatchAddressFlowRule(
			netip.MustParseAddr(testCase.address), Traffic{Protocol: testCase.protocol, Port: testCase.port})
		if found != testCase.found || found && matched.Direction != testCase.want {
			t.Errorf("%s %d/%d = %v (found %v), want %v",
				testCase.address, testCase.protocol, testCase.port, matched.Direction, found, testCase.want)
		}
	}
	if matched, found := rules.MatchAddressRule(netip.MustParseAddr("198.51.100.7")); !found ||
		matched.Direction != router.DirectionTunnel || matched.Rule.Value != "198.51.100.0/24" {
		t.Errorf("without a flow = %+v (found %v), want the plain /24", matched, found)
	}
}

func TestAHeldCountryRuleBeatsThePlainOneOfItsCountry(t *testing.T) {
	path := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	rules := parsed(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(path)+`,
		"rules": [
			{"kind": "geoip", "value": "ru", "direction": "bypass"},
			{"kind": "geoip", "value": "ru", "direction": "block", "network": "udp"}
		]
	}`)
	address := netip.MustParseAddr("5.8.0.1")

	if matched, _ := rules.MatchAddressFlowRule(address, Traffic{Protocol: router.ProtocolUDP, Port: 443}); matched.Direction != router.DirectionBlock {
		t.Errorf("a datagram = %v, want block", matched.Direction)
	}
	if matched, _ := rules.MatchAddressFlowRule(address, Traffic{Protocol: router.ProtocolTCP, Port: 443}); matched.Direction != router.DirectionDirect {
		t.Errorf("a stream = %v, want bypass", matched.Direction)
	}
	if matched, _ := rules.MatchAddressRule(address); matched.Direction != router.DirectionDirect {
		t.Errorf("without a flow = %v, want bypass", matched.Direction)
	}
}

func TestARuleWithAnUnreadableConditionIsDropped(t *testing.T) {
	for _, condition := range []string{
		`"network": "quic"`,
		`"network": "TCP"`,
		`"ports": "0"`,
		`"ports": "65536"`,
		`"ports": "443-80"`,
		`"ports": "443, 80"`,
		`"ports": "443,"`,
		`"ports": "80-"`,
		`"ports": "https"`,
	} {
		rules := parsed(t, `{"default": "tunnel", "rules": [
			{"kind": "zone", "value": "example.org", "direction": "block", `+condition+`},
			{"kind": "ip", "value": "203.0.113.0/24", "direction": "block", `+condition+`}
		]}`)
		if len(rules.List) != 0 || len(rules.Prefixes) != 0 || len(rules.unread) != 2 {
			t.Errorf("%s: kept %v and %v", condition, rules.List, rules.Prefixes)
		}
		quic := Traffic{Protocol: router.ProtocolUDP, Port: 443}
		if _, found := rules.MatchFlowRule("www.example.org", quic); found {
			t.Errorf("%s: a dropped rule decided a flow", condition)
		}
	}
}

func TestADroppedRuleIsLogged(t *testing.T) {
	var said []string
	NewClassifier(parsed(t, `{"default": "tunnel", "rules": [
		{"kind": "zone", "value": "example.org", "direction": "block", "network": "sctp"}
	]}`), nil, nil, func(line string) { said = append(said, line) })

	if len(said) != 1 || strings.Contains(said[0], "example.org") {
		t.Errorf("said %q, want one line without the value", said)
	}
}

// ruleList writes the list file of [names] and [zones] and answers its path and digest.
func ruleList(t *testing.T, names, zones []string) (string, string) {
	t.Helper()
	data := rulelist.Encode(names, zones)
	digest := rulelist.Digest(data)
	path := filepath.Join(t.TempDir(), digest+".list")
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatalf("write the list: %v", err)
	}
	return path, digest
}

func TestAListRuleDecidesItsNamesAndTheNamesUnderItsZones(t *testing.T) {
	path, digest := ruleList(t, []string{"video.example"}, []string{"cdn.example"})
	rules := parsed(t, `{
		"default": "bypass",
		"ruleLists": {"`+digest+`": `+strconv.Quote(path)+`},
		"rules": [{"kind": "list", "value": "`+digest+`", "direction": "tunnel"}]
	}`)

	for _, name := range []string{"video.example", "cdn.example", "img.cdn.example"} {
		matched, found := rules.MatchRule(name)
		if !found || matched.Direction != router.DirectionTunnel || matched.Rule.Kind != KindList || matched.Rule.Value != digest {
			t.Errorf("%s = %+v (found %v), want the list rule", name, matched, found)
		}
	}
	for _, name := range []string{"www.video.example", "example"} {
		if direction, matched := rules.Match(name); matched {
			t.Errorf("%s matched with %v", name, direction)
		}
	}
	if rules.Empty() || !rules.NeedsTunnel() {
		t.Errorf("empty = %v, needs a tunnel = %v", rules.Empty(), rules.NeedsTunnel())
	}
}

func TestAHandRuleBeatsAListAtAnEqualValue(t *testing.T) {
	path, digest := ruleList(t, []string{"video.example"}, []string{"cdn.example"})
	rules := parsed(t, `{
		"default": "bypass",
		"ruleLists": {"`+digest+`": `+strconv.Quote(path)+`},
		"rules": [
			{"kind": "list", "value": "`+digest+`", "direction": "tunnel"},
			{"kind": "domain", "value": "video.example", "direction": "block"},
			{"kind": "zone", "value": "cdn.example", "direction": "bypassDpi"}
		]
	}`)

	for name, want := range map[string]router.Direction{
		"video.example":   router.DirectionBlock,
		"img.cdn.example": router.DirectionDirectDPI,
	} {
		if got, matched := rules.Match(name); !matched || got != want {
			t.Errorf("%s = %v (matched %v), want %v", name, got, matched, want)
		}
	}
}

func TestADeeperListZoneBeatsAShallowerHandZone(t *testing.T) {
	path, digest := ruleList(t, []string{"api.example"}, []string{"cdn.example"})
	rules := parsed(t, `{
		"default": "bypass",
		"ruleLists": {"`+digest+`": `+strconv.Quote(path)+`},
		"rules": [
			{"kind": "zone", "value": "example", "direction": "block"},
			{"kind": "zone", "value": "example", "direction": "bypassDpi", "network": "udp"},
			{"kind": "list", "value": "`+digest+`", "direction": "tunnel"}
		]
	}`)
	quic := Traffic{Protocol: router.ProtocolUDP, Port: 443}

	for _, name := range []string{"img.cdn.example", "api.example"} {
		if got, matched := rules.Match(name); !matched || got != router.DirectionTunnel {
			t.Errorf("%s = %v (matched %v), want the list", name, got, matched)
		}
		if got, _ := rules.MatchFlowRule(name, quic); got.Direction != router.DirectionTunnel {
			t.Errorf("%s over QUIC = %v, want the list", name, got.Direction)
		}
	}
	if got, _ := rules.MatchFlowRule("www.example", quic); got.Direction != router.DirectionDirectDPI {
		t.Errorf("a name outside the list over QUIC = %v, want the held zone", got.Direction)
	}
}

func TestAListRuleWhoseFileIsNotThereOrNotItsOwnIsAnError(t *testing.T) {
	rulelist.ResetCache()
	path, digest := ruleList(t, []string{"video.example"}, nil)
	other, _ := ruleList(t, []string{"music.example"}, nil)
	rule := `"rules": [{"kind": "list", "value": "` + digest + `", "direction": "tunnel"}]`

	for name, lists := range map[string]string{
		"no path":        `{}`,
		"no file":        `{"` + digest + `": ` + strconv.Quote(path+".gone") + `}`,
		"another digest": `{"` + digest + `": ` + strconv.Quote(other) + `}`,
	} {
		if _, err := ParseRules(`{"default": "bypass", "ruleLists": ` + lists + `, ` + rule + `}`); err == nil {
			t.Errorf("%s: a list rule without its list was accepted", name)
		}
	}
}

func TestAListRuleHeldToPortsIsDropped(t *testing.T) {
	path, digest := ruleList(t, []string{"video.example"}, nil)
	rules := parsed(t, `{
		"default": "bypass",
		"ruleLists": {"`+digest+`": `+strconv.Quote(path)+`},
		"rules": [{"kind": "list", "value": "`+digest+`", "direction": "tunnel", "network": "udp", "ports": "443"}]
	}`)

	if len(rules.List) != 0 || len(rules.unread) != 1 {
		t.Errorf("kept %v, unread %v", rules.List, rules.unread)
	}
	if _, matched := rules.Match("video.example"); matched {
		t.Error("a dropped list decided a name")
	}
}

// zonesPolicy is ten thousand zone rules, the size the index was chosen against.
func zonesPolicy() string {
	var document strings.Builder
	document.WriteString(`{"default": "tunnel", "rules": [`)
	for number := range 10000 {
		if number > 0 {
			document.WriteString(",")
		}
		fmt.Fprintf(&document, `{"kind": "zone", "value": "site%d.example", "direction": "bypass"}`, number)
	}
	document.WriteString(`]}`)
	return document.String()
}

func BenchmarkANameAmongTenThousandZones(b *testing.B) {
	rules, err := ParseRules(zonesPolicy())
	if err != nil {
		b.Fatal(err)
	}
	for b.Loop() {
		rules.Match("www.site7777.example")
	}
}

func BenchmarkAFlowAmongTenThousandZones(b *testing.B) {
	rules, err := ParseRules(zonesPolicy())
	if err != nil {
		b.Fatal(err)
	}
	classifier := NewClassifier(rules, nil, nil, nil)
	target := netip.MustParseAddrPort("198.51.100.7:443")
	for b.Loop() {
		classifier.DirectionFor("www.site7777.example", target, router.ProtocolTCP)
	}
}

func TestDNSRecordsAreCarriedToTheResolver(t *testing.T) {
	records := parsed(t, `{"default":"tunnel","dnsRecords":[{"name":"api.stand.example","ipv4":"192.0.2.40"}]}`).DNSRecords
	if _, found := records.Named("api.stand.example", dnsmessage.TypeA); !found {
		t.Error("the record was dropped")
	}
	if !parsed(t, `{"default":"tunnel"}`).DNSRecords.Empty() {
		t.Error("a policy that named none answers names itself")
	}
}

func siteTable(t *testing.T, categories map[string][]geotabletest.Domain) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "geosite.dat")
	if err := os.WriteFile(path, geotabletest.Sites(categories), 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestACategoryDecidesTheNamesNoOtherRuleDoes(t *testing.T) {
	device := siteTable(t, map[string][]geotabletest.Domain{
		"VIDEO": {{Type: 2, Value: "video.example"}, {Type: 0, Value: "videohost"}},
	})
	provider := siteTable(t, map[string][]geotabletest.Domain{"VIDEO": {{Type: 2, Value: "provider.example"}}})
	digest := strings.Repeat("a", 64)
	rules := parsed(t, fmt.Sprintf(`{"default":"tunnel","geositePath":%q,"geositeTables":{%q:%q},"rules":[
		{"kind":"geosite","value":"Video","direction":"bypass"},
		{"kind":"geosite","value":"video","direction":"block","network":"udp","ports":"443"},
		{"kind":"geosite","value":"video","direction":"block","table":%q},
		{"kind":"regex","value":"^live\\.","direction":"tunnel"},
		{"kind":"zone","value":"own.video.example","direction":"tunnel"}
	]}`, device, digest, provider, digest))

	if rules.Empty() {
		t.Fatal("a category was not taken for a rule about a name")
	}
	for name, want := range map[string]router.Direction{
		"www.video.example":    router.DirectionDirect,
		"eu.videohost.net":     router.DirectionDirect,
		"a.own.video.example":  router.DirectionTunnel,
		"live.video.example":   router.DirectionTunnel,
		"www.provider.example": router.DirectionBlock,
	} {
		if direction, matched := rules.Match(name); !matched || direction != want {
			t.Errorf("%s goes %v, matched %v, want %v", name, direction, matched, want)
		}
	}
	quic := Traffic{Protocol: router.ProtocolUDP, Port: 443}
	if matched, found := rules.MatchFlowRule("www.video.example", quic); !found || matched.Direction != router.DirectionBlock {
		t.Errorf("QUIC of the category goes %v, want it refused", matched.Direction)
	}
	if matched, _ := rules.MatchFlowRule("a.own.video.example", quic); matched.Direction != router.DirectionTunnel {
		t.Errorf("QUIC of a name with its own zone goes %v, want the zone's tunnel", matched.Direction)
	}
}

func TestACategoryWithoutItsTableIsAnError(t *testing.T) {
	for _, document := range []string{
		`{"rules":[{"kind":"geosite","value":"video","direction":"tunnel"}]}`,
		`{"geositePath":"missing.dat","rules":[{"kind":"geosite","value":"video","direction":"tunnel"}]}`,
		`{"geositePath":"missing.dat","rules":[{"kind":"geosite","value":"video","table":"b","direction":"tunnel"}]}`,
	} {
		if _, err := ParseRules(document); err == nil {
			t.Errorf("%s started without its table", document)
		}
	}
}
