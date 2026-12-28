package awgrouter

import (
	"errors"
	"net/netip"
	"strings"
	"testing"

	"verqis-awg-router/classify"
	"verqis-awg-router/resolve"
	"verqis.local/netkit/dnsrecord"
)

func TestARouteIsNotExplainedWithoutASession(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	if _, err := subject.ExplainRoute("example.com", ""); !errors.Is(err, errNoSession) {
		t.Errorf("err = %v, want errNoSession", err)
	}
}

func TestARouteIsExplainedByTheClassifierOfTheSession(t *testing.T) {
	rules, err := classify.ParseRules(
		`{"default":"tunnel","rules":[{"kind":"zone","value":"example.ru","direction":"bypass"}]}`,
	)
	if err != nil {
		t.Fatal(err)
	}
	subject := NewRouter(nil, nil, nil)
	subject.classifier = classify.NewClassifier(rules, nil, nil, nil)

	answer, err := subject.ExplainRoute("www.example.ru", "198.51.100.7, 2001:db8::7")
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{
		`"address":"198.51.100.7"`,
		`"address":"2001:db8::7"`,
		`"direction":"bypass"`,
		`"kind":"zone","value":"example.ru"`,
	} {
		if !strings.Contains(answer, want) {
			t.Errorf("answer %s lacks %s", answer, want)
		}
	}
}

func TestAnUnreadableAddressIsRefused(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	if _, err := subject.ExplainRoute("example.com", "not-an-address"); err == nil {
		t.Error("an unreadable address list was accepted")
	}
}

func TestARecordedNameNamesItsAnswererUnlessItIsRefused(t *testing.T) {
	subject := running(t, `{"default":"tunnel","rules":[{"kind":"zone","value":"example.net","direction":"block"}]}`, true)
	var err error
	subject.resolver, err = resolve.New(resolve.Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort("1.1.1.1:53")},
		Records: dnsrecord.New([]dnsrecord.Record{
			{Name: "api.stand.example", IPv4: "192.0.2.40"},
			{Name: "ads.example.net", IPv4: "192.0.2.60"},
		}),
		Refused: subject.classifier.Refuses,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer subject.resolver.Close()

	for name, recorded := range map[string]bool{
		"api.stand.example": true,
		"www.stand.example": false,
		"ads.example.net":   false,
	} {
		if answer := explained(t, subject, name); strings.Contains(answer, `"route":"record"`) != recorded {
			t.Errorf("%s: %s", name, answer)
		}
	}
}
