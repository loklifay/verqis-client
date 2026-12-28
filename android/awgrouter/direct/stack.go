package direct

import (
	"context"
	"fmt"
	"net/netip"

	"github.com/amnezia-vpn/amnezia-tun2socks/v2/core"
	"github.com/amnezia-vpn/amnezia-tun2socks/v2/core/adapter"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/stack"

	"verqis-awg-router/nic"
	"verqis-awg-router/router"
	"verqis.local/dpi"
)

// outboundQueue is how many packets the stack may have waiting to reach the
// application. Overflow drops, which is what a link does.
const outboundQueue = 512

// Stack terminates the flows the demultiplexer routed past the tunnel.
//
// It is `core` from amnezia-tun2socks fed selectively: the same stack tun2socks
// puts in front of everything, given only the packets that were chosen for it.
type Stack struct {
	endpoint *channel.Endpoint
	stack    *stack.Stack
	handler  *Handler
	cancel   context.CancelFunc
}

// Outbound takes one packet the stack answered with, lying in [carried] at
// [offset]. The buffer is reused, so it is valid only until the call returns.
type Outbound func(carried []byte, offset int)

type Config struct {
	MTU int

	Outbound Outbound

	// Headroom is how much room the packets of [Config.Outbound] carry in
	// front of them, for whoever writes a header of its own there.
	Headroom int

	Decider   Decider
	Dialer    *Dialer
	Tunneller Tunneller
	Delivery  router.Delivery

	// Strategy is how the flows of the bypass direction are written. Empty is
	// a session that named none, and then nothing is wrapped.
	Strategy dpi.Strategy

	// Resolver is what answers the flows addressed to this device. Nil where
	// no resolver was raised, and then nothing here is addressed to us.
	Resolver Resolver

	// Telegram bridges flows to a blocked Telegram datacenter. Nil unless the
	// session asked for it.
	Telegram Telegram

	// Refused names a TCP flow the demultiplexer refused before classifying it.
	// It is reset before the handshake: the handler would classify it afresh,
	// knowing nothing of the refusal, and dial it.
	Refused func(source, target netip.AddrPort) bool

	// Confined names a TCP flow that is [router.AdmittedLocally], nil where none is: a name read out of
	// it may not take it into the tunnel.
	Confined func(source, target netip.AddrPort) bool

	Log func(string)
}

func New(config Config) (*Stack, error) {
	if config.Log == nil {
		config.Log = func(string) {}
	}
	nic.Silence()

	endpoint := channel.New(outboundQueue, uint32(config.MTU), "")
	handler := NewHandler(
		config.Decider,
		config.Dialer,
		config.Tunneller,
		config.Resolver,
		config.Strategy,
		config.Log,
	)
	handler.telegram = config.Telegram
	handler.delivery = config.Delivery
	handler.confined = config.Confined
	ctx, cancel := context.WithCancel(context.Background())
	handler.lifetime = ctx

	created, err := core.CreateStack(&core.Config{
		LinkEndpoint:     endpoint,
		TransportHandler: handler,
		ICMPHandler:      icmpLogger{log: config.Log},
	})
	if err != nil {
		cancel()
		return nil, fmt.Errorf("create the stack facing the application: %w", err)
	}

	// `core` installs its own TCP handler after the given options, so ours goes on last.
	replaceTCPHandler(created, handler, config.Delivery, config.Resolver, config.Refused)

	result := &Stack{endpoint: endpoint, stack: created, handler: handler, cancel: cancel}
	go drain(ctx, endpoint, config.Headroom, config.MTU, config.Outbound)
	return result, nil
}

// drain carries what the stack answers with out to [outbound] on one buffer.
// It is the only goroutine writing, and a packet wider than [mtu] grows the buffer.
func drain(
	ctx context.Context,
	endpoint *channel.Endpoint,
	headroom int,
	mtu int,
	outbound Outbound,
) {
	carried := make([]byte, headroom+mtu)
	nic.Drain(ctx, endpoint, func(packet *stack.PacketBuffer) {
		size := headroom + packet.Size()
		if size > len(carried) {
			carried = make([]byte, size)
		}
		nic.Lay(carried[headroom:size], packet)
		outbound(carried[:size], headroom)
	})
}

// Inject hands the stack one packet the demultiplexer chose for it.
func (s *Stack) Inject(packet []byte) {
	nic.Inject(s.endpoint, packet)
}

func (s *Stack) Handler() *Handler { return s.handler }

func (s *Stack) Close() {
	s.cancel()
	s.endpoint.Close()
	s.stack.Close()
}

// icmpLogger names what is dropped without handling it: the default forwarder
// answers an echo, and everything else has nowhere to go on a branch that has
// no raw socket to send it from.
type icmpLogger struct {
	log func(string)
}

func (l icmpLogger) HandlePacket(packet adapter.Packet) bool {
	transport := packet.Buffer().TransportHeader().Slice()
	if len(transport) > 0 && transport[0] == byte(header.ICMPv4Echo) {
		return false
	}
	l.log("an ICMP message that is not an echo was dropped on the direct branch")
	return false
}
