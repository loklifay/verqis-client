package awgrouter

import (
	"strings"
	"testing"

	"verqis-awg-router/classify"
)

const connectedBypass = `{"default":"tunnel","rules":[
	{"kind":"connected","value":"192.168.0.0/16","direction":"bypass"},
	{"kind":"connected","value":"10.50.0.0/16","direction":"bypass"}
]}`

func explainedAddress(t *testing.T, subject *Router, address string) string {
	t.Helper()
	answer, err := subject.ExplainRoute("", address)
	if err != nil {
		t.Fatal(err)
	}
	return answer
}

func TestARunningSessionFollowsTheNetworksItIsHanded(t *testing.T) {
	t.Cleanup(func() { classify.SetConnected(nil) })
	subject := running(t, connectedBypass, true)

	if err := subject.SetConnectedNetworks("192.168.1.23/24\n\n10.50.0.0/16\n"); err != nil {
		t.Fatal(err)
	}
	for address, want := range map[string]string{
		"192.168.1.200": `"bypass"`,
		"192.168.2.1":   `"tunnel"`,
		"10.50.7.7":     `"bypass"`,
	} {
		if answer := explainedAddress(t, subject, address); !strings.Contains(answer, want) {
			t.Errorf("%s: %s, want %s", address, answer, want)
		}
	}

	if err := subject.SetConnectedNetworks("10.8.0.2/24"); err != nil {
		t.Fatal(err)
	}
	if answer := explainedAddress(t, subject, "192.168.1.200"); !strings.Contains(answer, `"tunnel"`) {
		t.Errorf("the network left behind still decides: %s", answer)
	}
}

func TestTheNetworksMayBeNamedBeforeTheSessionStarts(t *testing.T) {
	t.Cleanup(func() { classify.SetConnected(nil) })
	if err := NewRouter(nil, nil, nil).SetConnectedNetworks("192.168.1.23/24"); err != nil {
		t.Fatal(err)
	}

	subject := running(t, connectedBypass, true)
	if answer := explainedAddress(t, subject, "192.168.1.200"); !strings.Contains(answer, `"bypass"`) {
		t.Errorf("a session raised after the networks were named: %s", answer)
	}
}

func TestAnUnreadableNetworkChangesNothing(t *testing.T) {
	t.Cleanup(func() { classify.SetConnected(nil) })
	subject := running(t, connectedBypass, true)
	if err := subject.SetConnectedNetworks("192.168.1.23/24"); err != nil {
		t.Fatal(err)
	}

	if err := subject.SetConnectedNetworks("10.50.0.0/16\nnot a network"); err == nil {
		t.Error("an unreadable network was taken")
	}
	if answer := explainedAddress(t, subject, "192.168.1.200"); !strings.Contains(answer, `"bypass"`) {
		t.Errorf("a refused list changed the networks: %s", answer)
	}
}
