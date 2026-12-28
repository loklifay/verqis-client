// Package router demultiplexes the packets of one tun device between AmneziaWG,
// which takes them raw, and a direct path that terminates them and reopens a
// protected socket, as on Android a raw packet cannot leave past the tunnel without root.
package router

import (
	"encoding/binary"
	"net/netip"
)

// Protocol numbers this package looks at. Anything else is carried by the
// default direction without a flow of its own.
const (
	protocolICMP   = 1
	protocolTCP    = 6
	protocolUDP    = 17
	protocolICMPv6 = 58
)

// The echo types of each ICMP family: the only messages with a flow of their
// own.
const (
	icmpEchoReply     = 0
	icmpEchoRequest   = 8
	icmpv6EchoRequest = 128
	icmpv6EchoReply   = 129
)

// The error types of each ICMP family. Each quotes the packet it answers right
// after its own eight-byte header.
const (
	icmpUnreachable        = 3
	icmpTimeExceeded       = 11
	icmpParameterProblem   = 12
	icmpv6Unreachable      = 1
	icmpv6TooBig           = 2
	icmpv6TimeExceeded     = 3
	icmpv6ParameterProblem = 4
	icmpHeader             = 8
)

// The two TCP flags that tell the packet opening a connection from the middle
// of a stream.
const (
	flagSyn = 0x02
	flagAck = 0x10
)

type Direction uint8

const (
	// DirectionUnknown is a flow nothing has decided about yet.
	DirectionUnknown Direction = iota

	// DirectionTunnel is forwarded as raw packets into AmneziaWG.
	DirectionTunnel

	// DirectionDirect is terminated here and re-opened on a protected socket.
	DirectionDirect

	// DirectionLocal is terminated and answered here, and never leaves the device
	// by either branch. It is the resolver this artifact runs, which must survive
	// a device with no route of the family that DirectionDirect would be dropped on.
	DirectionLocal

	// DirectionDirectDPI is the direct branch with the first payload of the flow
	// written so that a censor in the middle does not reassemble it. A rule
	// chooses it per flow.
	DirectionDirectDPI

	// DirectionBlock is refused and sent nowhere. The router already terminates
	// every flow it reads, so it is the place to drop a packet by destination.
	DirectionBlock
)

// PastTheTunnel answers whether a flow of this direction leaves the device on
// a socket of its own rather than as packets into the tunnel. Only those
// branches can be watched for the silence a censor leaves behind.
func (d Direction) PastTheTunnel() bool {
	return d == DirectionDirect || d == DirectionDirectDPI
}

func (d Direction) String() string {
	switch d {
	case DirectionTunnel:
		return "tunnel"
	case DirectionDirect:
		return "direct"
	case DirectionLocal:
		return "local"
	case DirectionDirectDPI:
		return "direct+dpi"
	case DirectionBlock:
		return "block"
	default:
		return "unknown"
	}
}

// Flow identifies one conversation by the five-tuple, or the identifier for an
// ICMP echo. An ICMP error has no flow, it belongs to the one [RelatedFlow]
// reads out of it. Flow is comparable, as it keys the conntrack map.
type Flow struct {
	Protocol uint8
	Source   netip.AddrPort
	Target   netip.AddrPort
}

// Reversed is the same conversation seen from the other end, which is how an
// inbound packet finds the flow an outbound one created.
func (f Flow) Reversed() Flow {
	return Flow{Protocol: f.Protocol, Source: f.Target, Target: f.Source}
}

// IsDNS answers whether this flow carries plain DNS, which is where the map of
// addresses to names comes from. Encrypted resolvers are not visible here.
func (f Flow) IsDNS() bool {
	return f.Protocol == protocolUDP && f.Target.Port() == 53
}

// ParseFlow reads the five-tuple out of one IP packet. A packet it cannot
// classify returns false and goes the default direction.
func ParseFlow(packet []byte) (Flow, bool) {
	if len(packet) < 1 {
		return Flow{}, false
	}
	switch packet[0] >> 4 {
	case 4:
		return parseIPv4(packet)
	case 6:
		return parseIPv6(packet)
	default:
		return Flow{}, false
	}
}

func parseIPv4(packet []byte) (Flow, bool) {
	if len(packet) < 20 {
		return Flow{}, false
	}
	headerLength := int(packet[0]&0x0f) * 4
	if headerLength < 20 || len(packet) < headerLength {
		return Flow{}, false
	}
	// A non-first fragment has no transport header, the caller finds it by address.
	if binary.BigEndian.Uint16(packet[6:8])&0x1fff != 0 {
		return Flow{}, false
	}

	protocol := packet[9]
	source := netip.AddrFrom4([4]byte(packet[12:16]))
	target := netip.AddrFrom4([4]byte(packet[16:20]))
	return withPorts(protocol, source, target, packet[headerLength:])
}

func parseIPv6(packet []byte) (Flow, bool) {
	protocol, segment, walked := ipv6Transport(packet)
	if walked != ipv6Transported {
		return Flow{}, false
	}
	source := netip.AddrFrom16([16]byte(packet[8:24]))
	target := netip.AddrFrom16([16]byte(packet[24:40]))
	return withPorts(protocol, source, target, segment)
}

// The extension headers ipv6Transport walks past. Anything else that is not a
// transport, ESP and AH among them, ends the walk unparsed.
const (
	ipv6HopByHop    = 0
	ipv6Routing     = 43
	ipv6Fragment    = 44
	ipv6Destination = 60
)

// A legitimate sender needs two or three headers at most.
const mostIPv6Headers = 8

type ipv6Walk uint8

const (
	ipv6Unwalked ipv6Walk = iota
	ipv6Transported
	// ipv6Tail is a non-first fragment, which has no transport header.
	ipv6Tail
)

