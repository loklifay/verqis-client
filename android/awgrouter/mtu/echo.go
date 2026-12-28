package mtu

import (
	"encoding/binary"
	"fmt"
	"net/netip"
)

// The probe is an echo request: its size is free and anything routed into the tunnel answers it.
// A DNS query cannot do the job, as resolvers cap the UDP query size far below the sizes measured.
const (
	ipv4Header  = 20
	ipv6Header  = 40
	echoHeader  = 8
	ipv4Version = 4<<4 | ipv4Header/4

	protocolICMPv4 = 1
	protocolICMPv6 = 58

	typeEchoRequestV4 = 8
	typeEchoReplyV4   = 0
	typeEchoRequestV6 = 128
	typeEchoReplyV6   = 129

	// A fragmented probe would arrive in pieces and report a size that does not fit.
	dontFragment = 0x4000

	// A reply in pieces is cut, not whole. IPv6 shows it by a next header that is not ICMPv6.
	moreFragments  = 0x2000
	fragmentOffset = 0x1fff

	// Far enough for the peer and everything behind it.
	timeToLive = 64
)

// EchoRequest builds one echo request of exactly [size] bytes, headers
// included, addressed from [source] to [target] of the same family.
func EchoRequest(source, target netip.Addr, id, sequence uint16, size int) ([]byte, error) {
	source, target = source.Unmap(), target.Unmap()
	if source.Is6() != target.Is6() {
		return nil, fmt.Errorf("cannot echo from %s to %s", source, target)
	}

	header := ipv4Header
	if target.Is6() {
		header = ipv6Header
	}
	if size < header+echoHeader {
		return nil, fmt.Errorf("a %d-byte packet has no room for an echo request", size)
	}

	packet := make([]byte, size)
	message := packet[header:]
	if target.Is6() {
		buildIPv6(packet, source, target, len(message))
		message[0] = typeEchoRequestV6
	} else {
		buildIPv4(packet, source, target, size)
		message[0] = typeEchoRequestV4
	}
	binary.BigEndian.PutUint16(message[4:6], id)
	binary.BigEndian.PutUint16(message[6:8], sequence)

	if target.Is6() {
		binary.BigEndian.PutUint16(message[2:4], checksum(pseudoHeaderV6(source, target, len(message)), message))
	} else {
		binary.BigEndian.PutUint16(message[2:4], checksum(nil, message))
	}
	return packet, nil
}

// IsEchoReply says whether this packet is the answer to the request [id]
// carried, and which of its sequence numbers it answers.
// The identifier keeps a late reply of an earlier probe from counting for the current size.
func IsEchoReply(packet []byte, id uint16) (uint16, bool) {
	if len(packet) < 1 {
		return 0, false
	}
	var message []byte
	switch {
	case packet[0]>>4 == 4:
		if len(packet) < ipv4Header {
			return 0, false
		}
		length := int(packet[0]&0x0f) * 4
		if length < ipv4Header || len(packet) < length+echoHeader || packet[9] != protocolICMPv4 {
			return 0, false
		}
		if binary.BigEndian.Uint16(packet[6:8])&(moreFragments|fragmentOffset) != 0 {
			return 0, false
		}
		message = packet[length:]
		if message[0] != typeEchoReplyV4 {
			return 0, false
		}

	case packet[0]>>4 == 6:
		if len(packet) < ipv6Header+echoHeader || packet[6] != protocolICMPv6 {
			return 0, false
		}
		message = packet[ipv6Header:]
		if message[0] != typeEchoReplyV6 {
			return 0, false
		}

	default:
		return 0, false
	}

	if binary.BigEndian.Uint16(message[4:6]) != id {
		return 0, false
	}
	return binary.BigEndian.Uint16(message[6:8]), true
}

func buildIPv4(packet []byte, source, target netip.Addr, size int) {
	packet[0] = ipv4Version
	binary.BigEndian.PutUint16(packet[2:4], uint16(size))
	binary.BigEndian.PutUint16(packet[6:8], dontFragment)
	packet[8] = timeToLive
	packet[9] = protocolICMPv4
	copy(packet[12:16], source.AsSlice())
	copy(packet[16:20], target.AsSlice())
	binary.BigEndian.PutUint16(packet[10:12], checksum(nil, packet[:ipv4Header]))
}

func buildIPv6(packet []byte, source, target netip.Addr, payload int) {
	packet[0] = 6 << 4
	binary.BigEndian.PutUint16(packet[4:6], uint16(payload))
	packet[6] = protocolICMPv6
	packet[7] = timeToLive
	copy(packet[8:24], source.AsSlice())
	copy(packet[24:40], target.AsSlice())
}

// pseudoHeaderV6 is what ICMPv6 folds into its checksum and ICMPv4 does not.
func pseudoHeaderV6(source, target netip.Addr, payload int) []byte {
	header := make([]byte, 40)
	copy(header[0:16], source.AsSlice())
	copy(header[16:32], target.AsSlice())
	binary.BigEndian.PutUint32(header[32:36], uint32(payload))
	header[39] = protocolICMPv6
	return header
}

// checksum is the one's complement sum every header here is covered by.
func checksum(prefix, body []byte) uint16 {
	var total uint32
	sum := func(data []byte) {
		for index := 0; index+1 < len(data); index += 2 {
			total += uint32(binary.BigEndian.Uint16(data[index : index+2]))
		}
		if len(data)%2 == 1 {
			total += uint32(data[len(data)-1]) << 8
		}
	}
	sum(prefix)
	sum(body)

	for total>>16 != 0 {
		total = total&0xffff + total>>16
	}
	return ^uint16(total)
}
