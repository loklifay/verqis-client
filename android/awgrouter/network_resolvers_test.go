package awgrouter

import (
	"testing"

	"verqis-awg-router/classify"
	"verqis-awg-router/resolve"
)

func TestANameIsPlacedByItsRuleThenItsZoneThenItsDirection(t *testing.T) {
	rules, err := classify.ParseRules(`{"default":"tunnel","localNames":true,"resolveBypassLocally":true,
		"rules":[{"kind":"zone","value":"past.example","direction":"bypass"}],
		"resolverRules":[
			{"kind":"domain","value":"nas.lan","resolver":"10.0.0.53"},
			{"kind":"domain","value":"files.past.example","resolver":"10.0.0.53"},
			{"kind":"zone","value":"corp.example","resolver":"network"}
		]}`)
	if err != nil {
		t.Fatal(err)
	}
	place := placeOf(classify.NewClassifier(rules, nil, nil, nil))

	for name, want := range map[string]struct {
		where  resolve.Where
		direct bool
	}{
		"nas.lan":            {resolve.AtNamed, false},
		"files.past.example": {resolve.AtNamed, true},
		"git.corp.example":   {resolve.AtNetworkOnly, false},
		"printer.lan":        {resolve.AtLocalZone, false},
		"www.past.example":   {resolve.AtNetwork, false},
		"www.example.com":    {resolve.AtUpstream, false},
	} {
		if got := place(name); got.Where != want.where || got.Direct != want.direct {
			t.Errorf("%s: placed at %v, direct %v, want %v %v", name, got.Where, got.Direct, want.where, want.direct)
		}
	}
}

func TestAnotherNetworkWithTheSameResolversIsAnotherNetwork(t *testing.T) {
	subject := NewRouter(nil, nil, nil)
	if err := subject.SetNetworkResolvers("192.168.1.1\n\nfe80::1%3\n"); err != nil {
		t.Fatal(err)
	}
	first := subject.network.Load()
	if err := subject.SetNetworkResolvers("192.168.1.1\nfe80::1%3"); err != nil {
		t.Fatal(err)
	}
	second := subject.network.Load()
	if first == second {
		t.Error("the new network was taken for the one left")
	}
	if err := subject.SetNetworkResolvers("192.168.1.1\nnot an address"); err == nil {
		t.Error("an unreadable list was taken")
	}
	if subject.network.Load() != second {
		t.Error("an unreadable list changed the network")
	}
}
