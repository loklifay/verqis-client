package direct

import (
	"net/netip"

	"github.com/amnezia-vpn/amnezia-tun2socks/v2/core/adapter"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/waiter"

	"verqis-awg-router/router"
)

// The window and the attempt limit `core` uses, zero window picks the stack's own buffer.
const (
	forwarderWindow   = 0
	forwarderAttempts = 2 << 10

	keepaliveIdle     = 60 * 1000 * 1000 * 1000
	keepaliveInterval = 30 * 1000 * 1000 * 1000
	keepaliveCount    = 9
)

// replaceTCPHandler installs a forwarder in place of the one `core` sets up.
// `core` completes the handshake first, so a flow with nowhere to go looks
// connected. Deciding before [tcp.ForwarderRequest.CreateEndpoint] allows a reset.
func replaceTCPHandler(
	created *stack.Stack,
	handler adapter.TransportHandler,
	delivery router.Delivery,
	resolver Resolver,
	refused func(source, target netip.AddrPort) bool,
) {
	forwarder := tcp.NewForwarder(
		created,
		forwarderWindow,
		forwarderAttempts,
		func(request *tcp.ForwarderRequest) {
			id := request.ID()
			if refused != nil {
				source, sourceOK := netip.AddrFromSlice(id.RemoteAddress.AsSlice())
				target, targetOK := netip.AddrFromSlice(id.LocalAddress.AsSlice())
				if sourceOK && targetOK && refused(
					netip.AddrPortFrom(source.Unmap(), id.RemotePort),
					netip.AddrPortFrom(target.Unmap(), id.LocalPort),
				) {
					request.Complete(true)
					return
				}
			}
			if target, ok := netip.AddrFromSlice(id.LocalAddress.AsSlice()); ok {
				// Our own resolver answers on this device, whatever the network reaches.
				own := resolver != nil && resolver.Owns(target.Unmap())
				if !own && !router.Deliverable(delivery, target.Unmap()) {
					request.Complete(true)
					return
				}
			}

			var queue waiter.Queue
			endpoint, err := request.CreateEndpoint(&queue)
			if err != nil {
				request.Complete(true)
				return
			}
			defer request.Complete(false)

			applySocketOptions(created, endpoint)
			handler.HandleTCP(&terminatedConn{
				TCPConn: gonet.NewTCPConn(&queue, endpoint),
				id:      id,
			})
		},
	)
	created.SetTransportProtocolHandler(tcp.ProtocolNumber, forwarder.HandlePacket)
}

func applySocketOptions(created *stack.Stack, endpoint tcpip.Endpoint) {
	endpoint.SocketOptions().SetKeepAlive(true)

	idle := tcpip.KeepaliveIdleOption(keepaliveIdle)
	_ = endpoint.SetSockOpt(&idle)
	interval := tcpip.KeepaliveIntervalOption(keepaliveInterval)
	_ = endpoint.SetSockOpt(&interval)
	_ = endpoint.SetSockOptInt(tcpip.KeepaliveCountOption, keepaliveCount)

	var send tcpip.TCPSendBufferSizeRangeOption
	if err := created.TransportProtocolOption(header.TCPProtocolNumber, &send); err == nil {
		endpoint.SocketOptions().SetSendBufferSize(int64(send.Default), false)
	}
	var receive tcpip.TCPReceiveBufferSizeRangeOption
	if err := created.TransportProtocolOption(header.TCPProtocolNumber, &receive); err == nil {
		endpoint.SocketOptions().SetReceiveBufferSize(int64(receive.Default), false)
	}
}

// terminatedConn is `core`'s tcpConn, which is unexported there: a connection
// that also says which endpoint it belongs to.
type terminatedConn struct {
	*gonet.TCPConn
	id stack.TransportEndpointID
}

func (c *terminatedConn) ID() stack.TransportEndpointID { return c.id }
