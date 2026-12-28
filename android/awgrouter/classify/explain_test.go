package classify

import (
	"net/netip"
	"strconv"
	"testing"
)

func addresses(values ...string) []netip.Addr {
	parsed := make([]netip.Addr, 0, len(values))
	for _, value := range values {
		parsed = append(parsed, netip.MustParseAddr(value))
	}
	return parsed
}

func TestAnExplanationNamesTheRuleThatDecided(t *testing.T) {
	subject := classifier(t, zonePolicy)

	got := subject.Explain("ads.example.ru", nil)
	if len(got) != 1 {
		t.Fatalf("explanations = %d, want 1", len(got))
	}
	answer := got[0]
	if answer.Reason != ReasonRule || answer.Direction != "bypass" {
		t.Fatalf("answer = %+v", answer)
	}
	if answer.Rule == nil || answer.Rule.Kind != KindDomain || answer.Rule.Value != "ads.example.ru" {
		t.Errorf("rule = %+v, want the name rule", answer.Rule)
	}
}

func TestANameAListDecidedIsExplainedByTheListRule(t *testing.T) {
	path, digest := ruleList(t, nil, []string{"cdn.example"})
	subject := classifier(t, `{
		"default": "bypass",
		"ruleLists": {"`+digest+`": `+strconv.Quote(path)+`},
		"rules": [{"kind": "list", "value": "`+digest+`", "direction": "tunnel"}]
	}`)

	answer := subject.Explain("img.cdn.example", nil)[0]
	if answer.Reason != ReasonRule || answer.Direction != "tunnel" {
		t.Fatalf("answer = %+v", answer)
	}
	if answer.Rule == nil || answer.Rule.Kind != KindList || answer.Rule.Value != digest {
		t.Errorf("rule = %+v, want the list rule", answer.Rule)
	}
}

func TestAnUnmatchedNameIsExplainedByTheDefault(t *testing.T) {
	subject := classifier(t, zonePolicy)

	answer := subject.Explain("example.com", nil)[0]
	if answer.Reason != ReasonDefault || answer.Direction != "bypass" || answer.Rule != nil {
		t.Errorf("answer = %+v", answer)
	}
}

func TestAnExplanationAsksTheAddressOnlyWhenTheNameSaidNothing(t *testing.T) {
	path := geoTable(t, map[string][]string{"ru": {"5.8.0.0/16"}})
	subject := classifier(t, `{
		"default": "tunnel",
		"geoipPath": `+strconv.Quote(path)+`,
		"rules": [
			{"kind": "zone", "value": "example.com", "direction": "tunnel"},
			{"kind": "geoip", "value": "ru", "direction": "bypass"},
			{"kind": "ip", "value": "5.8.1.0/24", "direction": "block"}
		]
	}`)

	named := subject.Explain("www.example.com", addresses("5.8.0.1"))[0]
	if named.Rule == nil || named.Rule.Kind != KindZone || named.Direction != "tunnel" {
		t.Errorf("a name rule = %+v", named)
	}

	got := subject.Explain("shop.example.org", addresses("5.8.0.1", "5.8.1.9", "192.0.2.1"))
	if len(got) != 3 {
		t.Fatalf("explanations = %d, want one per address", len(got))
	}
	if got[0].Address != "5.8.0.1" || got[0].Rule == nil ||
		got[0].Rule.Kind != KindGeoIP || got[0].Rule.Value != "ru" || got[0].Direction != "bypass" {
		t.Errorf("a country = %+v", got[0])
	}
	if got[1].Rule == nil || got[1].Rule.Kind != KindIP ||
		got[1].Rule.Value != "5.8.1.0/24" || got[1].Direction != "block" {
		t.Errorf("a prefix inside the country = %+v", got[1])
	}
	if got[2].Reason != ReasonDefault || got[2].Direction != "tunnel" {
		t.Errorf("an address nothing names = %+v", got[2])
	}
}

func TestTheTunnelSubnetIsExplainedAsWhatItIs(t *testing.T) {
	subject := classifier(t, `{
		"default": "tunnel",
		"rules": [
			{"kind": "ip", "value": "10.0.0.0/8", "direction": "bypass"},
			{"kind": "ip", "value": "10.8.1.0/24", "direction": "tunnel", "origin": "tunnelSubnet"}
		]
	}`)

	got := subject.Explain("", addresses("10.8.1.5", "10.20.0.5"))
	if got[0].Reason != ReasonTunnelSubnet || got[0].Prefix != "10.8.1.0/24" ||
		got[0].Direction != "tunnel" || got[0].Rule != nil {
		t.Errorf("a tunnel peer = %+v", got[0])
	}
	if got[1].Reason != ReasonRule || got[1].Direction != "bypass" {
		t.Errorf("the local network = %+v", got[1])
	}
}

func TestTheResolverIsExplainedAsWhatItIs(t *testing.T) {
	subject := served(t, zonePolicy, "198.18.0.53")

	got := subject.Explain("", addresses("198.18.0.53"))
	if got[0].Reason != ReasonResolver || got[0].Direction != "local" {
		t.Errorf("the resolver = %+v", got[0])
	}
}

func TestALearnedNameIsExplainedAsWrittenWithTheBypass(t *testing.T) {
	subject := learning(t, seeds("blocked.example.com"))

	answer := subject.Explain("blocked.example.com", nil)[0]
	if answer.Direction != "bypassDpi" || !answer.Learned {
		t.Errorf("answer = %+v", answer)
	}
}

// Asking must not count as a use of what the session learned.
func TestAnExplanationLeavesTheMapOfNamesAlone(t *testing.T) {
	subject := classifier(t, zonePolicy)

	subject.Explain("www.example.ru", addresses("198.51.100.7"))
	if subject.Names() != 0 {
		t.Errorf("names = %d, want 0", subject.Names())
	}
}
