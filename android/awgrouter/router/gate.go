package router

import "net/netip"

// Gate decides once per new outbound flow whether it is admitted, for strict
// split tunnelling (amnezia-client#2457). An excluded app can force traffic onto
// the tunnel with SO_BINDTODEVICE. A nil Gate admits everything.
type Gate interface {
	// Admit answers what this flow may do, a refusal resets TCP and answers a datagram that its port is closed.
	// [local] is [Decider.StaysLocal] of it.
	Admit(flow Flow, packet []byte, local bool) Admission

	// AdmitUnparsed answers for a packet with no flow, where followed means an admitted flow decided its destination.
	AdmitUnparsed(packet []byte, followed bool) bool
}

// Admission is what a [Gate] lets a new flow do.
type Admission uint8

const (
	Refused Admission = iota
	Admitted

	// AdmittedLocally is a flow of an app kept off the network: past the tunnel or nowhere, whatever is learned of it later.
	AdmittedLocally
)

// OwnerAdmits answers what the application that owns a flow may do with it.
// On Android it bridges to ConnectivityManager.getConnectionOwnerUid and
// is called only for protocols whose owner the platform can name.
type OwnerAdmits func(protocol uint8, source, target netip.AddrPort, local bool) Admission

type ownerGate struct {
	admits OwnerAdmits

	// strict refuses what no owner can be named for.
	strict bool
}

// NewOwnerGate builds a gate that admits a flow when its owner is allowed. An
// ICMP echo request is refused, as an unprivileged app can send one through a
// ping socket bound to the tunnel and no owner can be named for it.
func NewOwnerGate(admits OwnerAdmits) Gate {
	return &ownerGate{admits: admits, strict: true}
}

// NewAppBlockGate judges TCP and UDP by their owner, as [NewOwnerGate] does, for
// apps blocked without a strict split. What names no owner passes.
func NewAppBlockGate(admits OwnerAdmits) Gate {
	return &ownerGate{admits: admits}
}

func (g *ownerGate) Admit(flow Flow, packet []byte, local bool) Admission {
	switch flow.Protocol {
	case protocolTCP, protocolUDP:
		return g.admits(flow.Protocol, flow.Source, flow.Target, local)
	default:
		if g.strict && isEchoRequest(packet) {
			return Refused
		}
		return Admitted
	}
}

// AdmitUnparsed passes a non-first fragment, which is all an unparsed IPv4
// packet can be, when it follows an admitted head to its destination. Any other
// unparsed IPv6 packet is refused, as its ports may sit behind an unread header.
func (g *ownerGate) AdmitUnparsed(packet []byte, followed bool) bool {
	if !g.strict {
		return true
	}
	if !followed || len(packet) == 0 {
		return false
	}
	switch packet[0] >> 4 {
	case 4:
		return true
	case 6:
		_, _, walked := ipv6Transport(packet)
		return walked == ipv6Tail
	default:
		return false
	}
}

func isEchoRequest(packet []byte) bool {
	protocol, segment := transportSegment(packet)
	if len(segment) == 0 {
		return false
	}
	switch protocol {
	case protocolICMP:
		return segment[0] == icmpEchoRequest
	case protocolICMPv6:
		return segment[0] == icmpv6EchoRequest
	default:
		return false
	}
}
