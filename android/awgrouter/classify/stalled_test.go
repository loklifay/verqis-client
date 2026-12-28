package classify

import (
	"net/netip"
	"strconv"
	"testing"
	"time"

	"verqis-awg-router/router"
)

const stalledPolicy = `{
	"default": "bypass",
	"stalledToTunnel": true,
	"rules": [
		{"kind": "domain", "value": "bank.example", "direction": "bypass"},
		{"kind": "zone", "value": "home.example", "direction": "bypass"},
		{"kind": "regex", "value": "^shop[0-9]+\\.", "direction": "bypass"},
		{"kind": "ip", "value": "198.51.100.0/24", "direction": "bypass"},
		{"kind": "domain", "value": "inside.example", "direction": "tunnel"}
	]
}`

var stalledAddress = netip.MustParseAddrPort("203.0.113.7:443")

// moving is a classifier of a session under a tunnel.
func moving(t *testing.T, document string) *Classifier {
	t.Helper()
	subject := classifier(t, document)
	subject.MoveStalled()
	return subject
}

// die is two dead flows to [name] with a flow to somebody else answered between them.
func die(subject *Classifier, name string, target netip.AddrPort) {
	subject.NoteFrozen(name, target, subject.Epoch())
	subject.Heard("alive.example")
	subject.NoteFrozen(name, target, subject.Epoch())
}

func directed(subject *Classifier, name string) router.Direction {
	return subject.DirectionFor(name, stalledAddress, router.ProtocolTCP)
}

func TestASiteThatKeepsDyingPastTheTunnelGoesIntoIt(t *testing.T) {
	subject := moving(t, stalledPolicy)

	subject.NoteFrozen("video.example", stalledAddress, subject.Epoch())
	subject.Heard("alive.example")
	if got := directed(subject, "video.example"); got != router.DirectionDirect {
		t.Fatalf("one dead flow sent the site %s", got)
	}
	subject.NoteFrozen("Video.Example.", stalledAddress, subject.Epoch())

	if got := directed(subject, "video.example"); got != router.DirectionTunnel {
		t.Errorf("the site goes %s, want into the tunnel", got)
	}
	if got := directed(subject, "alive.example"); got != router.DirectionDirect {
		t.Errorf("another site goes %s", got)
	}
	if got := subject.DirectionFor("", stalledAddress, router.ProtocolUDP); got != router.DirectionTunnel {
		t.Errorf("a nameless flow to the same address goes %s, want after its site", got)
	}
	if got := subject.StalledNames(); got != "video.example" {
		t.Errorf("names = %q, want the site without its address", got)
	}
}

func TestASiteARuleNamesStaysPastTheTunnel(t *testing.T) {
	for _, test := range []struct{ name, address string }{
		{"bank.example", "203.0.113.7"},
		{"tv.home.example", "203.0.113.7"},
		{"shop7.example", "203.0.113.7"},
		{"anything.example", "198.51.100.4"},
		{"router.example", "192.168.1.1"},
		{"carrier.example", "100.64.3.1"},
	} {
		subject := moving(t, stalledPolicy)
		target := netip.MustParseAddrPort(test.address + ":443")
		die(subject, test.name, target)

		if got := subject.DirectionFor(test.name, target, router.ProtocolTCP); got != router.DirectionDirect {
			t.Errorf("%s at %s goes %s, want past the tunnel", test.name, test.address, got)
		}
		if got := subject.StalledNames(); got != "" {
			t.Errorf("%s is on the list", got)
		}
	}
}

func TestANamelessDatagramFollowsTheSiteOfItsAddress(t *testing.T) {
	subject := moving(t, stalledPolicy)
	die(subject, "video.example", stalledAddress)

	for target, want := range map[string]router.Direction{
		"203.0.113.7:50001": router.DirectionTunnel,
		"203.0.113.8:50001": router.DirectionDirect,
	} {
		direction, verdict := subject.Decide(flowTo(router.ProtocolUDP, target), []byte("not a QUIC initial"))
		if direction != want || verdict != router.VerdictForward {
			t.Errorf("a datagram to %s goes %s (%v), want %s", target, direction, verdict, want)
		}
	}
}

