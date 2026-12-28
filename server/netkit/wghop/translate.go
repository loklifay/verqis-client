package wghop

import (
	"math/rand/v2"
	"net/netip"
	"sync"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/checksum"
	"gvisor.dev/gvisor/pkg/tcpip/header"
)

const (
	// maxFlows bounds the table, past it the longest silent flow gives way.
	maxFlows = 16384

	sweepEvery = 30 * time.Second
	streamIdle = 2 * time.Hour
	otherIdle  = 3 * time.Minute

	portAttempts = 64
	lowestPort   = 1024
)

// flow is one conversation as the session has it. An echo has its identifier
// for the local port and none for the far one.
type flow struct {
	protocol      uint8
	local, remote netip.AddrPort
}

// answer is what a packet coming back is told by.
type answer struct {
	protocol uint8
	remote   netip.AddrPort
	port     uint16
}

type translation struct {
	flow flow
	port uint16
	seen time.Time
}

// translator gives packets of the session the address a server of the chain
// handed this device, which is the only one that server takes, and takes it
// off the answers. A port is changed only where two flows would share one.
type translator struct {
	v4, v6 netip.Addr

	mutex   sync.Mutex
	out     map[flow]*translation
	back    map[answer]*translation
	swept   time.Time
	session [2]netip.Addr
}

func newTranslator(addresses []netip.Addr) *translator {
	v4, v6 := firstOfEach(addresses)
	return &translator{v4: v4, v6: v6, out: map[flow]*translation{}, back: map[answer]*translation{}}
}

// firstOfEach is the first address of each family.
func firstOfEach(addresses []netip.Addr) (v4, v6 netip.Addr) {
	for _, address := range addresses {
		if address.Is4() && !v4.IsValid() {
			v4 = address
		}
		if address.Is6() && !v6.IsValid() {
			v6 = address
		}
	}
	return v4, v6
}

func destinationOf(packet []byte) (netip.Addr, bool) {
	switch header.IPVersion(packet) {
	case header.IPv4Version:
		if len(packet) >= header.IPv4MinimumSize {
			return netip.AddrFrom4([4]byte(packet[16:20])), true
		}
	case header.IPv6Version:
		if len(packet) >= header.IPv6MinimumSize {
			return netip.AddrFrom16([16]byte(packet[24:40])), true
		}
	}
	return netip.Addr{}, false
}

// leave rewrites [packet] to come from the server's own address. False leaves
// it untouched: a family the server gave no address in, or a form with no flow.
func (t *translator) leave(packet []byte, now time.Time) bool {
	view, ok := parse(packet)
	if !ok {
		return false
	}
	own := t.v4
	if view.v6 {
		own = t.v6
	}
	if !own.IsValid() {
		return false
	}
	if view.later {
		view.setSource(own, 0)
		return true
	}
	if view.failure {
		return false
	}

	t.mutex.Lock()
	port := t.take(flow{protocol: view.protocol, local: view.source(), remote: view.destination()}, now)
	t.session[family(view.v6)] = view.source().Addr()
	t.mutex.Unlock()
	view.setSource(own, port)
	return true
}

// arrive puts the session's address back on an answer. False is a packet that
// belongs to what the chain itself runs through this server.
func (t *translator) arrive(packet []byte, now time.Time) bool {
	view, ok := parse(packet)
	if !ok {
		return false
	}
	t.mutex.Lock()
	defer t.mutex.Unlock()
	if view.later {
		session := t.session[family(view.v6)]
		if !session.IsValid() || !t.converses(view.source().Addr()) {
			return false
		}
		view.setDestination(session, 0)
		return true
	}
	if view.failure {
		return t.arriveFailure(view)
	}
	known := t.back[answer{protocol: view.protocol, remote: view.source(), port: view.destination().Port()}]
	if known == nil {
		return false
	}
	known.seen = now
	view.setDestination(known.flow.local.Addr(), known.flow.local.Port())
	return true
}

// arriveFailure gives an ICMP error back to the flow it quotes.
func (t *translator) arriveFailure(view packetView) bool {
	quoted, ok := parse(view.quoted())
	if !ok || quoted.later || quoted.failure {
		return false
	}
	known := t.back[answer{protocol: quoted.protocol, remote: quoted.destination(), port: quoted.source().Port()}]
	if known == nil {
		return false
	}
	quoted.setSource(known.flow.local.Addr(), known.flow.local.Port())
	view.setDestination(known.flow.local.Addr(), 0)
	view.sumFailure()
	return true
}

func (t *translator) converses(remote netip.Addr) bool {
	for known := range t.back {
		if known.remote.Addr() == remote {
			return true
		}
	}
	return false
}

