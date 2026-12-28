package awg

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"

	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv6"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"

	"verqis-awg-router/direct"
	"verqis-awg-router/nic"
	"verqis-awg-router/router"
)

const (
	netstackQueue = 256

	// The range the slow path dials from, as the answer is told apart by its flow and the port must be known first.
	firstDialPort = 40000
	lastDialPort  = 60000
)

var errNoDialPort = errors.New("every port of the tunnel-side stack is held")

// Registry is the conntrack half the slow path writes to: a connection dialled
// inside the tunnel has to be recognised on the way back.
type Registry interface {
	RegisterSlow(flow router.Flow)
	ForgetSlow(flow router.Flow)
}

// Carrier is the engine side as this stack needs it: a buffer to lay a packet in,
// and the queue that takes it. A packet laid straight into its carrying buffer costs one copy.
type Carrier interface {
	Borrow(size int) []byte
	Queue(packet []byte) bool
}

// Netstack is the one TCP stack of the process, used only by the slow path: a TCP flow whose name was
// hidden from DNS and found by its first bytes to belong in the tunnel, the resolver, and every flow
// of a proxy session. Ordinary traffic goes through as raw packets and meets no stack.
type Netstack struct {
	stack     *stack.Stack
	endpoint  *channel.Endpoint
	addresses map[bool]netip.Addr // keyed by is-IPv6
	registry  Registry
	cancel    context.CancelFunc

	dialled  atomic.Int64
	refused  atomic.Int64
	injected atomic.Int64
	sent     atomic.Int64
	dropped  atomic.Int64

	mutex sync.Mutex
	next  uint16
	held  map[uint16]struct{}
}

func NewNetstack(
	addresses []netip.Addr,
	mtu int,
	registry Registry,
	carrier Carrier,
) (*Netstack, error) {
	// A proxy session raises only this stack, and gVisor logs flow addresses by default to the system log.
	nic.Silence()

	created := stack.New(stack.Options{
		NetworkProtocols: []stack.NetworkProtocolFactory{
			ipv4.NewProtocol,
			ipv6.NewProtocol,
		},
		TransportProtocols: []stack.TransportProtocolFactory{
			tcp.NewProtocol,
			udp.NewProtocol,
		},
	})
	endpoint := channel.New(netstackQueue, uint32(mtu), "")
	if err := created.CreateNIC(1, endpoint); err != nil {
		return nil, fmt.Errorf("create the tunnel-side NIC: %v", err)
	}

	owned := make(map[bool]netip.Addr)
	for _, address := range addresses {
		address = address.Unmap()
		protocol := tcpip.ProtocolAddress{
			Protocol: ipv4.ProtocolNumber,
			AddressWithPrefix: tcpip.AddressWithPrefix{
				Address:   tcpip.AddrFromSlice(address.AsSlice()),
				PrefixLen: address.BitLen(),
			},
		}
		if address.Is6() {
			protocol.Protocol = ipv6.ProtocolNumber
		}
		if err := created.AddProtocolAddress(1, protocol, stack.AddressProperties{}); err != nil {
			return nil, fmt.Errorf("give the tunnel-side NIC its address: %v", err)
		}
		owned[address.Is6()] = address
	}

	created.SetRouteTable([]tcpip.Route{
		{Destination: header.IPv4EmptySubnet, NIC: 1},
		{Destination: header.IPv6EmptySubnet, NIC: 1},
	})

	ctx, cancel := context.WithCancel(context.Background())
	result := &Netstack{
		stack:     created,
		endpoint:  endpoint,
		addresses: owned,
		registry:  registry,
		cancel:    cancel,
		next:      firstDialPort,
		held:      make(map[uint16]struct{}),
	}
	go nic.Drain(ctx, endpoint, func(packet *stack.PacketBuffer) {
		carried := carrier.Borrow(packet.Size())
		nic.Lay(carried, packet)
		if carrier.Queue(carried) {
			result.sent.Add(1)
			return
		}
		result.dropped.Add(1)
	})
	return result, nil
}

// Inject hands the stack a packet the demultiplexer recognised as belonging to
// a connection this stack opened.
func (n *Netstack) Inject(packet []byte) {
	if nic.Inject(n.endpoint, packet) {
		n.injected.Add(1)
	}
}

// DialTunnel opens a connection to [destination] from inside the tunnel.
//
// The local port is chosen here so the flow is in the table before the handshake
// leaves, as nothing else tells the answer apart from other packets.
func (n *Netstack) DialTunnel(ctx context.Context, destination netip.AddrPort) (net.Conn, error) {
	bound, err := n.bind(router.ProtocolTCP, destination)
	if err != nil {
		return nil, err
	}
	connection, err := gonet.DialTCPWithBind(ctx, n.stack, bound.local, bound.remote, bound.protocol)
	if err != nil {
		n.unbind(bound)
		return nil, fmt.Errorf("dial inside the tunnel: %w", err)
	}
	n.dialled.Add(1)
	return &tunnelConnection{TCPConn: connection, flow: bound.flow, owner: n}, nil
}

