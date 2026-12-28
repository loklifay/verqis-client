package router

import (
	"encoding/binary"
	"net/netip"
	"testing"
)

// ipv4 builds a packet with the fields the parser looks at and zeroes for the rest.
func ipv4(protocol uint8, source, target string, payload []byte, fragmentOffset uint16) []byte {
	packet := make([]byte, 20+len(payload))
	packet[0] = 0x45
	binary.BigEndian.PutUint16(packet[2:4], uint16(len(packet)))
	binary.BigEndian.PutUint16(packet[6:8], fragmentOffset)
	packet[9] = protocol
	copy(packet[12:16], netip.MustParseAddr(source).AsSlice())
	copy(packet[16:20], netip.MustParseAddr(target).AsSlice())
	copy(packet[20:], payload)
	return packet
}

func ipv6(protocol uint8, source, target string, payload []byte) []byte {
	packet := make([]byte, 40+len(payload))
	packet[0] = 0x60
	binary.BigEndian.PutUint16(packet[4:6], uint16(len(payload)))
	packet[6] = protocol
	copy(packet[8:24], netip.MustParseAddr(source).AsSlice())
	copy(packet[24:40], netip.MustParseAddr(target).AsSlice())
	copy(packet[40:], payload)
	return packet
}

func ports(source, target uint16) []byte {
	payload := make([]byte, 20)
	binary.BigEndian.PutUint16(payload[0:2], source)
	binary.BigEndian.PutUint16(payload[2:4], target)
	return payload
}

func echo(identifier uint16) []byte {
	payload := make([]byte, 8)
	payload[0] = 8
	binary.BigEndian.PutUint16(payload[4:6], identifier)
	return payload
}

