package router

import (
	"net/netip"
	"testing"
)

type gateFunc func(Flow, bool) Admission

func (g gateFunc) Admit(flow Flow, _ []byte, local bool) Admission { return g(flow, local) }
func (g gateFunc) AdmitUnparsed([]byte, bool) bool                 { return true }

func admittedIf(allowed bool) Admission {
	if allowed {
		return Admitted
	}
	return Refused
}

func TestOwnerGateJudgesTcpAndUdpByOwner(t *testing.T) {
	var asked []uint8
	gate := NewOwnerGate(func(protocol uint8, source, target netip.AddrPort, _ bool) Admission {
		asked = append(asked, protocol)
		return admittedIf(protocol == protocolTCP)
	})

	tcpFlow := Flow{
		Protocol: protocolTCP,
		Source:   netip.MustParseAddrPort("10.8.1.2:51234"),
		Target:   netip.MustParseAddrPort("198.51.100.7:443"),
	}
	if gate.Admit(tcpFlow, tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil), false) != Admitted {
		t.Error("an allowed TCP flow was refused")
	}

	udpFlow := tcpFlow
	udpFlow.Protocol = protocolUDP
	if gate.Admit(udpFlow, udp("10.8.1.2", "198.51.100.7", 51234, 443, nil), false) != Refused {
		t.Error("a refused UDP flow was admitted")
	}

	if len(asked) != 2 || asked[0] != protocolTCP || asked[1] != protocolUDP {
		t.Errorf("the owner was asked about %v, not TCP then UDP", asked)
	}
}

func TestOwnerGateRefusesAnEchoRequestWithoutAsking(t *testing.T) {
	asked := 0
	gate := NewOwnerGate(func(uint8, netip.AddrPort, netip.AddrPort, bool) Admission {
		asked++
		return Admitted
	})

	requests := [][]byte{
		ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", echo(7), 0),
		ipv6(protocolICMPv6, "fd00::2", "2001:db8::7", append([]byte{icmpv6EchoRequest}, echo(7)[1:]...)),
	}
	for _, packet := range requests {
		flow, parsed := ParseFlow(packet)
		if !parsed {
			t.Fatal("an echo request did not parse")
		}
		if gate.Admit(flow, packet, false) != Refused {
			t.Errorf("an echo request over protocol %d was admitted", flow.Protocol)
		}
	}

	reply := echo(7)
	reply[0] = icmpEchoReply
	packet := ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", reply, 0)
	flow, _ := ParseFlow(packet)
	if gate.Admit(flow, packet, false) != Admitted {
		t.Error("the reply to a ping from the tunnel was refused")
	}

	if asked != 0 {
		t.Errorf("the owner was asked %d times about ICMP", asked)
	}
}

func TestOwnerGateAdmitsOnlyUnparsedTails(t *testing.T) {
	gate := NewOwnerGate(func(uint8, netip.AddrPort, netip.AddrPort, bool) Admission { return Admitted })

	for name, tail := range map[string][]byte{
		"IPv4": ipv4(protocolUDP, "10.8.1.2", "198.51.100.7", make([]byte, 8), 185),
		"IPv6": ipv6(ipv6Fragment, "fd00::2", "2001:db8::7", chain(fragment(protocolUDP, 185), make([]byte, 8))),
	} {
		if !gate.AdmitUnparsed(tail, true) {
			t.Errorf("an %s tail fragment following its head was refused", name)
		}
		if gate.AdmitUnparsed(tail, false) {
			t.Errorf("an %s tail fragment following nothing was admitted", name)
		}
	}

	for name, packet := range map[string][]byte{
		"authenticated": ipv6(51, "fd00::2", "2001:db8::7", ports(51234, 443)),
		"truncated":     ipv6(ipv6Fragment, "fd00::2", "2001:db8::7", make([]byte, 4)),
	} {
		if gate.AdmitUnparsed(packet, true) {
			t.Errorf("an unreadable IPv6 packet (%s) was admitted unjudged", name)
		}
	}
}

func TestAppBlockGateAdmitsWhatNamesNoOwner(t *testing.T) {
	gate := NewAppBlockGate(func(protocol uint8, _, _ netip.AddrPort, _ bool) Admission {
		return admittedIf(protocol != protocolTCP)
	})

	request := ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", echo(7), 0)
	flow, _ := ParseFlow(request)
	if gate.Admit(flow, request, false) != Admitted {
		t.Error("an echo request was refused by a gate that only blocks apps")
	}
	if !gate.AdmitUnparsed(ipv6(51, "fd00::2", "2001:db8::7", ports(51234, 443)), false) {
		t.Error("an unreadable IPv6 packet was refused by a gate that only blocks apps")
	}

	refused := Flow{
		Protocol: protocolTCP,
		Source:   netip.MustParseAddrPort("10.8.1.2:51234"),
		Target:   netip.MustParseAddrPort("198.51.100.7:443"),
	}
	if gate.Admit(refused, tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil), false) != Refused {
		t.Error("a TCP flow of a blocked app was admitted")
	}
}

func TestOwnerGatePassesTheFlowEndpoints(t *testing.T) {
	var gotSource, gotTarget netip.AddrPort
	gate := NewOwnerGate(func(_ uint8, source, target netip.AddrPort, _ bool) Admission {
		gotSource, gotTarget = source, target
		return Admitted
	})

	flow := Flow{
		Protocol: protocolUDP,
		Source:   netip.MustParseAddrPort("10.8.1.2:51234"),
		Target:   netip.MustParseAddrPort("198.51.100.7:443"),
	}
	gate.Admit(flow, nil, false)

	if gotSource != flow.Source || gotTarget != flow.Target {
		t.Errorf("the owner was asked about %s→%s, not %s→%s", gotSource, gotTarget, flow.Source, flow.Target)
	}
}