func (t *translator) take(of flow, now time.Time) uint16 {
	if known := t.out[of]; known != nil {
		known.seen = now
		return known.port
	}
	if now.Sub(t.swept) > sweepEvery {
		t.sweep(now)
	}
	if len(t.out) >= maxFlows {
		t.forgetOldest()
	}
	port := of.local.Port()
	for range portAttempts {
		if t.back[answer{protocol: of.protocol, remote: of.remote, port: port}] == nil {
			break
		}
		port = uint16(lowestPort + rand.IntN(65536-lowestPort))
	}
	if taken := t.back[answer{protocol: of.protocol, remote: of.remote, port: port}]; taken != nil {
		delete(t.out, taken.flow)
	}
	made := &translation{flow: of, port: port, seen: now}
	t.out[of] = made
	t.back[answer{protocol: of.protocol, remote: of.remote, port: port}] = made
	return port
}

func (t *translator) sweep(now time.Time) {
	t.swept = now
	for of, known := range t.out {
		idle := otherIdle
		if of.protocol == uint8(header.TCPProtocolNumber) {
			idle = streamIdle
		}
		if now.Sub(known.seen) > idle {
			t.forget(known)
		}
	}
}

func (t *translator) forgetOldest() {
	var oldest *translation
	for _, known := range t.out {
		if oldest == nil || known.seen.Before(oldest.seen) {
			oldest = known
		}
	}
	t.forget(oldest)
}

func (t *translator) forget(known *translation) {
	delete(t.out, known.flow)
	delete(t.back, answer{protocol: known.flow.protocol, remote: known.flow.remote, port: known.port})
}

func family(v6 bool) int {
	if v6 {
		return 1
	}
	return 0
}

// packetView is one IP packet with a transport this package can rewrite.
type packetView struct {
	network, transport []byte
	protocol           uint8
	v6                 bool

	// later is a fragment past the first, which names no ports.
	later bool

	// failure is an ICMP error, which is about another packet.
	failure bool
}

func parse(packet []byte) (packetView, bool) {
	switch header.IPVersion(packet) {
	case header.IPv4Version:
		if len(packet) < header.IPv4MinimumSize {
			return packetView{}, false
		}
		ip := header.IPv4(packet)
		size := int(ip.HeaderLength())
		if size < header.IPv4MinimumSize || size > len(packet) {
			return packetView{}, false
		}
		view := packetView{network: packet, transport: packet[size:], protocol: ip.Protocol(), later: ip.FragmentOffset() != 0}
		return view.checked()
	case header.IPv6Version:
		if len(packet) < header.IPv6MinimumSize {
			return packetView{}, false
		}
		view := packetView{network: packet, transport: packet[header.IPv6MinimumSize:], protocol: packet[6], v6: true}
		return view.checked()
	}
	return packetView{}, false
}

func (p packetView) checked() (packetView, bool) {
	if p.later {
		return p, true
	}
	switch tcpip.TransportProtocolNumber(p.protocol) {
	case header.TCPProtocolNumber:
		return p, len(p.transport) >= header.TCPMinimumSize
	case header.UDPProtocolNumber:
		return p, len(p.transport) >= header.UDPMinimumSize
	case header.ICMPv4ProtocolNumber:
		if p.v6 || len(p.transport) < header.ICMPv4MinimumSize {
			return p, false
		}
		switch header.ICMPv4(p.transport).Type() {
		case header.ICMPv4Echo, header.ICMPv4EchoReply:
			return p, true
		case header.ICMPv4DstUnreachable, header.ICMPv4TimeExceeded, header.ICMPv4ParamProblem:
			p.failure = true
			return p, true
		}
	case header.ICMPv6ProtocolNumber:
		if !p.v6 || len(p.transport) < header.ICMPv6MinimumSize {
			return p, false
		}
		switch header.ICMPv6(p.transport).Type() {
		case header.ICMPv6EchoRequest, header.ICMPv6EchoReply:
			return p, true
		case header.ICMPv6DstUnreachable, header.ICMPv6PacketTooBig, header.ICMPv6TimeExceeded, header.ICMPv6ParamProblem:
			p.failure = true
			return p, true
		}
	}
	return p, false
}

// quoted is the packet an ICMP error is about, after its eight bytes.
func (p packetView) quoted() []byte { return p.transport[8:] }

func (p packetView) addresses() (source, destination netip.Addr) {
	if p.v6 {
		return netip.AddrFrom16([16]byte(p.network[8:24])), netip.AddrFrom16([16]byte(p.network[24:40]))
	}
	return netip.AddrFrom4([4]byte(p.network[12:16])), netip.AddrFrom4([4]byte(p.network[16:20]))
}