func TestTCPOverIPv4(t *testing.T) {
	flow, ok := ParseFlow(ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", ports(51234, 443), 0))
	if !ok {
		t.Fatal("a plain TCP packet did not parse")
	}

	if flow.Protocol != protocolTCP {
		t.Errorf("protocol = %d, want TCP", flow.Protocol)
	}
	if flow.Source != netip.MustParseAddrPort("10.8.1.2:51234") {
		t.Errorf("source = %v", flow.Source)
	}
	if flow.Target != netip.MustParseAddrPort("198.51.100.7:443") {
		t.Errorf("target = %v", flow.Target)
	}
}

func TestUDPOverIPv6(t *testing.T) {
	flow, ok := ParseFlow(ipv6(protocolUDP, "fd00::2", "2001:db8::a", ports(51234, 443)))
	if !ok {
		t.Fatal("a plain UDP packet did not parse")
	}
	if flow.Target != netip.MustParseAddrPort("[2001:db8::a]:443") {
		t.Errorf("target = %v", flow.Target)
	}
}

// extension is one IPv6 extension header naming [next] after it, padded to
// [length] bytes.
func extension(next uint8, length int) []byte {
	header := make([]byte, length)
	header[0] = next
	header[1] = byte(length/8 - 1)
	return header
}

func fragment(next uint8, offset uint16) []byte {
	header := make([]byte, 8)
	header[0] = next
	binary.BigEndian.PutUint16(header[2:4], offset<<3|1)
	return header
}

func chain(headers ...[]byte) []byte {
	var joined []byte
	for _, header := range headers {
		joined = append(joined, header...)
	}
	return joined
}

func TestPortsAreFoundBehindIPv6ExtensionHeaders(t *testing.T) {
	want := Flow{
		Protocol: protocolUDP,
		Source:   netip.MustParseAddrPort("[fd00::2]:51234"),
		Target:   netip.MustParseAddrPort("[2001:db8::a]:443"),
	}
	for name, packet := range map[string][]byte{
		"options": ipv6(ipv6HopByHop, "fd00::2", "2001:db8::a",
			chain(extension(ipv6Destination, 16), extension(protocolUDP, 8), ports(51234, 443))),
		"first fragment": ipv6(ipv6Fragment, "fd00::2", "2001:db8::a",
			chain(fragment(protocolUDP, 0), ports(51234, 443))),
		"routed fragment": ipv6(ipv6Routing, "fd00::2", "2001:db8::a",
			chain(extension(ipv6Fragment, 24), fragment(protocolUDP, 0), ports(51234, 443))),
	} {
		if flow, ok := ParseFlow(packet); !ok || flow != want {
			t.Errorf("%s parsed as %+v, %v", name, flow, ok)
		}
		if got := PayloadOf(packet); len(got) != 12 {
			t.Errorf("%s gave a payload of %d bytes, want the 12 after the UDP header", name, len(got))
		}
	}
}

func TestAnIPv6WalkGivesUpRatherThanGuessing(t *testing.T) {
	long := make([][]byte, 0, mostIPv6Headers+1)
	for range mostIPv6Headers {
		long = append(long, extension(ipv6Destination, 8))
	}
	long = append(long, extension(protocolUDP, 8))
	for name, packet := range map[string][]byte{
		"too many headers": ipv6(ipv6Destination, "fd00::2", "2001:db8::a", chain(append(long, ports(1, 2))...)),
		"truncated header": ipv6(ipv6HopByHop, "fd00::2", "2001:db8::a", extension(protocolUDP, 16)[:12]),
		"encrypted":        ipv6(50, "fd00::2", "2001:db8::a", ports(1, 2)),
		"nothing next":     ipv6(59, "fd00::2", "2001:db8::a", ports(1, 2)),
		"tail fragment":    ipv6(ipv6Fragment, "fd00::2", "2001:db8::a", chain(fragment(protocolUDP, 185), ports(1, 2))),
	} {
		if flow, ok := ParseFlow(packet); ok {
			t.Errorf("%s parsed as %+v", name, flow)
		}
	}
}

func TestReversedIsTheSameConversation(t *testing.T) {
	flow, _ := ParseFlow(ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", ports(51234, 443), 0))
	inbound, _ := ParseFlow(ipv4(protocolTCP, "198.51.100.7", "10.8.1.2", ports(443, 51234), 0))

	if flow.Reversed() != inbound {
		t.Fatalf("%v reversed is %v, want %v", flow, flow.Reversed(), inbound)
	}
	if flow.Reversed().Reversed() != flow {
		t.Error("reversing twice is not the identity")
	}
}

func TestICMPEchoUsesItsIdentifier(t *testing.T) {
	request, ok := ParseFlow(ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", echo(4242), 0))
	if !ok {
		t.Fatal("an echo request did not parse")
	}
	reply, _ := ParseFlow(ipv4(protocolICMP, "198.51.100.7", "10.8.1.2", echo(4242), 0))

	if request.Reversed() != reply {
		t.Fatalf("%v is not the reverse of %v", reply, request)
	}
}

// icmpError is an error of [kind] quoting [quoted], the packet it answers.
func icmpError(kind byte, quoted []byte) []byte {
	return append([]byte{kind, 0, 0, 0, 0, 0, 0, 0}, quoted...)
}

func TestAnICMPErrorBelongsToTheFlowItQuotes(t *testing.T) {
	arrived := ipv4(protocolUDP, "198.51.100.7", "10.8.1.2", ports(443, 51234), 0)
	sent := ipv6(protocolTCP, "fd00::2", "2001:db8::a", ports(51234, 443))
	traced := ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", echo(4242), 0)
	for name, test := range map[string]struct {
		packet []byte
		quoted []byte
	}{
		"port unreachable": {ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", icmpError(icmpUnreachable, arrived), 0), arrived},
		"too big":          {ipv6(protocolICMPv6, "2001:db8::1", "fd00::2", icmpError(icmpv6TooBig, sent)), sent},
		"time exceeded":    {ipv4(protocolICMP, "192.0.2.1", "10.8.1.2", icmpError(icmpTimeExceeded, traced), 0), traced},
	} {
		if flow, ok := ParseFlow(test.packet); ok {
			t.Errorf("%s parsed as a flow of its own: %+v", name, flow)
		}
		want, _ := ParseFlow(test.quoted)
		if related, ok := RelatedFlow(test.packet); !ok || related != want {
			t.Errorf("%s is related to %+v, %v, want %+v", name, related, ok, want)
		}
	}

	for name, packet := range map[string][]byte{
		"an echo":           ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", echo(4242), 0),
		"another family":    ipv6(protocolICMPv6, "2001:db8::1", "fd00::2", icmpError(icmpv6Unreachable, arrived)),
		"a truncated quote": ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", icmpError(icmpUnreachable, arrived[:22]), 0),
		"not an error":      ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", icmpError(13, arrived), 0),
	} {
		if related, ok := RelatedFlow(packet); ok {
			t.Errorf("%s is related to %+v", name, related)
		}
	}
	if _, ok := ParseFlow(ipv4(protocolICMP, "10.8.1.2", "198.51.100.7", icmpError(13, arrived), 0)); ok {
		t.Error("a timestamp request parsed as a flow")
	}
}

func TestDNSIsRecognisedByItsPort(t *testing.T) {
	query, _ := ParseFlow(ipv4(protocolUDP, "10.8.1.2", "10.8.1.1", ports(51234, 53), 0))
	if !query.IsDNS() {
		t.Error("a query to port 53 is not recognised as DNS")
	}

	other, _ := ParseFlow(ipv4(protocolUDP, "10.8.1.2", "10.8.1.1", ports(51234, 443), 0))
	if other.IsDNS() {
		t.Error("port 443 was taken for DNS")
	}

	overTCP, _ := ParseFlow(ipv4(protocolTCP, "10.8.1.2", "10.8.1.1", ports(51234, 53), 0))
	if overTCP.IsDNS() {
		t.Error("DNS over TCP is not what the observer reads")
	}
}

func TestWhatDoesNotParseStillHasATarget(t *testing.T) {
	for _, tail := range [][]byte{
		ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", ports(51234, 443), 0x0100),
		ipv6(ipv6Fragment, "fd00::2", "2001:db8::7", chain(fragment(protocolTCP, 185), ports(51234, 443))),
	} {
		if _, ok := ParseFlow(tail); ok {
			t.Error("a non-first fragment parsed as a flow")
		}
		target, ok := TargetOf(tail)
		if !ok || (target != netip.MustParseAddr("198.51.100.7") && target != netip.MustParseAddr("2001:db8::7")) {
			t.Fatalf("target = %v, %v", target, ok)
		}
	}
}

func TestRubbishIsRefusedRatherThanGuessed(t *testing.T) {
	for name, packet := range map[string][]byte{
		"empty":            {},
		"not a version":    {0x00, 0x00},
		"truncated v4":     make([]byte, 12),
		"truncated v6":     append([]byte{0x60}, make([]byte, 20)...),
		"v4 short header":  {0x40, 0, 0, 20, 0, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
		"tcp without port": ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", []byte{1, 2}, 0),
		"unknown protocol": ipv4(89, "10.8.1.2", "198.51.100.7", ports(1, 2), 0),
	} {
		if _, ok := ParseFlow(packet); ok {
			t.Errorf("%s parsed as a flow", name)
		}
	}
}

func TestDirectionSpellsItself(t *testing.T) {
	for direction, want := range map[Direction]string{
		DirectionUnknown: "unknown",
		DirectionTunnel:  "tunnel",
		DirectionDirect:  "direct",
	} {
		if direction.String() != want {
			t.Errorf("%d = %q, want %q", direction, direction, want)
		}
	}
}

// flagged is a TCP segment with the flags of one moment of a connection.
func flagged(flags byte) []byte {
	segment := ports(51234, 443)
	segment[12] = 5 << 4
	segment[13] = flags
	return segment
}

func TestAnOpeningPacketIsToldFromAContinuedStream(t *testing.T) {
	for name, packet := range map[string][]byte{
		"an acknowledgement":     ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", flagged(flagAck), 0),
		"an answered handshake":  ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", flagged(flagSyn|flagAck), 0),
		"a datagram":             ipv4(protocolUDP, "10.8.1.2", "198.51.100.7", ports(51234, 443), 0),
		"a packet with no ports": ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", []byte{0, 1}, 0),
	} {
		if OpensConnection(packet) {
			t.Errorf("%s was read as opening a connection", name)
		}
	}

	if !OpensConnection(ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", flagged(flagSyn), 0)) {
		t.Error("a SYN over IPv4 was not read as opening a connection")
	}
	if !OpensConnection(ipv6(protocolTCP, "fd42::2", "2001:db8::7", flagged(flagSyn))) {
		t.Error("a SYN over IPv6 was not read as opening a connection")
	}
}