func TestAnExcludedOwnerIsRefusedBeforeClassifying(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	decider.answers = []answer{{DirectionTunnel, VerdictForward}}
	gate := gateFunc(func(flow Flow, _ bool) Admission { return admittedIf(flow.Source.Port() != 51234) })
	setup := newHarnessGated(t, decider, nil, gate)

	packet := tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil)
	setup.send(t, packet, func() bool { return len(setup.direct.Packets()) == 1 })

	if setup.queued() != 0 {
		t.Errorf("a refused owner's flow reached the tunnel: %d packets", setup.queued())
	}
	if decider.Asked() != 0 {
		t.Errorf("a refused flow was still classified: asked %d times", decider.Asked())
	}
	if setup.demux.Blocked() != 1 {
		t.Errorf("the demultiplexer counted %d refusals", setup.demux.Blocked())
	}
}

func TestAnAllowedOwnerIsClassifiedNormally(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionTunnel, VerdictForward}}
	gate := gateFunc(func(Flow, bool) Admission { return Admitted })
	setup := newHarnessGated(t, decider, nil, gate)

	packet := tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil)
	setup.send(t, packet, func() bool { return setup.queued() == 1 })

	if decider.Asked() != 1 {
		t.Errorf("an allowed flow was asked about %d times", decider.Asked())
	}
	if got := setup.tunnelled(1); len(got) != 1 || string(got[0]) != string(packet) {
		t.Error("an allowed flow did not reach the tunnel unchanged")
	}
}

func TestAFragmentedIPv6DatagramIsJudgedByItsOwner(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	var asked []netip.AddrPort
	gate := NewOwnerGate(func(_ uint8, source, _ netip.AddrPort, _ bool) Admission {
		asked = append(asked, source)
		return Refused
	})
	setup := newHarnessGated(t, decider, nil, gate)

	packet := ipv6(ipv6Fragment, "fd00::2", "2001:db8::7", chain(fragment(protocolUDP, 0), ports(51234, 443)))
	setup.send(t, packet, func() bool { return setup.demux.Blocked() == 1 })

	if setup.queued() != 0 {
		t.Errorf("a refused owner's IPv6 fragment reached the tunnel: %d packets", setup.queued())
	}
	if len(asked) != 1 || asked[0] != netip.MustParseAddrPort("[fd00::2]:51234") {
		t.Errorf("the owner was asked about %v", asked)
	}
}

func TestAnUnreadableIPv6PacketIsRefusedUnderAGate(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	gate := NewOwnerGate(func(uint8, netip.AddrPort, netip.AddrPort, bool) Admission { return Admitted })
	setup := newHarnessGated(t, decider, nil, gate)

	packet := ipv6(51, "fd00::2", "2001:db8::7", chain(extension(protocolUDP, 16), ports(51234, 443)))
	setup.send(t, packet, func() bool { return setup.demux.Blocked() == 1 })

	if setup.queued() != 0 {
		t.Errorf("an unjudged IPv6 packet reached the tunnel: %d packets", setup.queued())
	}
}

func TestTheTailOfARefusedDatagramStaysOutOfTheTunnel(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	gate := NewOwnerGate(func(uint8, netip.AddrPort, netip.AddrPort, bool) Admission { return Refused })
	setup := newHarnessGated(t, decider, nil, gate)

	setup.send(t, ipv4(protocolUDP, "10.8.1.2", "198.51.100.7", udpSegment(51234, 443, make([]byte, 64)), 0x2000), func() bool {
		return setup.demux.Blocked() == 1
	})
	setup.send(t, ipv4(protocolUDP, "10.8.1.2", "198.51.100.7", make([]byte, 64), 9), func() bool {
		return setup.demux.Blocked() == 2
	})

	if setup.queued() != 0 {
		t.Errorf("a refused datagram reached the tunnel in %d packets", setup.queued())
	}
}

func TestAnAppKeptOffTheNetworkReachesTheLocalOneAlone(t *testing.T) {
	for _, check := range []struct {
		title   string
		local   bool
		decided answer
		want    Direction
	}{
		{"the LAN bypass takes it", true, answer{DirectionDirect, VerdictForward}, DirectionDirect},
		{"the rules changed to the tunnel meanwhile", true, answer{DirectionTunnel, VerdictForward}, DirectionBlock},
		{"the rules changed to ask for a name meanwhile", true, answer{DirectionDirect, VerdictSniff}, DirectionBlock},
		{"the LAN bypass does not take it", false, answer{DirectionDirect, VerdictForward}, DirectionBlock},
	} {
		t.Run(check.title, func(t *testing.T) {
			decider := &scriptedDecider{local: check.local, answers: []answer{check.decided}}
			setup := newHarnessGated(t, decider, nil, gateFunc(func(_ Flow, local bool) Admission {
				if local {
					return AdmittedLocally
				}
				return Refused
			}))

			packet := tcp("10.8.1.2", "192.168.1.1", 51234, 443, nil)
			setup.send(t, packet, func() bool { return len(setup.direct.Packets()) == 1 })

			flow, _ := ParseFlow(packet)
			if direction, _ := setup.demux.table.Lookup(flow); direction != check.want {
				t.Errorf("the flow goes %v, want %v", direction, check.want)
			}
			if confined := setup.demux.table.Confined(flow); confined != (check.want == DirectionDirect) {
				t.Errorf("the flow is confined = %v", confined)
			}
			if setup.queued() != 0 {
				t.Error("a flow of an app kept off the network reached the tunnel")
			}
		})
	}
}
