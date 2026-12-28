package classify

import (
	"net/netip"
	"testing"

	"verqis-awg-router/router"
)

func flowTo(protocol uint8, target string) router.Flow {
	return router.Flow{
		Protocol: protocol,
		Source:   netip.MustParseAddrPort("10.8.1.2:51234"),
		Target:   netip.MustParseAddrPort(target),
	}
}

// to is a stream to [address] on the port of TLS.
func to(address netip.Addr) netip.AddrPort {
	return netip.AddrPortFrom(address, 443)
}

func classifier(t *testing.T, document string) *Classifier {
	t.Helper()
	return NewClassifier(parsed(t, document), nil, nil, nil)
}

// served is a classifier with a resolver of its own, as in a session with a name rule.
func served(t *testing.T, document string, address string) *Classifier {
	t.Helper()
	return NewClassifier(parsed(t, document), ownedAddress(address), nil, nil)
}

// ownedAddress stands in for the resolver and answers only whether an address is ours.
type ownedAddress string

func (o ownedAddress) Owns(address netip.Addr) bool {
	return address == netip.MustParseAddr(string(o))
}

// learn puts a name in the map the way a session does, through a DNS answer.
func learn(t *testing.T, subject *Classifier, name string, address string) {
	t.Helper()
	subject.ObserveDNS(response(t, name+".", answerA(t, name+".", address)))
}

func TestAKnownAddressIsDecidedAtOnce(t *testing.T) {
	subject := classifier(t, zonePolicy)
	learn(t, subject, "www.example.ru", "198.51.100.7")

	direction, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil)
	if direction != router.DirectionTunnel || verdict != router.VerdictForward {
		t.Errorf("decision = %v, %v", direction, verdict)
	}
}

func TestANameIsExposedByItsRuleOrTheDefault(t *testing.T) {
	subject := classifier(t, zonePolicy)

	for name, want := range map[string]bool{
		"www.example.ru.": false,
		"ADS.example.ru":  true,
		"www.example.com": true,
	} {
		if got := subject.Exposed(name, nil); got != want {
			t.Errorf("%s: exposed = %v, want %v", name, got, want)
		}
	}
}

func TestANameIsExposedByARuleAboutTheAddressItIsHintedAt(t *testing.T) {
	subject := classifier(t, `{"default":"tunnel","rules":[`+
		`{"kind":"ip","value":"104.16.0.0/12","direction":"bypass"}]}`)

	if subject.Exposed("example.org", nil) {
		t.Error("a name with no hint was exposed by an address rule")
	}
	hinted := []netip.Addr{netip.MustParseAddr("198.51.100.7"), netip.MustParseAddr("104.21.32.39")}
	if !subject.Exposed("example.org", hinted) {
		t.Error("a name hinted at an address past the tunnel was not exposed")
	}
	if subject.Exposed("example.org", hinted[:1]) {
		t.Error("a name hinted only at an address inside the tunnel was exposed")
	}
}

func TestWithoutNameRulesEverythingTakesTheDefault(t *testing.T) {
	subject := classifier(t, `{"default":"tunnel","rules":[]}`)

	for _, protocol := range []uint8{router.ProtocolTCP, router.ProtocolUDP} {
		direction, verdict := subject.Decide(flowTo(protocol, "198.51.100.7:443"), nil)
		if direction != router.DirectionTunnel || verdict != router.VerdictForward {
			t.Errorf("protocol %d: %v, %v", protocol, direction, verdict)
		}
	}
}

// AmneziaWG's own socket is protected and never reaches the classifier, so a
// flow to the server that does is the app's SSH.
func TestTheServerIsAnAddressLikeAnyOther(t *testing.T) {
	subject := classifier(t, `{"default":"tunnel","rules":[{"kind":"zone","value":"ru","direction":"bypass"}]}`)

	direction, _ := subject.Decide(flowTo(router.ProtocolTCP, "203.0.113.10:22"), nil)
	if direction != router.DirectionTunnel {
		t.Errorf("direction = %v, want the tunnel", direction)
	}
}

func TestAnUnknownConnectionIsSentToTheSlowPath(t *testing.T) {
	subject := classifier(t, zonePolicy)

	_, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil)
	if verdict != router.VerdictSniff {
		t.Errorf("verdict = %v, want sniff", verdict)
	}
}