// DialDatagram opens a datagram association to [destination] from inside the
// tunnel, reserving its port as DialTunnel does. Binding is no handshake, so
// [ctx] only fails the call before it starts and the connection deadline bounds the wait.
func (n *Netstack) DialDatagram(ctx context.Context, destination netip.AddrPort) (net.Conn, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	bound, err := n.bind(router.ProtocolUDP, destination)
	if err != nil {
		return nil, err
	}
	connection, err := gonet.DialUDP(n.stack, &bound.local, &bound.remote, bound.protocol)
	if err != nil {
		n.unbind(bound)
		return nil, fmt.Errorf("dial a datagram inside the tunnel: %w", err)
	}
	n.dialled.Add(1)
	return &datagramConnection{Conn: connection, flow: bound.flow, owner: n}, nil
}

// binding is the two ends of a flow this stack is about to dial.
type binding struct {
	flow     router.Flow
	local    tcpip.FullAddress
	remote   tcpip.FullAddress
	protocol tcpip.NetworkProtocolNumber
}

// bind reserves the local end of a flow to [destination] and registers it, so
// that its answer is recognised before anything leaves.
func (n *Netstack) bind(transport uint8, destination netip.AddrPort) (binding, error) {
	target := destination.Addr().Unmap()
	source, known := n.addresses[target.Is6()]
	if !known {
		n.refused.Add(1)
		return binding{}, direct.ErrNoAddress
	}
	protocol := ipv4.ProtocolNumber
	if target.Is6() {
		protocol = ipv6.ProtocolNumber
	}

	port, reserved := n.reserve()
	if !reserved {
		n.refused.Add(1)
		return binding{}, errNoDialPort
	}
	flow := router.Flow{
		Protocol: transport,
		Source:   netip.AddrPortFrom(source, port),
		Target:   netip.AddrPortFrom(target, destination.Port()),
	}
	n.registry.RegisterSlow(flow)
	return binding{
		flow: flow,
		local: tcpip.FullAddress{
			NIC:  1,
			Addr: tcpip.AddrFromSlice(source.AsSlice()),
			Port: port,
		},
		remote: tcpip.FullAddress{
			NIC:  1,
			Addr: tcpip.AddrFromSlice(target.AsSlice()),
			Port: destination.Port(),
		},
		protocol: protocol,
	}, nil
}

// unbind gives back the registration of a dial that failed.
func (n *Netstack) unbind(bound binding) {
	n.refused.Add(1)
	n.forget(bound.flow)
}

// forget gives back a flow's registration and its port.
func (n *Netstack) forget(flow router.Flow) {
	n.registry.ForgetSlow(flow)
	n.mutex.Lock()
	delete(n.held, flow.Source.Port())
	n.mutex.Unlock()
}

// Report is what this stack saw, in one line with no address in it.
// The counters tell a packet never sent from one never answered, as gVisor's logging is off for the process.
func (n *Netstack) Report() string {
	statistics := n.stack.Stats()
	return fmt.Sprintf(
		"the tunnel-side stack dialled %d, refused %d; "+
			"packets: %d in, %d out, %d the tunnel would not take; "+
			"stack: %d received, %d delivered, %d sent, %d misaddressed, %d malformed, "+
			"%d unsendable, %d segments refused, %d datagrams to nobody",
		n.dialled.Load(),
		n.refused.Load(),
		n.injected.Load(),
		n.sent.Load(),
		n.dropped.Load(),
		statistics.IP.PacketsReceived.Value(),
		statistics.IP.PacketsDelivered.Value(),
		statistics.IP.PacketsSent.Value(),
		statistics.IP.InvalidDestinationAddressesReceived.Value(),
		statistics.IP.MalformedPacketsReceived.Value(),
		statistics.IP.OutgoingPacketErrors.Value(),
		statistics.TCP.InvalidSegmentsReceived.Value(),
		statistics.UDP.UnknownPortErrors.Value(),
	)
}

func (n *Netstack) Close() {
	n.cancel()
	n.endpoint.Close()
	n.stack.Close()
}

// reserve hands out the next port no live connection holds: one can outlive a
// full turn of the range, and its port cannot be bound again.
func (n *Netstack) reserve() (uint16, bool) {
	n.mutex.Lock()
	defer n.mutex.Unlock()

	for range lastDialPort - firstDialPort {
		port := n.next
		n.next++
		if n.next >= lastDialPort {
			n.next = firstDialPort
		}
		if _, busy := n.held[port]; !busy {
			n.held[port] = struct{}{}
			return port, true
		}
	}
	return 0, false
}

// tunnelConnection takes its flow out of the table when it ends. The concrete type
// is embedded, not [net.Conn], as an interface would silently drop `CloseRead` and `CloseWrite`.
type tunnelConnection struct {
	*gonet.TCPConn
	flow  router.Flow
	owner *Netstack
	once  sync.Once
}

func (c *tunnelConnection) Close() error {
	c.once.Do(func() { c.owner.forget(c.flow) })
	return c.TCPConn.Close()
}

// datagramConnection gives its flow back the same way. The interface is enough,
// as an association has no half-close.
type datagramConnection struct {
	net.Conn
	flow  router.Flow
	owner *Netstack
	once  sync.Once
}

func (c *datagramConnection) Close() error {
	c.once.Do(func() { c.owner.forget(c.flow) })
	return c.Conn.Close()
}
