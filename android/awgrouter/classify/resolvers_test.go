package classify

import (
	"net/netip"
	"testing"
)

func classifierOf(t *testing.T, document string) *Classifier {
	t.Helper()
	return NewClassifier(parsed(t, document), nil, nil, nil)
}

func TestTheNarrowestRuleNamesTheResolver(t *testing.T) {
	classifier := classifierOf(t, `{"default":"tunnel","resolverRules":[
		{"kind":"zone","value":"corp.example","resolver":"10.0.0.53"},
		{"kind":"domain","value":"nas.corp.example","resolver":"network"},
		{"kind":"zone","value":"broken.example","resolver":"not an address"},
		{"kind":"regex","value":"^a","resolver":"10.0.0.54"}
	]}`)

	for name, want := range map[string]struct {
		resolver string
		ruled    bool
	}{
		"git.corp.example.":  {"10.0.0.53", true},
		"nas.corp.example":   {"", true},
		"www.broken.example": {"", false},
		"a.example":          {"", false},
	} {
		resolver, ruled := classifier.ResolverOf(name)
		got := ""
		if resolver.IsValid() {
			got = resolver.String()
		}
		if got != want.resolver || ruled != want.ruled {
			t.Errorf("%s: asked at %q, ruled %v, want %q %v", name, got, ruled, want.resolver, want.ruled)
		}
	}
}

func TestLocalZonesFollowTheNetworksTheBypassHolds(t *testing.T) {
	t.Cleanup(func() { SetConnected(nil) })
	const rules = `"rules":[
		{"kind":"ip","value":"192.168.0.0/16","direction":"bypass","origin":"localNetwork"},
		{"kind":"connected","value":"10.0.0.0/8","direction":"bypass","origin":"localNetwork"},
		{"kind":"ip","value":"192.168.9.0/24","direction":"tunnel"}
	]`
	classifier := classifierOf(t, `{"default":"tunnel","localNames":true,`+rules+`}`)
	SetConnected([]netip.Prefix{netip.MustParsePrefix("10.20.0.0/16")})

	for name, want := range map[string]bool{
		"nas.lan":                   true,
		"www.example.com":           false,
		"5.1.168.192.in-addr.arpa.": true,
		"5.9.168.192.in-addr.arpa.": false,
		"1.0.20.10.in-addr.arpa.":   true,
		"1.0.30.10.in-addr.arpa.":   false,
	} {
		if got := classifier.InLocalZone(name); got != want {
			t.Errorf("%s: local %v, want %v", name, got, want)
		}
	}

	for _, off := range []string{`{"default":"tunnel",`, `{"default":"tunnel","localNames":true,"tunnelOnlyDns":true,`} {
		if classifierOf(t, off+rules+`}`).InLocalZone("nas.lan") {
			t.Errorf("%s: a local name left the tunnel", off)
		}
	}
}

func TestOnlyARuleThatKeepsANameInKeepsItFromIPv6(t *testing.T) {
	classifier := classifierOf(t, `{"default":"tunnel","rules":[
		{"kind":"zone","value":"inside.example","direction":"tunnel"},
		{"kind":"domain","value":"refused.example","direction":"block"},
		{"kind":"domain","value":"quic.example","direction":"block","network":"udp","ports":"443"},
		{"kind":"domain","value":"past.example","direction":"bypass"}
	]}`)

	for name, want := range map[string]bool{
		"www.inside.example.": true,
		"refused.example":     true,
		"quic.example":        true,
		"past.example":        false,
		"www.example.com":     false,
	} {
		if got := classifier.KeptFromIPv6(name); got != want {
			t.Errorf("%s: kept %v, want %v", name, got, want)
		}
	}
}

func TestANameWrittenWithTheBypassDoesNotLeavePlainly(t *testing.T) {
	classifier := classifierOf(t, `{"default":"bypass","rules":[
		{"kind":"domain","value":"video.example","direction":"bypassDpi"},
		{"kind":"domain","value":"inside.example","direction":"tunnel"}
	]}`)

	for name, want := range map[string]bool{"www.example.com": true, "video.example": false, "inside.example": false} {
		if got := classifier.LeavesPlainly(name); got != want {
			t.Errorf("%s: plainly %v, want %v", name, got, want)
		}
	}
}