func TestAQUICInitialIsReadAndDecided(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypass",
		"rules": [{"kind": "domain", "value": "example.com", "direction": "tunnel"}]
	}`)

	direction, verdict := subject.Decide(
		flowTo(router.ProtocolUDP, "198.51.100.7:443"),
		mustDecode(t, clientInitialV1),
	)
	if direction != router.DirectionTunnel || verdict != router.VerdictForward {
		t.Errorf("decision = %v, %v", direction, verdict)
	}
	if len(subject.holds) != 0 {
		t.Error("a decided flow is still being held")
	}
}

func TestADatagramThatIsNotQUICIsNotHeld(t *testing.T) {
	subject := classifier(t, zonePolicy)

	direction, verdict := subject.Decide(
		flowTo(router.ProtocolUDP, "198.51.100.7:443"),
		[]byte("not a quic packet at all"),
	)
	if direction != router.DirectionDirect || verdict != router.VerdictForward {
		t.Errorf("decision = %v, %v", direction, verdict)
	}
}

// The half-read hello of a decided flow must be released, or the bound fills with flows nobody waits on.
func TestAFlowDecidedByANameLearnedMeanwhileIsNoLongerHeld(t *testing.T) {
	subject := classifier(t, zonePolicy)
	hello := realClientHello(t)
	flow := flowTo(router.ProtocolUDP, "198.51.100.7:443")
	identifier := []byte{1, 2, 3, 4, 5, 6, 7, 8}

	first := buildInitial(t, quicVersion1, identifier, 0, hello[:len(hello)/2])
	if _, verdict := subject.Decide(flow, first); verdict != router.VerdictHold {
		t.Fatalf("the first half was not held: %v", verdict)
	}
	learn(t, subject, "video.example.ru", "198.51.100.7")

	second := buildInitial(t, quicVersion1, identifier, uint64(len(hello)/2), hello[len(hello)/2:])
	if _, verdict := subject.Decide(flow, second); verdict != router.VerdictForward {
		t.Errorf("verdict = %v, want forward", verdict)
	}
	if len(subject.holds) != 0 {
		t.Error("a decided flow is still being held")
	}
}

func TestTooManyHeldFlowsAreDecidedUnread(t *testing.T) {
	subject := classifier(t, zonePolicy)
	hello := realClientHello(t)
	partial := buildInitial(t, quicVersion1, []byte{1, 2, 3, 4, 5, 6, 7, 8}, 0, hello[:len(hello)/2])

	for port := range defaultHoldLimit {
		flow := router.Flow{
			Protocol: router.ProtocolUDP,
			Source:   netip.AddrPortFrom(netip.MustParseAddr("10.8.1.2"), uint16(40000+port)),
			Target:   netip.MustParseAddrPort("198.51.100.7:443"),
		}
		if _, verdict := subject.Decide(flow, partial); verdict != router.VerdictHold {
			t.Fatalf("flow %d was not held: %v", port, verdict)
		}
	}

	overflow := router.Flow{
		Protocol: router.ProtocolUDP,
		Source:   netip.MustParseAddrPort("10.8.1.2:60000"),
		Target:   netip.MustParseAddrPort("198.51.100.7:443"),
	}
	direction, verdict := subject.Decide(overflow, partial)
	if verdict != router.VerdictForward {
		t.Errorf("the flow past the bound was held anyway: %v", verdict)
	}
	// The default would send the unread flow past a zone the policy puts in the tunnel.
	if direction != router.DirectionBlock {
		t.Errorf("the flow past the bound went %v", direction)
	}
	if subject.Crowded() != 1 {
		t.Errorf("crowded = %d, want 1", subject.Crowded())
	}
	if subject.Unnamed() != 0 {
		t.Errorf("unnamed = %d, want 0: nobody looked at that flow", subject.Unnamed())
	}
}

func TestAnUnreadableNameIsCountedAndDefaulted(t *testing.T) {
	subject := classifier(t, zonePolicy)

	unknown := netip.MustParseAddr("198.51.100.7")
	if direction := subject.ForName("", to(unknown)); direction != router.DirectionDirect {
		t.Errorf("direction = %v, want the default", direction)
	}
	if subject.Unnamed() != 1 || subject.Sniffed() != 1 {
		t.Errorf("unnamed = %d, sniffed = %d", subject.Unnamed(), subject.Sniffed())
	}
	if direction := subject.ForName("www.example.ru", to(unknown)); direction != router.DirectionTunnel {
		t.Errorf("direction = %v, want the tunnel", direction)
	}
}

func TestResetForgetsWhatWasLearned(t *testing.T) {
	subject := classifier(t, zonePolicy)
	learn(t, subject, "www.example.ru", "198.51.100.7")

	subject.Reset()
	if subject.Names() != 0 {
		t.Errorf("the map still holds %d names", subject.Names())
	}
}

// A datagram nothing can be read out of still has only the old network's name to go by.
func TestANameFromTheNetworkLeftBehindDoesNotDecideANewStream(t *testing.T) {
	subject := classifier(t, zonePolicy)
	learn(t, subject, "www.example.ru", "198.51.100.7")
	if direction, _ := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil); direction != router.DirectionTunnel {
		t.Fatalf("before the change: direction = %v", direction)
	}

	subject.NetworkChanged()

	if _, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:8443"), nil); verdict != router.VerdictSniff {
		t.Errorf("a new stream: verdict = %v, want sniff", verdict)
	}
	if name, known := subject.KnownName(to(netip.MustParseAddr("198.51.100.7")), router.ProtocolTCP); known {
		t.Errorf("the slow path was told the address is %q", name)
	}
	direction, verdict := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), []byte("not a quic packet at all"))
	if direction != router.DirectionTunnel || verdict != router.VerdictForward {
		t.Errorf("an unreadable datagram: decision = %v, %v", direction, verdict)
	}
}

func TestAnAnswerOnTheNetworkJoinedReplacesTheNamesOfTheOneLeft(t *testing.T) {
	subject := classifier(t, zonePolicy)
	learn(t, subject, "www.example.ru", "198.51.100.7")

	subject.NetworkChanged()
	learn(t, subject, "printer.example.com", "198.51.100.7")

	direction, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil)
	if direction != router.DirectionDirect || verdict != router.VerdictForward {
		t.Errorf("decision = %v, %v", direction, verdict)
	}
	if subject.Contested() != 0 {
		t.Errorf("contested = %d, want 0", subject.Contested())
	}
}

func TestALateAnswerBelongsToTheNetworkItsQuestionWasAskedOn(t *testing.T) {
	subject := classifier(t, zonePolicy)
	late := response(t, "www.example.ru.", answerA(t, "www.example.ru.", "198.51.100.7"))
	first, second := subject.ObserveQuestion(), subject.ObserveQuestion()

	subject.NetworkChanged()
	first(late)

	if _, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil); verdict != router.VerdictSniff {
		t.Errorf("a new stream: verdict = %v, want sniff", verdict)
	}
	direction, _ := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), []byte("not a quic packet at all"))
	if direction != router.DirectionTunnel {
		t.Errorf("an unreadable datagram went %v, want by the only name there is", direction)
	}

	learn(t, subject, "printer.example.com", "198.51.100.7")
	second(late)

	if name, known := subject.KnownName(to(netip.MustParseAddr("198.51.100.7")), router.ProtocolTCP); !known || name != "printer.example.com" {
		t.Errorf("after both answers the address is %q, %v, want the new network's name", name, known)
	}
	if subject.Contested() != 0 {
		t.Errorf("contested = %d, want 0", subject.Contested())
	}
}

func TestTheServerIsNamedLikeAnyOtherAddress(t *testing.T) {
	subject := classifier(t, zonePolicy)
	message := response(t, "vpn.example.ru.", answerA(t, "vpn.example.ru.", "203.0.113.10"))

	subject.ObserveDNS(message)
	if _, known := subject.KnownName(to(netip.MustParseAddr("203.0.113.10")), router.ProtocolTCP); !known {
		t.Error("the server's name was dropped")
	}
}

func TestAContestedAddressIsSentToTheSlowPath(t *testing.T) {
	subject := classifier(t, zonePolicy)
	shared := netip.MustParseAddr("198.51.100.7")

	learn(t, subject, "www.example.ru", shared.String())
	learn(t, subject, "ads.example.ru", shared.String())

	if subject.Contested() != 1 {
		t.Fatalf("contested = %d, want 1", subject.Contested())
	}
	if name, known := subject.KnownName(to(shared), router.ProtocolTCP); known {
		t.Errorf("the slow path was told a contested address is %q", name)
	}
	if _, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil); verdict != router.VerdictSniff {
		t.Errorf("verdict = %v, want sniff", verdict)
	}
}

// Either order of answers.
func TestNewRulesContestAnAddressTheirNamesNowDisagreeAbout(t *testing.T) {
	const together = `{"default":"bypass","rules":[{"kind":"zone","value":"example.ru","direction":"tunnel"}]}`
	const apart = `{"default":"bypass","rules":[
		{"kind":"zone","value":"example.ru","direction":"tunnel"},
		{"kind":"domain","value":"a.example.ru","direction":"bypass"}
	]}`
	for _, order := range [][]string{{"b.example.ru", "a.example.ru"}, {"a.example.ru", "b.example.ru"}} {
		subject := classifier(t, together)
		for _, name := range order {
			learn(t, subject, name, "198.51.100.7")
		}

		subject.SetRules(parsed(t, apart))

		if name, known := subject.KnownName(to(netip.MustParseAddr("198.51.100.7")), router.ProtocolTCP); known {
			t.Errorf("%v: the map answered %q for an address its names now disagree about", order, name)
		}
		if _, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil); verdict != router.VerdictSniff {
			t.Errorf("%v: verdict = %v, want sniff", order, verdict)
		}
	}
}

func TestTheResolverIsAnsweredHere(t *testing.T) {
	subject := served(t, zonePolicy, "198.18.0.53")

	direction, verdict := subject.Decide(flowTo(router.ProtocolUDP, "198.18.0.53:53"), nil)
	if direction != router.DirectionLocal || verdict != router.VerdictForward {
		t.Errorf("decision = %v, %v, want local and forward", direction, verdict)
	}

	// The probe for an encrypted resolver goes to the same address on another port.
	direction, verdict = subject.Decide(flowTo(router.ProtocolTCP, "198.18.0.53:853"), nil)
	if direction != router.DirectionLocal || verdict != router.VerdictForward {
		t.Errorf("the probe = %v, %v, want local and forward", direction, verdict)
	}
}

// A device whose Private DNS points elsewhere still asks our resolver for that
// resolver's name, so only the connection to port 853 tells.
func TestAFlowToSomebodyElsesEncryptedResolverIsNoticed(t *testing.T) {
	subject := served(t, zonePolicy, "198.18.0.53")
	if subject.ResolvedElsewhereAt() != 0 {
		t.Fatal("something was noticed before anything happened")
	}

	// The system probing our own resolver is not the device resolving elsewhere.
	subject.Decide(flowTo(router.ProtocolTCP, "198.18.0.53:853"), nil)
	if subject.ResolvedElsewhereAt() != 0 {
		t.Error("the probe against our own resolver was taken for somebody else")
	}

	subject.Decide(flowTo(router.ProtocolTCP, "8.8.4.4:853"), nil)
	if subject.ResolvedElsewhereAt() == 0 {
		t.Error("a connection to another encrypted resolver was not noticed")
	}
}

// The system moves every name to a resolver it can ask over TLS, past the
// server's own beside it.
func TestAPlainResolverIsRefusedEveryEncryptedTransport(t *testing.T) {
	const plain = `"plainResolvers":["1.0.0.1","2606:4700:4700::1001"]`
	for _, document := range []string{
		`{"default":"tunnel",` + plain + `}`,
		`{"default":"tunnel",` + plain + `,"rules":[{"kind":"ip","value":"1.0.0.1","direction":"bypass"}]}`,
	} {
		subject := classifier(t, document)
		for _, refused := range []router.Flow{
			flowTo(router.ProtocolTCP, "1.0.0.1:853"),
			flowTo(router.ProtocolUDP, "1.0.0.1:853"),
			flowTo(router.ProtocolUDP, "1.0.0.1:443"),
			flowTo(router.ProtocolTCP, "[2606:4700:4700::1001]:853"),
		} {
			direction, verdict := subject.Decide(refused, nil)
			if direction != router.DirectionBlock || verdict != router.VerdictForward {
				t.Errorf("%v = %v, %v, want block and forward", refused, direction, verdict)
			}
		}
		for _, carried := range []router.Flow{
			flowTo(router.ProtocolUDP, "1.0.0.1:53"),
			flowTo(router.ProtocolTCP, "1.0.0.1:443"),
			flowTo(router.ProtocolTCP, "8.8.4.4:853"),
		} {
			if direction, _ := subject.Decide(carried, nil); direction == router.DirectionBlock {
				t.Errorf("%v was refused", carried)
			}
		}
	}
}

func TestANameBeatsTheAddressItResolvedTo(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypass",
		"rules": [
			{"kind": "zone", "value": "ru", "direction": "tunnel"},
			{"kind": "ip", "value": "198.51.100.0/24", "direction": "bypass"},
			{"kind": "ip", "value": "203.0.113.0/24", "direction": "tunnel"}
		]
	}`)
	learn(t, subject, "www.example.ru", "198.51.100.7")

	direction, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil)
	if direction != router.DirectionTunnel || verdict != router.VerdictForward {
		t.Errorf("a named address = %v, %v, want the tunnel", direction, verdict)
	}

	direction, verdict = subject.Decide(flowTo(router.ProtocolTCP, "203.0.113.5:443"), nil)
	if direction != router.DirectionTunnel || verdict != router.VerdictForward {
		t.Errorf("an address rule = %v, %v, want the tunnel", direction, verdict)
	}
}

