package wghop

import (
	"bytes"
	"compress/gzip"
	"encoding/base64"
	"net/netip"
	"testing"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/checksum"
	"gvisor.dev/gvisor/pkg/tcpip/header"
)

var moment = time.Unix(1_800_000_000, 0)

func datagram(source, destination string, payload string) []byte {
	from, to := netip.MustParseAddrPort(source), netip.MustParseAddrPort(destination)
	size := header.UDPMinimumSize + len(payload)
	src, dst := tcpip.AddrFromSlice(from.Addr().AsSlice()), tcpip.AddrFromSlice(to.Addr().AsSlice())
	var packet []byte
	if from.Addr().Is4() {
		packet = make([]byte, header.IPv4MinimumSize+size)
		ip := header.IPv4(packet)
		ip.Encode(&header.IPv4Fields{TotalLength: uint16(len(packet)), TTL: 64, Protocol: uint8(header.UDPProtocolNumber), SrcAddr: src, DstAddr: dst})
		ip.SetChecksum(^ip.CalculateChecksum())
	} else {
		packet = make([]byte, header.IPv6MinimumSize+size)
		header.IPv6(packet).Encode(&header.IPv6Fields{PayloadLength: uint16(size), TransportProtocol: header.UDPProtocolNumber, HopLimit: 64, SrcAddr: src, DstAddr: dst})
	}
	udp := header.UDP(packet[len(packet)-size:])
	udp.Encode(&header.UDPFields{SrcPort: from.Port(), DstPort: to.Port(), Length: uint16(size)})
	copy(udp.Payload(), payload)
	sum := header.PseudoHeaderChecksum(header.UDPProtocolNumber, src, dst, uint16(size))
	udp.SetChecksum(^udp.CalculateChecksum(checksum.Checksum(udp.Payload(), sum)))
	return packet
}

// sound checks every checksum of a datagram and answers its two ends.
func sound(t *testing.T, packet []byte) (source, destination netip.AddrPort) {
	t.Helper()
	view, ok := parse(packet)
	if !ok {
		t.Fatal("the packet no longer reads")
	}
	from, to := view.addresses()
	src, dst := tcpip.AddrFromSlice(from.AsSlice()), tcpip.AddrFromSlice(to.AsSlice())
	if !view.v6 && !header.IPv4(packet).IsChecksumValid() {
		t.Error("the header's checksum is wrong")
	}
	udp := header.UDP(view.transport)
	if !udp.IsChecksumValid(src, dst, checksum.Checksum(udp.Payload(), 0)) {
		t.Error("the datagram's checksum is wrong")
	}
	return view.source(), view.destination()
}

func TestAPacketLeavesUnderTheServersAddressAndItsAnswerComesBack(t *testing.T) {
	translator := newTranslator([]netip.Addr{netip.MustParseAddr("10.8.1.2"), netip.MustParseAddr("fd00::2")})
	for _, test := range []struct{ own, far, server string }{
		{"10.9.0.5:5000", "198.51.100.80:53", "10.8.1.2:5000"},
		{"[fd42::5]:5000", "[2001:db8::80]:53", "[fd00::2]:5000"},
	} {
		packet := datagram(test.own, test.far, "ask")
		if !translator.leave(packet, moment) {
			t.Fatalf("%s did not leave", test.own)
		}
		if source, destination := sound(t, packet); source.String() != test.server || destination.String() != test.far {
			t.Errorf("left from %v to %v", source, destination)
		}
		back := datagram(test.far, test.server, "answer")
		if !translator.arrive(back, moment) {
			t.Fatalf("the answer to %s was not the session's", test.own)
		}
		if _, destination := sound(t, back); destination.String() != test.own {
			t.Errorf("the answer came to %v", destination)
		}
	}
}

func TestWhatTheChainItselfRunsIsNotTakenForAnAnswer(t *testing.T) {
	translator := newTranslator([]netip.Addr{netip.MustParseAddr("10.8.1.2")})
	if translator.arrive(datagram("203.0.113.20:51820", "10.8.1.2:40000", "next server"), moment) {
		t.Error("a packet of the next server was given to the session")
	}
	if translator.leave(datagram("[fd42::5]:5000", "[2001:db8::80]:53", "ask"), moment) {
		t.Error("IPv6 left through a server that gave no address in it")
	}
}