func (p packetView) ports() (source, destination uint16) {
	if p.later || p.failure {
		return 0, 0
	}
	switch tcpip.TransportProtocolNumber(p.protocol) {
	case header.TCPProtocolNumber:
		return header.TCP(p.transport).SourcePort(), header.TCP(p.transport).DestinationPort()
	case header.UDPProtocolNumber:
		return header.UDP(p.transport).SourcePort(), header.UDP(p.transport).DestinationPort()
	case header.ICMPv4ProtocolNumber:
		return echoPorts(header.ICMPv4(p.transport).Ident(), header.ICMPv4(p.transport).Type() == header.ICMPv4Echo)
	default:
		return echoPorts(header.ICMPv6(p.transport).Ident(), header.ICMPv6(p.transport).Type() == header.ICMPv6EchoRequest)
	}
}

// echoPorts puts the identifier on the side that asked.
func echoPorts(identifier uint16, asked bool) (source, destination uint16) {
	if asked {
		return identifier, 0
	}
	return 0, identifier
}

func (p packetView) source() netip.AddrPort {
	address, _ := p.addresses()
	port, _ := p.ports()
	return netip.AddrPortFrom(address, port)
}

func (p packetView) destination() netip.AddrPort {
	_, address := p.addresses()
	_, port := p.ports()
	return netip.AddrPortFrom(address, port)
}

func (p packetView) setSource(address netip.Addr, port uint16)      { p.set(address, port, true) }
func (p packetView) setDestination(address netip.Addr, port uint16) { p.set(address, port, false) }

// set rewrites one side of the packet and every checksum over it.
func (p packetView) set(address netip.Addr, port uint16, source bool) {
	was, now := p.source().Addr(), tcpip.AddrFromSlice(address.AsSlice())
	if !source {
		was = p.destination().Addr()
	}
	before := tcpip.AddrFromSlice(was.AsSlice())
	p.setPort(port, source)
	p.sumAddress(before, now)
	switch {
	case p.v6 && source:
		header.IPv6(p.network).SetSourceAddress(now)
	case p.v6:
		header.IPv6(p.network).SetDestinationAddress(now)
	case source:
		header.IPv4(p.network).SetSourceAddressWithChecksumUpdate(now)
	default:
		header.IPv4(p.network).SetDestinationAddressWithChecksumUpdate(now)
	}
}

func (p packetView) setPort(port uint16, source bool) {
	if p.later || p.failure {
		return
	}
	switch tcpip.TransportProtocolNumber(p.protocol) {
	case header.TCPProtocolNumber:
		if source {
			header.TCP(p.transport).SetSourcePortWithChecksumUpdate(port)
		} else {
			header.TCP(p.transport).SetDestinationPortWithChecksumUpdate(port)
		}
	case header.UDPProtocolNumber:
		udp := header.UDP(p.transport)
		switch summed := udp.Checksum() != 0; {
		case summed && source:
			udp.SetSourcePortWithChecksumUpdate(port)
		case summed:
			udp.SetDestinationPortWithChecksumUpdate(port)
		case source:
			udp.SetSourcePort(port)
		default:
			udp.SetDestinationPort(port)
		}
	case header.ICMPv4ProtocolNumber:
		header.ICMPv4(p.transport).SetIdentWithChecksumUpdate(port)
	case header.ICMPv6ProtocolNumber:
		header.ICMPv6(p.transport).SetIdentWithChecksumUpdate(port)
	}
}

// sumAddress carries an address change into the transport's checksum, which a
// later fragment holds none of.
func (p packetView) sumAddress(before, now tcpip.Address) {
	if p.later {
		return
	}
	switch tcpip.TransportProtocolNumber(p.protocol) {
	case header.TCPProtocolNumber:
		header.TCP(p.transport).UpdateChecksumPseudoHeaderAddress(before, now, true)
	case header.UDPProtocolNumber:
		if udp := header.UDP(p.transport); udp.Checksum() != 0 {
			udp.UpdateChecksumPseudoHeaderAddress(before, now, true)
		}
	case header.ICMPv6ProtocolNumber:
		if !p.failure {
			header.ICMPv6(p.transport).UpdateChecksumPseudoHeaderAddress(before, now)
		}
	}
}

// sumFailure sums an ICMP error whole, since what it quotes has changed.
func (p packetView) sumFailure() {
	if !p.v6 {
		icmp := header.ICMPv4(p.transport)
		icmp.SetChecksum(0)
		icmp.SetChecksum(^checksum.Checksum(icmp, 0))
		return
	}
	icmp := header.ICMPv6(p.transport)
	source, destination := p.addresses()
	icmp.SetChecksum(0)
	icmp.SetChecksum(header.ICMPv6Checksum(header.ICMPv6ChecksumParams{
		Header: icmp, Src: tcpip.AddrFromSlice(source.AsSlice()), Dst: tcpip.AddrFromSlice(destination.AsSlice()),
	}))
}