func TestAnAddressRuleKeepsAConnectionOffTheSlowPath(t *testing.T) {
	subject := classifier(t, `{
		"default": "tunnel",
		"rules": [
			{"kind": "zone", "value": "ru", "direction": "bypass"},
			{"kind": "ip", "value": "198.51.100.0/24", "direction": "bypass"}
		]
	}`)

	direction, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil)
	if direction != router.DirectionDirect || verdict != router.VerdictForward {
		t.Errorf("decision = %v, %v", direction, verdict)
	}
	if subject.Sniffed() != 0 {
		t.Errorf("the slow path was entered %d times", subject.Sniffed())
	}
}

func TestAQUICInitialIsBlockedWhenItsNameBlocksQUIC(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypass",
		"rules": [{"kind": "domain", "value": "example.com", "direction": "bypassDpi", "profile": "yt"}],
		"dpi": {"tls": {"split": ["midsld"]}},
		"dpiStrategies": {"yt": {"tls": {"split": ["1"]}, "blockQuic": true}}
	}`)

	direction, verdict := subject.Decide(
		flowTo(router.ProtocolUDP, "198.51.100.7:443"),
		mustDecode(t, clientInitialV1),
	)
	if direction != router.DirectionBlock || verdict != router.VerdictForward {
		t.Errorf("the QUIC initial decided %v, %v; wanted it blocked", direction, verdict)
	}
}

// A name known from DNS never takes the path that reads the Initial, and the block must hold there too.
func TestAQUICInitialToAKnownNameIsBlockedToo(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypass",
		"rules": [{"kind": "domain", "value": "example.com", "direction": "bypassDpi"}],
		"dpi": {"tls": {"split": ["-1"]}, "blockQuic": true}
	}`)
	learn(t, subject, "example.com", "198.51.100.7")

	direction, _ := subject.Decide(
		flowTo(router.ProtocolUDP, "198.51.100.7:443"),
		mustDecode(t, clientInitialV1),
	)
	if direction != router.DirectionBlock {
		t.Errorf("the QUIC initial of a known name went %v", direction)
	}

	direction, _ = subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), []byte{0, 1, 0, 0})
	if direction != router.DirectionDirectDPI {
		t.Errorf("a datagram that is not QUIC went %v", direction)
	}
}

