package awgrouter

import (
	"errors"
	"net/netip"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"verqis-awg-router/classify"
	"verqis-awg-router/router"
	"verqis.local/netkit/rulelist"
)

const bypassedZone = `{"default":"tunnel","rules":[{"kind":"zone","value":"example.ru","direction":"bypass"}]}`

// running is a router whose session holds [policy], as start leaves it.
func running(t *testing.T, policy string, tunnelled bool) *Router {
	t.Helper()
	rules, err := classify.ParseRules(policy)
	if err != nil {
		t.Fatal(err)
	}
	subject := NewRouter(nil, nil, nil)
	subject.classifier = classify.NewClassifier(rules, nil, nil, nil)
	subject.readClassifier.Store(subject.classifier)
	subject.policy = policy
	subject.tunnelled = tunnelled
	return subject
}

func explained(t *testing.T, subject *Router, name string) string {
	t.Helper()
	answer, err := subject.ExplainRoute(name, "")
	if err != nil {
		t.Fatal(err)
	}
	return answer
}

func TestARunningSessionTakesNewRules(t *testing.T) {
	subject := running(t, bypassedZone, true)

	taken, err := subject.SetPolicy(`{"default":"tunnel","rules":[]}`)
	if err != nil || !taken {
		t.Fatalf("new rules were not taken: %v, %v", taken, err)
	}
	if answer := explained(t, subject, "shop.example.ru"); strings.Contains(answer, `"bypass"`) {
		t.Errorf("the dropped rule still decides: %s", answer)
	}
}

func TestARunningPortTakesNewRules(t *testing.T) {
	subject := NewRouter(nil, nil, nil)
	policy := strings.Replace(bypassedZone, `"default":"tunnel"`, `"default":"bypass"`, 1)
	if err := subject.StartProxy("127.0.0.1:0", "user", "password", 0, "", "", policy, ""); err != nil {
		t.Fatal(err)
	}
	defer subject.Stop()

	taken, err := subject.SetPolicy(`{"default":"bypass","rules":[{"kind":"zone","value":"example.ru","direction":"block"}]}`)
	if err != nil || !taken {
		t.Fatalf("new rules were not taken: %v, %v", taken, err)
	}
	if answer := explained(t, subject, "shop.example.ru"); !strings.Contains(answer, `"block"`) {
		t.Errorf("the port still decides by the former rule: %s", answer)
	}
}

func TestARunningSessionTakesANewBypassSet(t *testing.T) {
	const policy = `{"default":"bypass","rules":[{"kind":"zone","value":"example.ru","direction":"bypass-dpi"}],` +
		`"dpi":{"tls":{"split":["1"]}}}`
	subject := running(t, policy, true)

	taken, err := subject.SetPolicy(strings.Replace(policy, `"split":["1"]`, `"split":["midsld"]`, 1))
	if err != nil || !taken {
		t.Fatalf("a new set was not taken: %v, %v", taken, err)
	}
	strategy := subject.classifier.StrategyFor("shop.example.ru", netip.MustParseAddrPort("192.0.2.7:443"), router.ProtocolTCP)
	if len(strategy.TLS.Split) != 1 || strategy.TLS.Split[0].String() != "midsld" {
		t.Errorf("the next flow is written with %v", strategy.TLS.Split)
	}
}

func TestAPolicyThatChangesMoreThanItsRulesWaitsForARestart(t *testing.T) {
	subject := running(t, bypassedZone, true)

	taken, err := subject.SetPolicy(
		`{"default":"tunnel","rules":[],"dnsTransport":"tls"}`,
	)
	if err != nil || taken {
		t.Fatalf("a new resolver transport was taken on the fly: %v, %v", taken, err)
	}
	if answer := explained(t, subject, "shop.example.ru"); !strings.Contains(answer, `"bypass"`) {
		t.Errorf("a refused policy changed the rules: %s", answer)
	}
}

func TestASessionWithoutATunnelRefusesRulesIntoOne(t *testing.T) {
	subject := running(t, `{"default":"bypass","rules":[]}`, false)

	taken, err := subject.SetPolicy(
		`{"default":"bypass","rules":[{"kind":"zone","value":"example.ru","direction":"tunnel"}]}`,
	)
	if err != nil || taken {
		t.Fatalf("a rule into a tunnel the session lacks was taken: %v, %v", taken, err)
	}
}

func TestNoSessionTakesNoPolicy(t *testing.T) {
	if _, err := NewRouter(nil, nil, nil).SetPolicy(bypassedZone); !errors.Is(err, errNoSession) {
		t.Errorf("err = %v, want errNoSession", err)
	}
}

// A provider's table changes digest and path whenever it changes.
func TestARunningSessionTakesANewProviderTable(t *testing.T) {
	before := `{"default":"tunnel","rules":[],"geoipTables":{"aa":"/old/geoip-aa.dat"}}`
	subject := running(t, before, true)

	taken, err := subject.SetPolicy(`{"default":"tunnel","rules":[],"geoipTables":{"bb":"/new/geoip-bb.dat"}}`)
	if err != nil || !taken {
		t.Fatalf("a new provider table was not taken: %v, %v", taken, err)
	}
}

// A list changes digest and path whenever it changes.
func TestARunningSessionTakesANewRuleList(t *testing.T) {
	subject := running(t, bypassedZone, true)
	data := rulelist.Encode(nil, []string{"example.ru"})
	digest := rulelist.Digest(data)
	path := filepath.Join(t.TempDir(), digest+".list")
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}

	taken, err := subject.SetPolicy(`{"default":"tunnel","rules":[{"kind":"list","value":"` + digest +
		`","direction":"block"}],"ruleLists":{"` + digest + `":` + strconv.Quote(path) + `}}`)
	if err != nil || !taken {
		t.Fatalf("a new rule list was not taken: %v, %v", taken, err)
	}
	if answer := explained(t, subject, "shop.example.ru"); !strings.Contains(answer, `"block"`) {
		t.Errorf("the list does not decide: %s", answer)
	}
}