func TestTwoFlowsThatWouldShareAPortAreKeptApart(t *testing.T) {
	translator := newTranslator([]netip.Addr{netip.MustParseAddr("10.8.1.2")})
	ports := map[string]uint16{}
	for _, own := range []string{"10.9.0.5:5000", "10.9.0.6:5000"} {
		packet := datagram(own, "198.51.100.80:53", "ask")
		translator.leave(packet, moment)
		source, _ := sound(t, packet)
		ports[own] = source.Port()
		back := datagram("198.51.100.80:53", source.String(), "answer")
		translator.arrive(back, moment)
		if _, destination := sound(t, back); destination.String() != own {
			t.Errorf("the answer to %s came to %v", own, destination)
		}
	}
	if ports["10.9.0.5:5000"] == ports["10.9.0.6:5000"] {
		t.Error("both flows left from one port")
	}
}

func TestAnErrorAboutAPacketReachesItsFlow(t *testing.T) {
	translator := newTranslator([]netip.Addr{netip.MustParseAddr("10.8.1.2")})
	left := datagram("10.9.0.5:5000", "198.51.100.80:53", "ask")
	translator.leave(left, moment)

	packet := make([]byte, header.IPv4MinimumSize+header.ICMPv4MinimumSize+len(left))
	ip := header.IPv4(packet)
	ip.Encode(&header.IPv4Fields{
		TotalLength: uint16(len(packet)), TTL: 64, Protocol: uint8(header.ICMPv4ProtocolNumber),
		SrcAddr: tcpip.AddrFrom4([4]byte{192, 0, 2, 1}), DstAddr: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
	})
	ip.SetChecksum(^ip.CalculateChecksum())
	icmp := header.ICMPv4(packet[header.IPv4MinimumSize:])
	icmp.SetType(header.ICMPv4DstUnreachable)
	icmp.SetCode(header.ICMPv4FragmentationNeeded)
	copy(icmp[header.ICMPv4MinimumSize:], left)

	if !translator.arrive(packet, moment) {
		t.Fatal("the error was not the session's")
	}
	view, _ := parse(packet)
	if destination := view.destination().Addr(); destination != netip.MustParseAddr("10.9.0.5") {
		t.Errorf("the error came to %v", destination)
	}
	if source, _ := sound(t, view.quoted()); source.String() != "10.9.0.5:5000" {
		t.Errorf("the error quotes %v", source)
	}
	if checksum.Checksum(icmp, 0) != 0xffff {
		t.Error("the error's checksum is wrong")
	}
}

func TestASilentFlowIsForgottenAndTheTableIsBounded(t *testing.T) {
	translator := newTranslator([]netip.Addr{netip.MustParseAddr("10.8.1.2")})
	translator.leave(datagram("10.9.0.5:5000", "198.51.100.80:53", "ask"), moment)
	translator.leave(datagram("10.9.0.5:5001", "198.51.100.80:53", "ask"), moment.Add(otherIdle+time.Minute))
	if translator.arrive(datagram("198.51.100.80:53", "10.8.1.2:5000", "late"), moment.Add(otherIdle+time.Minute)) {
		t.Error("a silent flow was kept")
	}
	for index := range maxFlows + 10 {
		far := netip.AddrPortFrom(netip.AddrFrom4([4]byte{198, 51, byte(index >> 8), byte(index)}), 53)
		translator.leave(datagram("10.9.0.5:6000", far.String(), "ask"), moment.Add(time.Hour))
		if index > maxFlows-12 && len(translator.out) > maxFlows {
			t.Fatalf("%d flows are held", len(translator.out))
		}
	}
	if len(translator.out) != len(translator.back) {
		t.Errorf("%d flows out, %d back", len(translator.out), len(translator.back))
	}
}

func TestAListHoldsItsRangesAndNothingBetween(t *testing.T) {
	var packed bytes.Buffer
	encoder := base64.NewEncoder(base64.StdEncoding, &packed)
	writer := gzip.NewWriter(encoder)
	_, _ = writer.Write([]byte("2.72.0.0/13\n2.73.0.0/16\n5.34.0.0/17\n2001:db8::/32\n"))
	_ = writer.Close()
	_ = encoder.Close()

	stay, err := ParseStay(packed.String())
	if err != nil {
		t.Fatal(err)
	}
	for address, held := range map[string]bool{
		"2.72.0.0": true, "2.79.255.255": true, "2.80.0.0": false, "2.71.255.255": false,
		"5.34.127.255": true, "5.34.128.0": false, "2001:db8::1": true, "2001:db9::1": false, "0.0.0.0": false,
	} {
		if stay.Holds(netip.MustParseAddr(address)) != held {
			t.Errorf("%s held: %v", address, !held)
		}
	}
	for _, broken := range []string{"not base64!", base64.StdEncoding.EncodeToString([]byte("not gzip"))} {
		if _, err := ParseStay(broken); err == nil {
			t.Errorf("%q was read", broken)
		}
	}
	if empty, err := ParseStay(""); err != nil || !empty.Empty() {
		t.Errorf("no list: %v", err)
	}
}