func TestAnUnreadFlowFollowsTheSiteOfItsAddress(t *testing.T) {
	refusing := `{"default":"bypass","stalledToTunnel":true,"rules":[` +
		`{"kind":"domain","value":"ads.example","direction":"block"}]}`
	plain := `{"default":"bypass","stalledToTunnel":true,"rules":[]}`

	for _, test := range []struct {
		document     string
		moved, other router.Direction
	}{
		{plain, router.DirectionTunnel, router.DirectionDirect},
		{stalledPolicy, router.DirectionTunnel, router.DirectionBlock},
		{refusing, router.DirectionBlock, router.DirectionBlock},
	} {
		subject := moving(t, test.document)
		die(subject, "video.example", stalledAddress)

		if got := subject.Undecided(stalledAddress, router.ProtocolUDP); got != test.moved {
			t.Errorf("under %s an unread flow to the moved address goes %s, want %s", test.document, got, test.moved)
		}
		if got := subject.Undecided(netip.MustParseAddrPort("203.0.113.8:443"), router.ProtocolUDP); got != test.other {
			t.Errorf("under %s an unread flow to another address goes %s, want %s", test.document, got, test.other)
		}
	}
}

func TestASiteHeldToAPortByItsRuleMovesOnAnother(t *testing.T) {
	document := `{"default":"bypass","stalledToTunnel":true,"rules":[` +
		`{"kind":"domain","value":"video.example","direction":"bypass","network":"tcp","ports":"443"}]}`

	subject := moving(t, document)
	die(subject, "video.example", stalledAddress)
	if got := subject.StalledNames(); got != "" {
		t.Errorf("the flows a rule promised moved %q", got)
	}

	other := netip.AddrPortFrom(stalledAddress.Addr(), 8443)
	die(subject, "video.example", other)
	if got := subject.DirectionFor("video.example", other, router.ProtocolTCP); got != router.DirectionTunnel {
		t.Errorf("a flow no rule names goes %s, want into the tunnel", got)
	}
	if got := directed(subject, "video.example"); got != router.DirectionDirect {
		t.Errorf("the flow the rule names goes %s", got)
	}
}

func TestANameAListSortsStaysOutAtALocalAddress(t *testing.T) {
	path, digest := ruleList(t, nil, []string{"listed.example"})
	document := `{
		"default": "tunnel",
		"stalledToTunnel": true,
		"ruleLists": {"` + digest + `": ` + strconv.Quote(path) + `},
		"rules": [{"kind": "list", "value": "` + digest + `", "direction": "bypass"}]
	}`
	const name = "www.listed.example"
	locals := []string{"192.168.1.1:443", "100.64.3.1:443", "[fd00::7]:443"}

	for _, local := range locals {
		subject := moving(t, document)
		die(subject, name, netip.MustParseAddrPort(local))
		if got := subject.StalledNames(); got != "" {
			t.Errorf("flows that died at %s moved %q", local, got)
		}
	}

	subject := moving(t, document)
	die(subject, name, stalledAddress)
	for _, local := range locals {
		if got := subject.DirectionFor(name, netip.MustParseAddrPort(local), router.ProtocolTCP); got != router.DirectionDirect {
			t.Errorf("the moved name answered with %s goes %s, want past the tunnel", local, got)
		}
	}
	if got := directed(subject, name); got != router.DirectionTunnel {
		t.Errorf("the moved name at its public address goes %s", got)
	}
	if subject.LeavesPlainly(name) {
		t.Error("the moved name is still said to leave past the tunnel")
	}
}

func TestASiteARuleNamesLaterIsResolvedTheWayItGoes(t *testing.T) {
	subject := moving(t, stalledPolicy)
	ruled := parsed(t, `{"default":"bypass","stalledToTunnel":true,"rules":[`+
		`{"kind":"domain","value":"video.example","direction":"bypass"}]}`)
	die(subject, "video.example", stalledAddress)

	for _, step := range []struct {
		about   string
		rules   Rules
		outside bool
	}{
		{"moved", parsed(t, stalledPolicy), false},
		{"named by a rule", ruled, true},
		{"named by none again", parsed(t, stalledPolicy), false},
	} {
		subject.SetRules(step.rules)
		if got := directed(subject, "video.example") == router.DirectionDirect; got != step.outside {
			t.Errorf("%s: flows leave past the tunnel = %v, want %v", step.about, got, step.outside)
		}
		if got := subject.LeavesPlainly("video.example"); got != step.outside {
			t.Errorf("%s: resolved past the tunnel = %v, want %v", step.about, got, step.outside)
		}
	}
}

