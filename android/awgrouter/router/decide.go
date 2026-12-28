package router

import "net/netip"

// Protocol numbers a decision can depend on. A datagram carries its payload in
// the first packet, a TCP connection does not.
const (
	ProtocolTCP = protocolTCP
	ProtocolUDP = protocolUDP
)

// Verdict is what the demultiplexer does with the packet that opened a flow.
type Verdict uint8

const (
	// VerdictForward means the direction is settled: send this packet and every
	// one after it that way, without asking again.
	VerdictForward Verdict = iota

	// VerdictHold means the name is still arriving, as in a QUIC ClientHello
	// spread over several datagrams. Keep the packet and ask again with the next.
	VerdictHold

	// VerdictSniff means the name can only come from the stream, so the flow is
	// terminated and read. TCP only.
	VerdictSniff
)

// Decider answers where a flow goes.
//
// The demultiplexer needs only a direction and knows nothing about names.
type Decider interface {
	// Decide is asked once per flow, with its first payload (empty for TCP).
	Decide(flow Flow, payload []byte) (Direction, Verdict)

	// StaysLocal answers whether the LAN bypass is what takes this flow past the
	// tunnel, asked before [Decider.Decide] and holding nothing.
	StaysLocal(flow Flow, payload []byte) bool

	// ForName answers for a name read from the stream, or by target when none was.
	ForName(name string, target netip.AddrPort) Direction

	// Forget drops what was held for a decided, dropped or expired flow.
	Forget(flow Flow)

	// ObserveDNS reads the addresses out of one DNS response from either branch.
	ObserveDNS(payload []byte)

	// Default is where everything nothing could name goes.
	Default() Direction

	// Undecided is where a flow goes whose name there was no room to read: the way
	// of its target where no rule about a name is stricter than it.
	Undecided(target netip.AddrPort, protocol uint8) Direction
}