func TestTheStrategyOfANameIsTheOneItsRuleNamed(t *testing.T) {
	subject := classifier(t, servicesPolicy)

	if got := subject.StrategyFor("youtube.com", to(anywhere), router.ProtocolTCP); got.TLS.FakeName != "www.google.com" {
		t.Errorf("youtube.com was written with %+v", got.TLS)
	}
	if got := subject.StrategyFor("plain.example.com", to(anywhere), router.ProtocolTCP); got.TLS.FakeName != "" || len(got.TLS.Split) != 1 {
		t.Errorf("a name with no profile did not take the session strategy: %+v", got.TLS)
	}
}

func bindingRequest() []byte {
	return append([]byte{0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xa4, 0x42}, make([]byte, 12)...)
}

// A binding request past the tunnel would tell a page in the tunnel the device's own address.
func TestABindingRequestPastTheTunnelIsKeptInside(t *testing.T) {
	subject := classifier(t, `{
		"default": "tunnel",
		"rules": [{"kind": "zone", "value": "ru", "direction": "bypass"}],
		"stunInTunnel": true
	}`)
	learn(t, subject, "stun.example.ru", "198.51.100.7")

	direction, _ := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), bindingRequest())
	if direction != router.DirectionTunnel {
		t.Errorf("a binding request went %v", direction)
	}
	direction, _ = subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), []byte("not a binding request"))
	if direction != router.DirectionDirect {
		t.Errorf("another datagram to the same address went %v", direction)
	}
	direction, _ = subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:3478"), nil)
	if direction != router.DirectionDirect {
		t.Errorf("a connection to the same address went %v", direction)
	}
}

