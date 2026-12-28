package router

import (
	"time"

	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/header"
)

// refusalsPerSecond bounds the answers to programs that keep sending.
const refusalsPerSecond = 100

// The most an ICMP error of each family may take, its own headers included.
const (
	largestErrorV4 = header.IPv4MinimumProcessableDatagramSize
	largestErrorV6 = header.IPv6MinimumMTU
)

// refuse answers a datagram that goes nowhere as its destination would with the
// port closed. A browser then leaves QUIC for TCP at once, without its timeout.
func (d *Demux) refuse(flow Flow, packet []byte) {
	if flow.Protocol != protocolUDP || !d.mayRefuse() {
		return
	}
	if _, err := d.device.Write([][]byte{portUnreachable(flow, packet)}, Offset); err != nil {
		d.log("a refusal did not reach the interface")
	}
}

func (d *Demux) mayRefuse() bool {
	now := d.now()
	d.mutex.Lock()
	defer d.mutex.Unlock()
	if now.Sub(d.refusing) >= time.Second {
		d.refusing, d.refusals = now, 0
	}
	d.refusals++
	return d.refusals <= refusalsPerSecond
}

// portUnreachable is the ICMP error of the flow's target about packet, behind
// the headroom of [Offset].
func portUnreachable(flow Flow, packet []byte) []byte {
	from := tcpip.AddrFromSlice(flow.Target.Addr().AsSlice())
	to := tcpip.AddrFromSlice(flow.Source.Addr().AsSlice())

	if flow.Target.Addr().Is4() {
		const headers = header.IPv4MinimumSize + header.ICMPv4MinimumSize
		quoted := packet[:min(len(packet), largestErrorV4-headers)]
		buffer := make([]byte, Offset+headers+len(quoted))
		outer := header.IPv4(buffer[Offset:])
		outer.Encode(&header.IPv4Fields{
			TotalLength: uint16(headers + len(quoted)),
			TTL:         64,
			Protocol:    uint8(header.ICMPv4ProtocolNumber),
			SrcAddr:     from,
			DstAddr:     to,
		})
		outer.SetChecksum(^outer.CalculateChecksum())
		message := header.ICMPv4(outer.Payload())
		message.SetType(header.ICMPv4DstUnreachable)
		message.SetCode(header.ICMPv4PortUnreachable)
		copy(message.Payload(), quoted)
		message.SetChecksum(header.ICMPv4Checksum(message, 0))
		return buffer
	}

	const headers = header.IPv6MinimumSize + header.ICMPv6MinimumSize
	quoted := packet[:min(len(packet), largestErrorV6-headers)]
	buffer := make([]byte, Offset+headers+len(quoted))
	outer := header.IPv6(buffer[Offset:])
	outer.Encode(&header.IPv6Fields{
		PayloadLength:     uint16(header.ICMPv6MinimumSize + len(quoted)),
		TransportProtocol: header.ICMPv6ProtocolNumber,
		HopLimit:          64,
		SrcAddr:           from,
		DstAddr:           to,
	})
	message := header.ICMPv6(outer.Payload())
	message.SetType(header.ICMPv6DstUnreachable)
	message.SetCode(header.ICMPv6PortUnreachable)
	copy(message.Payload(), quoted)
	message.SetChecksum(header.ICMPv6Checksum(header.ICMPv6ChecksumParams{Header: message, Src: from, Dst: to}))
	return buffer
}