func TestASiteSortedByACountryOrAListMoves(t *testing.T) {
	countries := geoTable(t, map[string][]string{"ru": {"203.0.113.0/24"}})
	path, digest := ruleList(t, nil, []string{"listed.example"})
	document := `{
		"default": "tunnel",
		"stalledToTunnel": true,
		"geoipPath": ` + strconv.Quote(countries) + `,
		"ruleLists": {"` + digest + `": ` + strconv.Quote(path) + `},
		"rules": [
			{"kind": "geoip", "value": "ru", "direction": "bypass"},
			{"kind": "list", "value": "` + digest + `", "direction": "bypass"}
		]
	}`
	for _, name := range []string{"country.example", "www.listed.example"} {
		subject := moving(t, document)
		if got := directed(subject, name); got != router.DirectionDirect {
			t.Fatalf("%s starts %s", name, got)
		}
		die(subject, name, stalledAddress)
		if got := directed(subject, name); got != router.DirectionTunnel {
			t.Errorf("%s goes %s, want into the tunnel", name, got)
		}
	}
}

// A lost network kills every flow alike, so nothing is learned from it.
func TestNothingMovesWhileNobodyElseIsAnswered(t *testing.T) {
	list := newStalledList()
	list.Heard("alive.example", noon.Add(-time.Second))
	for second := range 5 {
		at := noon.Add(time.Duration(second) * time.Second)
		list.Heard("video.example", at)
		if list.Note("video.example", stalledAddress.Addr(), at, list.Epoch()) {
			t.Fatalf("the site moved at %d s on its own answers alone", second)
		}
	}
	list.Heard("alive.example", noon.Add(6*time.Second))
	if !list.Note("video.example", stalledAddress.Addr(), noon.Add(7*time.Second), list.Epoch()) {
		t.Error("the site stayed once another was answered")
	}
}

func TestTheWindowOfDeadFlowsRunsOut(t *testing.T) {
	list := newStalledList()
	list.Note("video.example", stalledAddress.Addr(), noon, list.Epoch())
	list.Heard("alive.example", noon.Add(2*time.Minute))
	if list.Note("video.example", stalledAddress.Addr(), noon.Add(2*time.Minute), list.Epoch()) {
		t.Error("two flows two minutes apart moved the site")
	}
}

func TestAFlowFromBeforeANetworkChangeMovesNothing(t *testing.T) {
	subject := moving(t, stalledPolicy)
	die(subject, "video.example", stalledAddress)
	before := subject.Epoch()
	subject.NetworkChanged()

	subject.Heard("alive.example")
	for range 2 {
		subject.NoteFrozen("news.example", stalledAddress, before)
	}
	if got := subject.StalledNames(); got != "video.example" {
		t.Errorf("names = %q, want only what had moved", got)
	}
}

func TestAForgottenSiteLeavesPastTheTunnelAgain(t *testing.T) {
	subject := moving(t, stalledPolicy)
	die(subject, "video.example", stalledAddress)
	die(subject, "news.example", stalledAddress)

	subject.ForgetAutoName("video.example")
	if got := directed(subject, "video.example"); got != router.DirectionDirect {
		t.Errorf("the forgotten site goes %s", got)
	}
	if got := directed(subject, "news.example"); got != router.DirectionTunnel {
		t.Errorf("the other site goes %s", got)
	}
	subject.ForgetAuto()
	if got := subject.StalledNames(); got != "" {
		t.Errorf("names = %q after forgetting all", got)
	}
}

func TestTheSwitchActsOnTheRunningSession(t *testing.T) {
	subject := moving(t, stalledPolicy)
	die(subject, "video.example", stalledAddress)
	subject.SetRules(parsed(t, `{"default":"bypass","rules":[]}`))
	if got := directed(subject, "video.example"); got != router.DirectionDirect {
		t.Errorf("with the switch off the site goes %s", got)
	}

	subject = moving(t, `{"default":"bypass","rules":[]}`)
	die(subject, "video.example", stalledAddress)
	if got := subject.StalledNames(); got != "" {
		t.Errorf("a session not asked to moved %q", got)
	}
}

func TestASessionWithoutATunnelMovesNothing(t *testing.T) {
	subject := classifier(t, stalledPolicy)
	die(subject, "video.example", stalledAddress)
	if got := directed(subject, "video.example"); got != router.DirectionDirect {
		t.Errorf("the site goes %s", got)
	}
}

func TestAnExplanationSaysTheSiteWasMoved(t *testing.T) {
	subject := moving(t, stalledPolicy)
	die(subject, "video.example", stalledAddress)

	for _, answer := range subject.Explain("video.example", []netip.Addr{stalledAddress.Addr()}) {
		if answer.Direction != "tunnel" || !answer.Moved {
			t.Errorf("answer = %+v", answer)
		}
	}
	if answer := subject.Explain("inside.example", nil)[0]; answer.Moved {
		t.Errorf("a rule into the tunnel is explained as a move: %+v", answer)
	}
}
