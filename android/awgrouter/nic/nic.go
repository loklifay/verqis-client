// Package nic is the interface a gVisor stack of this artifact stands on.
//
// Both stacks make a `channel.Endpoint` into a NIC and need a packet put in and a packet taken out.
// The buffers belong to whoever receives the packet, so the loop and the one copy live here.
package nic

import (
	"context"

	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"verqis.local/enginecommon"
)

// Inject hands one packet to the stack behind [endpoint], and answers whether
// it was taken: a packet that is neither IPv4 nor IPv6 is refused.
// `MakeWithData` copies into a pooled chunk, so an extra buffer here would be a per-packet allocation.
func Inject(endpoint *channel.Endpoint, packet []byte) bool {
	if len(packet) == 0 {
		return false
	}
	protocol := header.IPv4ProtocolNumber
	switch header.IPVersion(packet) {
	case header.IPv4Version:
	case header.IPv6Version:
		protocol = header.IPv6ProtocolNumber
	default:
		return false
	}

	buffered := stack.NewPacketBuffer(stack.PacketBufferOptions{
		Payload: buffer.MakeWithData(packet),
	})
	endpoint.InjectInbound(protocol, buffered)
	buffered.DecRef()
	return true
}

// Deliver copies one packet the stack answered with out with [Lay].
// The packet is released when it returns and must not outlive the call.
type Deliver func(packet *stack.PacketBuffer)

// Drain hands every packet the stack answers with to [deliver]. It holds no buffer of its own.
func Drain(ctx context.Context, endpoint *channel.Endpoint, deliver Deliver) {
	for {
		packet := endpoint.ReadContext(ctx)
		if packet == nil {
			return
		}
		deliver(packet)
		packet.DecRef()
	}
}

// Lay writes a packet out at the start of [destination], header first.
// [destination] has to have room for `packet.Size()` bytes.
//
// The views are walked as `Buffer.SubApply` would clone each one.
func Lay(destination []byte, packet *stack.PacketBuffer) {
	views, offset := packet.AsViewList()
	written := 0
	for view := views.Front(); view != nil; view = view.Next() {
		slice := view.AsSlice()
		if offset >= len(slice) {
			offset -= len(slice)
			continue
		}
		written += copy(destination[written:], slice[offset:])
		offset = 0
	}
}

// Silence turns the logging of gVisor off at the source, as it writes the addresses of forwarded flows.
func Silence() { enginecommon.SilenceGvisor() }