// ipv6Transport walks the extension headers to the transport header. A first
// fragment is walked like an unfragmented packet: its ports are where the
// flow is.
func ipv6Transport(packet []byte) (uint8, []byte, ipv6Walk) {
	if len(packet) < 40 {
		return 0, nil, ipv6Unwalked
	}
	next, rest := packet[6], packet[40:]
	for range mostIPv6Headers {
		switch next {
		case ipv6HopByHop, ipv6Routing, ipv6Destination:
			if len(rest) < 8 {
				return 0, nil, ipv6Unwalked
			}
			length := (int(rest[1]) + 1) * 8
			if len(rest) < length {
				return 0, nil, ipv6Unwalked
			}
			next, rest = rest[0], rest[length:]

		case ipv6Fragment:
			if len(rest) < 8 {
				return 0, nil, ipv6Unwalked
			}
			if binary.BigEndian.Uint16(rest[2:4])>>3 != 0 {
				return 0, nil, ipv6Tail
			}
			next, rest = rest[0], rest[8:]

		default:
			return next, rest, ipv6Transported
		}
	}
	return 0, nil, ipv6Unwalked
}

func withPorts(protocol uint8, source, target netip.Addr, payload []byte) (Flow, bool) {
	switch protocol {
	case protocolTCP, protocolUDP:
		if len(payload) < 4 {
			return Flow{}, false
		}
		return Flow{
			Protocol: protocol,
			Source:   netip.AddrPortFrom(source, binary.BigEndian.Uint16(payload[0:2])),
			Target:   netip.AddrPortFrom(target, binary.BigEndian.Uint16(payload[2:4])),
		}, true

	case protocolICMP, protocolICMPv6:
		// Echo carries an identifier where the ports would be.
		if len(payload) < icmpHeader || !isEcho(protocol, payload[0]) {
			return Flow{}, false
		}
		identifier := binary.BigEndian.Uint16(payload[4:6])
		return Flow{
			Protocol: protocol,
			Source:   netip.AddrPortFrom(source, identifier),
			Target:   netip.AddrPortFrom(target, identifier),
		}, true

	default:
		return Flow{}, false
	}
}

func isEcho(protocol, kind uint8) bool {
	if protocol == protocolICMP {
		return kind == icmpEchoRequest || kind == icmpEchoReply
	}
	return kind == icmpv6EchoRequest || kind == icmpv6EchoReply
}

func isError(protocol, kind uint8) bool {
	switch protocol {
	case protocolICMP:
		return kind == icmpUnreachable || kind == icmpTimeExceeded || kind == icmpParameterProblem
	case protocolICMPv6:
		return kind == icmpv6Unreachable || kind == icmpv6TooBig ||
			kind == icmpv6TimeExceeded || kind == icmpv6ParameterProblem
	default:
		return false
	}
}

// RelatedFlow reads the flow an ICMP error answers out of the packet it quotes,
// in the orientation that packet travelled. A quote of the other family is
// someone else's packet.
func RelatedFlow(packet []byte) (Flow, bool) {
	protocol, segment := transportSegment(packet)
	if len(segment) < icmpHeader || !isError(protocol, segment[0]) {
		return Flow{}, false
	}
	quoted, parsed := ParseFlow(segment[icmpHeader:])
	if !parsed || quoted.Source.Addr().Is4() != (protocol == protocolICMP) {
		return Flow{}, false
	}
	return quoted, true
}

// TargetOf reads only the destination address, which is all a fragment or an
// unclassifiable packet can offer.
func TargetOf(packet []byte) (netip.Addr, bool) {
	if len(packet) < 1 {
		return netip.Addr{}, false
	}
	switch packet[0] >> 4 {
	case 4:
		if len(packet) < 20 {
			return netip.Addr{}, false
		}
		return netip.AddrFrom4([4]byte(packet[16:20])), true
	case 6:
		if len(packet) < 40 {
			return netip.Addr{}, false
		}
		return netip.AddrFrom16([16]byte(packet[24:40])), true
	default:
		return netip.Addr{}, false
	}
}

// PayloadOf returns the transport payload of a packet [ParseFlow] accepted, or
// nil for one it did not.
func PayloadOf(packet []byte) []byte {
	return transportPayload(transportSegment(packet))
}

// OpensConnection answers whether a TCP packet is the one that opens a
// connection. Any other packet of an unknown flow has no handshake to read a
// name from and must not be terminated on the slow path.
func OpensConnection(packet []byte) bool {
	protocol, segment := transportSegment(packet)
	if protocol != protocolTCP || len(segment) < 14 {
		return false
	}
	flags := segment[13]
	return flags&flagSyn != 0 && flags&flagAck == 0
}

// transportSegment finds where the transport header starts.
func transportSegment(packet []byte) (uint8, []byte) {
	switch {
	case len(packet) < 1:
		return 0, nil

	case packet[0]>>4 == 4:
		if len(packet) < 20 {
			return 0, nil
		}
		headerLength := int(packet[0]&0x0f) * 4
		if headerLength < 20 || len(packet) < headerLength {
			return 0, nil
		}
		return packet[9], packet[headerLength:]

	case packet[0]>>4 == 6:
		protocol, segment, walked := ipv6Transport(packet)
		if walked != ipv6Transported {
			return 0, nil
		}
		return protocol, segment

	default:
		return 0, nil
	}
}

func transportPayload(protocol uint8, segment []byte) []byte {
	switch protocol {
	case protocolUDP:
		if len(segment) < 8 {
			return nil
		}
		return segment[8:]

	case protocolTCP:
		if len(segment) < 20 {
			return nil
		}
		offset := int(segment[12]>>4) * 4
		if offset < 20 || len(segment) < offset {
			return nil
		}
		return segment[offset:]

	default:
		return nil
	}
}