func TestABindingRequestFollowsTheRulesWhenNotAsked(t *testing.T) {
	subject := classifier(t, `{
		"default": "tunnel",
		"rules": [{"kind": "ip", "value": "198.51.100.0/24", "direction": "bypass"}]
	}`)

	direction, _ := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), bindingRequest())
	if direction != router.DirectionDirect {
		t.Errorf("a binding request went %v", direction)
	}
}

func TestABindingRequestUnderABypassDefaultGoesPast(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypass",
		"rules": [{"kind": "ip", "value": "203.0.113.0/24", "direction": "tunnel"}],
		"stunInTunnel": true
	}`)

	direction, _ := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), bindingRequest())
	if direction != router.DirectionDirect {
		t.Errorf("a binding request went %v", direction)
	}
}

func TestABindingRequestTheBypassWritesStaysPast(t *testing.T) {
	subject := classifier(t, `{
		"default": "tunnel",
		"rules": [{"kind": "ip", "value": "198.51.100.0/24", "direction": "bypass"}],
		"dpi": {"tls": {"split": ["1"]}},
		"dpiContent": [{"match": "stun"}],
		"stunInTunnel": true
	}`)

	direction, _ := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), bindingRequest())
	if direction != router.DirectionDirect {
		t.Errorf("a binding request went %v", direction)
	}
}

func TestAnUnreadFlowTakesTheDefaultOnlyWhereNoRuleForbidsIt(t *testing.T) {
	for name, test := range map[string]struct {
		policy string
		want   router.Direction
	}{
		"a name into the tunnel": {
			`{"default":"bypass","rules":[{"kind":"domain","value":"a.example","direction":"tunnel"}]}`,
			router.DirectionBlock,
		},
		"a name refused": {
			`{"default":"tunnel","rules":[{"kind":"domain","value":"a.example","direction":"block"}]}`,
			router.DirectionBlock,
		},
		"a name written with the bypass": {
			`{"default":"bypass","rules":[{"kind":"domain","value":"a.example","direction":"bypassDpi"}]}`,
			router.DirectionDirect,
		},
		"a name the way of the default": {
			`{"default":"tunnel","rules":[{"kind":"domain","value":"a.example","direction":"tunnel"}]}`,
			router.DirectionTunnel,
		},
		"an address into the tunnel": {
			`{"default":"bypass","rules":[{"kind":"ip","value":"198.51.100.0/24","direction":"tunnel"}]}`,
			router.DirectionTunnel,
		},
		"another address into the tunnel": {
			`{"default":"bypass","rules":[{"kind":"ip","value":"203.0.113.0/24","direction":"tunnel"}]}`,
			router.DirectionDirect,
		},
		"an address past the tunnel beside a name refused": {
			`{"default":"tunnel","rules":[{"kind":"ip","value":"198.51.100.0/24","direction":"bypass"},` +
				`{"kind":"domain","value":"a.example","direction":"block"}]}`,
			router.DirectionDirect,
		},
	} {
		got := classifier(t, test.policy).Undecided(netip.MustParseAddrPort("198.51.100.7:443"), router.ProtocolTCP)
		if got != test.want {
			t.Errorf("%s: an unread flow goes %v, want %v", name, got, test.want)
		}
	}
}

// DNS may never have carried the name read out of the Initial, so the socket is handed the decision.
func TestAQUICFlowIsCarriedTheWayItsInitialDecided(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypass",
		"rules": [{"kind": "domain", "value": "example.com", "direction": "bypassDpi", "profile": "yt"}],
		"dpi": {"tls": {"split": ["midsld"]}},
		"dpiStrategies": {"yt": {"datagram": {"fake": {"repeats": 2}}}}
	}`)
	flow := flowTo(router.ProtocolUDP, "198.51.100.7:443")

	if direction, _ := subject.Decide(flow, mustDecode(t, clientInitialV1)); direction != router.DirectionDirectDPI {
		t.Fatalf("the Initial decided %v", direction)
	}
	claim, claimed := subject.Claimed(flow)
	if !claimed {
		t.Fatal("the decision did not reach the socket")
	}
	if claim.Name != "example.com" || claim.Direction != router.DirectionDirectDPI {
		t.Errorf("the socket was handed %q, %v", claim.Name, claim.Direction)
	}
	if claim.Strategy.Datagram.Fake == nil || claim.Strategy.Datagram.Fake.Repeats != 2 {
		t.Errorf("the socket was handed the set %+v, not the one the rule named", claim.Strategy)
	}
	if _, again := subject.Claimed(flow); again {
		t.Error("a decision was handed over twice")
	}
}

