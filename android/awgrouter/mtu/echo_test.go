package mtu

import (
	"encoding/binary"
	"net/netip"
	"testing"
)

func addr(t *testing.T, text string) netip.Addr {
	t.Helper()
	parsed, err := netip.ParseAddr(text)
	if err != nil {
		t.Fatalf("%s is not an address: %v", text, err)
	}
	return parsed
}

func TestAnEchoRequestIsTheSizeItWasAskedFor(t *testing.T) {
	source4, target4 := addr(t, "10.8.1.6"), addr(t, "1.0.0.1")
	source6, target6 := addr(t, "fd12::2"), addr(t, "2606:4700:4700::1111")

	for _, size := range []int{28, 576, 1392, 1420} {
		packet, err := EchoRequest(source4, target4, 1, 1, size)
		if err != nil {
			t.Fatalf("a %d-byte request could not be built: %v", size, err)
		}
		if len(packet) != size {
			t.Errorf("a %d-byte request came out %d", size, len(packet))
		}
	}
	for _, size := range []int{48, 1280, 1392} {
		packet, err := EchoRequest(source6, target6, 1, 1, size)
		if err != nil {
			t.Fatalf("a %d-byte request could not be built: %v", size, err)
		}
		if len(packet) != size {
			t.Errorf("a %d-byte request came out %d", size, len(packet))
		}
	}
}

func TestTheChecksumsAreOnesThePeerWillAccept(t *testing.T) {
	packet, err := EchoRequest(addr(t, "10.8.1.6"), addr(t, "1.0.0.1"), 0x1234, 7, 1392)
	if err != nil {
		t.Fatalf("the request could not be built: %v", err)
	}

	// A header carrying its own correct checksum sums to zero.
	if sum := checksum(nil, packet[:ipv4Header]); sum != 0 {
		t.Errorf("the IPv4 header sums to %#x instead of zero", sum)
	}
	if sum := checksum(nil, packet[ipv4Header:]); sum != 0 {
		t.Errorf("the echo request sums to %#x instead of zero", sum)
	}
}

func TestTheChecksumOfAnIPv6EchoCoversItsAddresses(t *testing.T) {
	source, target := addr(t, "fd12::2"), addr(t, "2606:4700:4700::1111")
	packet, err := EchoRequest(source, target, 0x1234, 7, 1392)
	if err != nil {
		t.Fatalf("the request could not be built: %v", err)
	}

	message := packet[ipv6Header:]
	sum := checksum(pseudoHeaderV6(source, target, len(message)), message)
	if sum != 0 {
		t.Errorf("the ICMPv6 message sums to %#x instead of zero", sum)
	}
}

func TestOnlyOurOwnRepliesAreRecognised(t *testing.T) {
	packet, err := EchoRequest(addr(t, "10.8.1.6"), addr(t, "1.0.0.1"), 0x1234, 9, 100)
	if err != nil {
		t.Fatalf("the request could not be built: %v", err)
	}

	if _, ok := IsEchoReply(packet, 0x1234); ok {
		t.Error("a request was recognised as a reply")
	}

	reply := make([]byte, len(packet))
	copy(reply, packet)
	reply[ipv4Header] = typeEchoReplyV4

	sequence, ok := IsEchoReply(reply, 0x1234)
	if !ok {
		t.Fatal("the reply to our own request was not recognised")
	}
	if sequence != 9 {
		t.Errorf("the reply was read as answering sequence %d", sequence)
	}
	if _, ok := IsEchoReply(reply, 0x4321); ok {
		t.Error("somebody else's reply was counted as ours")
	}
}

// A reply wider than the peer's interface leaves in pieces: on the stand 1428 passed a server interface of 1420.
func TestAFragmentOfAReplyIsNotTheReply(t *testing.T) {
	packet, err := EchoRequest(addr(t, "10.8.1.6"), addr(t, "10.8.1.1"), 0x1234, 3, 1428)
	if err != nil {
		t.Fatalf("the request could not be built: %v", err)
	}
	first := make([]byte, 1420)
	copy(first, packet)
	first[ipv4Header] = typeEchoReplyV4
	binary.BigEndian.PutUint16(first[2:4], 1420)
	binary.BigEndian.PutUint16(first[6:8], moreFragments)

	if _, ok := IsEchoReply(first, 0x1234); ok {
		t.Error("the first fragment of a reply was counted as the reply")
	}
}

func TestPacketsThatAreNotEchoRepliesAreIgnored(t *testing.T) {
	if _, ok := IsEchoReply(nil, 1); ok {
		t.Error("an empty packet was read as a reply")
	}
	if _, ok := IsEchoReply([]byte{0x45, 0, 0}, 1); ok {
		t.Error("a truncated packet was read as a reply")
	}

	tcp, err := EchoRequest(addr(t, "10.8.1.6"), addr(t, "1.0.0.1"), 1, 1, 60)
	if err != nil {
		t.Fatalf("the packet could not be built: %v", err)
	}
	tcp[9] = 6
	if _, ok := IsEchoReply(tcp, 1); ok {
		t.Error("a TCP packet was read as an echo reply")
	}
}

func TestARequestThatCannotBeBuiltIsRefused(t *testing.T) {
	source, target := addr(t, "10.8.1.6"), addr(t, "1.0.0.1")

	if _, err := EchoRequest(source, target, 1, 1, 27); err == nil {
		t.Error("a packet too small for its own headers was built")
	}
	if _, err := EchoRequest(source, addr(t, "fd12::1"), 1, 1, 100); err == nil {
		t.Error("a packet was built between two address families")
	}
}

func TestTheHeaderCarriesTheLengthThatWasBuilt(t *testing.T) {
	packet, err := EchoRequest(addr(t, "10.8.1.6"), addr(t, "1.0.0.1"), 1, 1, 1392)
	if err != nil {
		t.Fatalf("the request could not be built: %v", err)
	}
	if total := binary.BigEndian.Uint16(packet[2:4]); int(total) != len(packet) {
		t.Errorf("the IPv4 header says %d bytes for a packet of %d", total, len(packet))
	}

	packet, err = EchoRequest(addr(t, "fd12::2"), addr(t, "fd12::1"), 1, 1, 1392)
	if err != nil {
		t.Fatalf("the request could not be built: %v", err)
	}
	if payload := binary.BigEndian.Uint16(packet[4:6]); int(payload) != len(packet)-ipv6Header {
		t.Errorf("the IPv6 header says %d bytes of payload for %d", payload, len(packet)-ipv6Header)
	}
}