func TestAQUICInitialIsRefusedWithoutAName(t *testing.T) {
	for name, policy := range map[string]string{
		"everything with the bypass": `{
			"default": "bypassDpi",
			"dpi": {"tls": {"split": ["-1"]}, "blockQuic": true}
		}`,
		"an address rule": `{
			"default": "tunnel",
			"rules": [
				{"kind": "domain", "value": "other.example", "direction": "bypass"},
				{"kind": "ip", "value": "198.51.100.0/24", "direction": "bypassDpi"}
			],
			"dpi": {"tls": {"split": ["-1"]}, "blockQuic": true}
		}`,
	} {
		subject := classifier(t, policy)

		direction, _ := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:443"), mustDecode(t, clientInitialV1))
		if direction != router.DirectionBlock {
			t.Errorf("%s: the QUIC initial went %v", name, direction)
		}
		direction, _ = subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:3478"), []byte{0, 1, 0, 0})
		if direction != router.DirectionDirectDPI {
			t.Errorf("%s: a datagram that is not QUIC went %v", name, direction)
		}
	}
}

func TestAnInitialTheParserCannotOpenIsRefusedAllTheSame(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypass",
		"rules": [{"kind": "domain", "value": "example.com", "direction": "bypassDpi"}],
		"dpi": {"tls": {"split": ["-1"]}, "blockQuic": true}
	}`)
	learn(t, subject, "example.com", "198.51.100.7")
	damaged := mustDecode(t, clientInitialV1)
	damaged[len(damaged)-1] ^= 0xff

	direction, _ := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:443"), damaged)
	if direction != router.DirectionBlock {
		t.Errorf("a damaged Initial went %v", direction)
	}
}

func TestAnAddressIsAnsweredOnlyForNamesWrittenAlike(t *testing.T) {
	const policy = `{
		"default": "bypass",
		"rules": [
			{"kind": "domain", "value": "a.example", "direction": "bypassDpi", "profile": "cut"},
			{"kind": "domain", "value": "b.example", "direction": "bypassDpi"},
			{"kind": "domain", "value": "c.example", "direction": "bypassDpi"}
		],
		"dpi": {"tls": {"split": ["-1"]}},
		"dpiStrategies": {"cut": {"tls": {"split": ["1"]}, "blockQuic": true}}
	}`
	for order, names := range map[string][]string{
		"the cut one first": {"a.example", "b.example"},
		"the cut one last":  {"b.example", "a.example"},
	} {
		subject := classifier(t, policy)
		for _, name := range names {
			learn(t, subject, name, "198.51.100.7")
		}
		if name, known := subject.KnownName(to(netip.MustParseAddr("198.51.100.7")), router.ProtocolTCP); known {
			t.Errorf("%s: an address of two sets was answered for as %q", order, name)
		}
		if _, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil); verdict != router.VerdictSniff {
			t.Errorf("%s: a connection to it was not read: %v", order, verdict)
		}
		direction, _ := subject.Decide(flowTo(router.ProtocolUDP, "198.51.100.7:443"), mustDecode(t, clientInitialV1))
		if direction == router.DirectionBlock {
			t.Errorf("%s: QUIC of a name nobody refused it for was refused", order)
		}
	}

	subject := classifier(t, policy)
	learn(t, subject, "b.example", "198.51.100.8")
	learn(t, subject, "c.example", "198.51.100.8")
	if name, known := subject.KnownName(to(netip.MustParseAddr("198.51.100.8")), router.ProtocolTCP); !known || name != "c.example" {
		t.Errorf("an address of names written alike was answered %q, %v", name, known)
	}
}

// An ECH hello names its front, so a failure is not any one site's.
func TestAFlowIsLearnedAsTheNameItsHelloCarried(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypassDpi",
		"rules": [{"kind": "domain", "value": "tunnelled.example", "direction": "tunnel"}],
		"dpi": {"tls": {"split": ["-1"]}}
	}`)
	shared := netip.MustParseAddr("198.51.100.7")
	single := netip.MustParseAddr("198.51.100.8")
	learn(t, subject, "a.example", shared.String())
	learn(t, subject, "b.example", shared.String())
	learn(t, subject, "c.example", single.String())

	for name, test := range map[string]struct {
		address netip.Addr
		named   string
		want    string
		sure    bool
	}{
		"the older name of two": {shared, "a.example", "a.example", true},
		"a front of two":        {shared, "cloudflare-ech.com", "b.example", false},
		"a front of one":        {single, "cloudflare-ech.com", "c.example", true},
		"a hello with no name":  {single, "", "c.example", true},
	} {
		got, sure := subject.NameOnTheWire(test.address, test.named)
		if got != test.want || sure != test.sure {
			t.Errorf("%s: learned as %q, %v; want %q, %v", name, got, sure, test.want, test.sure)
		}
	}
}

// A climb sent without marks is counted by its places.
func TestTheMarkOfAFlowIsTheSetItWasWrittenWith(t *testing.T) {
	marked := parsed(t, `{"default":"bypass","dpi":{"tls":{"split":["1"]}},`+
		`"dpiClimb":[{"tls":{"split":["2"]}},{"tls":{"split":["3"]}}],`+
		`"dpiClimbMarks":["a1b2c3d4e5f6","0f9e8d7c6b5a"]}`)
	list := NewAutoList([]AutoName{{Name: "climbed.example", Rung: 1, Path: PathTCP4, Strategy: "0f9e8d7c6b5a"}},
		marked.ClimbMarks, len(marked.Climb))
	subject := NewClassifier(marked, nil, list, nil)

	if strategy, mark := subject.MarkedStrategyFor("climbed.example", to(anywhere), router.ProtocolTCP); mark != "0f9e8d7c6b5a" ||
		strategy.TLS.Split[0].String() != "3" {
		t.Errorf("a learned name is written with %v under %q", strategy.TLS.Split, mark)
	}
	if _, mark := subject.MarkedStrategyFor("nobody.example", to(anywhere), router.ProtocolTCP); mark != MarkPolicy {
		t.Errorf("a name nobody learned is counted under %q", mark)
	}

	unmarked := parsed(t, `{"default":"bypass","dpi":{"tls":{"split":["1"]}},`+
		`"dpiClimb":[{"tls":{"split":["2"]}},{"tls":{"split":["3"]}}]}`)
	list = NewAutoList([]AutoName{{Name: "climbed.example", Rung: 1, Path: PathTCP4}}, nil, len(unmarked.Climb))
	subject = NewClassifier(unmarked, nil, list, nil)
	if _, mark := subject.MarkedStrategyFor("climbed.example", to(anywhere), router.ProtocolTCP); mark != "rung1" {
		t.Errorf("a rung of an unmarked climb is counted under %q", mark)
	}

	named := classifier(t, servicesPolicy)
	if _, mark := named.MarkedStrategyFor("youtube.com", to(anywhere), router.ProtocolTCP); mark != MarkRule {
		t.Errorf("a set a rule named is counted under %q", mark)
	}
}

func TestOnlyTheLANBypassPutsAnAddressInTheDevicesNetwork(t *testing.T) {
	subject := classifier(t, `{
		"default": "bypass",
		"rules": [
			{"kind": "ip", "value": "172.16.0.0/12", "direction": "bypass", "origin": "localNetwork"},
			{"kind": "ip", "value": "192.168.0.0/16", "direction": "bypass", "origin": "localNetwork"},
			{"kind": "ip", "value": "172.29.172.254/32", "direction": "tunnel"}
		]
	}`)

	for address, want := range map[string]bool{
		"192.168.1.2":    true,
		"172.29.172.254": false,
		"1.1.1.1":        false,
	} {
		if got := subject.InLocalNetwork(netip.MustParseAddr(address)); got != want {
			t.Errorf("%s in the device's network = %v, want %v", address, got, want)
		}
	}
}

func TestAFlowIsDecidedByTheHeldRuleItMatches(t *testing.T) {
	subject := classifier(t, heldPolicy)
	learn(t, subject, "www.youtube.com", "198.51.100.7")

	for flow, want := range map[router.Flow]router.Direction{
		flowTo(router.ProtocolUDP, "198.51.100.7:443"): router.DirectionBlock,
		flowTo(router.ProtocolTCP, "198.51.100.7:443"): router.DirectionTunnel,
	} {
		if direction, verdict := subject.Decide(flow, nil); direction != want || verdict != router.VerdictForward {
			t.Errorf("%+v = %v, %v, want %v", flow, direction, verdict, want)
		}
	}
	if direction := subject.ForName("play.games.example", netip.MustParseAddrPort("203.0.113.9:443")); direction != router.DirectionBlock {
		t.Errorf("a stream read for its name = %v, want the held rule", direction)
	}
}

// The names of the address go one way until a port is asked about, and either may be the last answered.
func TestAnAddressIsAnsweredOnlyForFlowsItsNamesSendOneWay(t *testing.T) {
	for _, order := range [][]string{{"held.example", "plain.example"}, {"plain.example", "held.example"}} {
		subject := classifier(t, `{"default":"bypass","rules":[
			{"kind":"domain","value":"held.example","direction":"tunnel","network":"tcp","ports":"443"}
		]}`)
		for _, name := range order {
			learn(t, subject, name, "198.51.100.7")
		}

		if _, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:443"), nil); verdict != router.VerdictSniff {
			t.Errorf("%v: a stream to the held port: verdict = %v, want sniff", order, verdict)
		}
		if name, known := subject.KnownName(netip.MustParseAddrPort("198.51.100.7:443"), router.ProtocolTCP); known {
			t.Errorf("%v: the slow path was told the address is %q", order, name)
		}
		direction, verdict := subject.Decide(flowTo(router.ProtocolTCP, "198.51.100.7:8443"), nil)
		if direction != router.DirectionDirect || verdict != router.VerdictForward {
			t.Errorf("%v: a stream to another port = %v, %v, want the fast path past the tunnel", order, direction, verdict)
		}
	}
}

func TestAnswersAboutANameAloneIgnoreHeldRules(t *testing.T) {
	subject := classifier(t, heldPolicy)

	if subject.Exposed("voice.example", nil) || subject.Exposed("voice.example", addresses("203.0.113.9")) {
		t.Error("a name whose datagrams alone pass the tunnel was exposed")
	}
	if direction := subject.DirectionFor("voice.example", netip.AddrPort{}, router.ProtocolUDP); direction != router.DirectionTunnel {
		t.Errorf("without a port = %v, want the plain zone", direction)
	}
	for _, answer := range append(subject.Explain("voice.example", nil), subject.Explain("voice.example", addresses("203.0.113.9"))...) {
		if answer.Rule == nil || answer.Rule.Kind != KindZone || answer.Rule.Value != "example" || answer.Direction != "tunnel" {
			t.Errorf("explained as %+v, want the plain zone", answer)
		}
	}
}

func TestOnlyWhatTheLANBypassTakesStaysLocal(t *testing.T) {
	SetConnected([]netip.Prefix{netip.MustParsePrefix("10.20.0.0/16")})
	t.Cleanup(func() { SetConnected(nil) })
	policy := func(rules string) string {
		return `{"default":"tunnel","stunInTunnel":true,"rules":[` + rules + `
			{"kind":"domain","value":"nas.example","direction":"tunnel"},
			{"kind":"domain","value":"printer.example","direction":"block"},
			{"kind":"ip","value":"203.0.113.0/24","direction":"bypass"},
			{"kind":"ip","value":"192.168.7.0/24","direction":"tunnel"},
			{"kind":"ip","value":"192.168.8.0/24","direction":"tunnel","network":"tcp","ports":"443"}
		]}`
	}
	subject := served(t, policy(`
		{"kind":"ip","value":"192.168.0.0/16","direction":"bypass","origin":"localNetwork"},
		{"kind":"connected","value":"10.0.0.0/8","direction":"bypass","origin":"localNetwork"},
	`), "192.168.0.53")
	learn(t, subject, "nas.example", "192.168.1.5")
	learn(t, subject, "printer.example", "192.168.1.6")

	for _, check := range []struct {
		title    string
		protocol uint8
		target   string
		payload  []byte
		want     bool
	}{
		{"a device beside this one", router.ProtocolTCP, "192.168.1.1:443", nil, true},
		{"a datagram to it", router.ProtocolUDP, "192.168.1.1:5000", []byte("hello"), true},
		{"a connected network", router.ProtocolTCP, "10.20.1.1:80", nil, true},
		{"a private network not connected", router.ProtocolTCP, "10.30.1.1:80", nil, false},
		{"the internet", router.ProtocolTCP, "198.51.100.7:443", nil, false},
		{"an address another rule takes past the tunnel", router.ProtocolTCP, "203.0.113.9:443", nil, false},
		{"a network a rule sends into the tunnel", router.ProtocolTCP, "192.168.7.1:443", nil, false},
		{"a port a rule sends into the tunnel", router.ProtocolTCP, "192.168.8.1:443", nil, false},
		{"another port of that network", router.ProtocolTCP, "192.168.8.1:80", nil, true},
		{"a name a rule sends into the tunnel", router.ProtocolTCP, "192.168.1.5:443", nil, false},
		{"a name a rule refuses", router.ProtocolTCP, "192.168.1.6:443", nil, false},
		{"a question for names", router.ProtocolUDP, "192.168.1.1:53", nil, false},
		{"an encrypted question for names", router.ProtocolTCP, "192.168.1.1:853", nil, false},
		{"the session's own resolver", router.ProtocolTCP, "192.168.0.53:80", nil, false},
		{"a STUN request kept in the tunnel", router.ProtocolUDP, "192.168.1.1:3478", bindingRequest(), false},
	} {
		if got := subject.StaysLocal(flowTo(check.protocol, check.target), check.payload); got != check.want {
			t.Errorf("%s: stays local = %v, want %v", check.title, got, check.want)
		}
	}

	subject.SetRules(parsed(t, policy("")))
	if subject.StaysLocal(flowTo(router.ProtocolTCP, "192.168.1.1:443"), nil) {
		t.Error("a device beside this one stays local with the LAN bypass off")
	}
}
