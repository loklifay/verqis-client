package awgrouter

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"time"

	"verqis-awg-router/awg"
	"verqis.local/pqpsk"
)

// How long the exchange waits for the session's first handshake before giving up.
const postQuantumHandshakeWait = time.Minute

// SetPostQuantum asks this session to exchange a post-quantum preshared key
// with the peer at address:port inside the tunnel, once, after the first
// handshake. Asked again it does nothing.
func (r *Router) SetPostQuantum(address string, port int32) {
	target, err := netip.ParseAddr(address)
	if err != nil || port <= 0 || port > 65535 {
		r.log("the post-quantum exchange was given no peer to ask")
		return
	}

	r.mutex.Lock()
	tunnel, netstack, configuration := r.tunnel, r.netstack, r.configuration
	if !r.running || tunnel == nil || netstack == nil || r.postQuantumCancel != nil {
		r.mutex.Unlock()
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	r.postQuantumCancel = cancel
	r.mutex.Unlock()

	r.postQuantum.Store(int32(pqpsk.StateNegotiating))
	destination := netip.AddrPortFrom(target, uint16(port))
	go r.negotiate(ctx, tunnel, netstack, configuration, destination, time.Time{})
}

// negotiateAgain runs the exchange once more for a tunnel that went back to its
// installation keys at [returned].
func (r *Router) negotiateAgain(tunnel *awg.Tunnel, destination netip.AddrPort, returned time.Time) {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	if !r.running || r.tunnel != tunnel || r.netstack == nil {
		return
	}
	if r.postQuantumCancel != nil {
		r.postQuantumCancel()
	}
	ctx, cancel := context.WithCancel(context.Background())
	r.postQuantumCancel = cancel
	r.postQuantum.Store(int32(pqpsk.StateNegotiating))
	go r.negotiate(ctx, tunnel, r.netstack, r.configuration, destination, returned)
}

func (r *Router) negotiate(
	ctx context.Context,
	tunnel *awg.Tunnel,
	netstack *awg.Netstack,
	configuration string,
	destination netip.AddrPort,
	since time.Time,
) {
	state, err := r.exchange(ctx, tunnel, netstack, configuration, destination, since)
	if ctx.Err() != nil {
		return
	}
	r.postQuantum.Store(int32(state))
	if err != nil {
		r.log(fmt.Sprintf("the post-quantum exchange did not happen; the installation keys stay: %v", err))
		return
	}
	r.log("the session is on a post-quantum preshared key")
}

func (r *Router) exchange(
	ctx context.Context,
	tunnel *awg.Tunnel,
	netstack *awg.Netstack,
	configuration string,
	destination netip.AddrPort,
	since time.Time,
) (pqpsk.State, error) {
	installation, err := pqpsk.InstallationOf(configuration)
	if err != nil {
		return pqpsk.StateFallback, err
	}
	if err := waitForHandshake(ctx, tunnel, since, postQuantumHandshakeWait); err != nil {
		return pqpsk.StateFallback, err
	}
	dial := func(ctx context.Context) (net.Conn, error) {
		return netstack.DialTunnel(ctx, destination)
	}
	state, err := pqpsk.Negotiate(ctx, dial, tunnel, installation)
	if state == pqpsk.StateActive {
		lines := pqpsk.SwitchLines(installation.Private, installation.Server, installation.PSK)
		tunnel.ReturnOnRestart(lines, func(returned time.Time) { r.negotiateAgain(tunnel, destination, returned) })
	}
	return state, err
}

// waitForHandshake answers the first handshake no older than [since], which the
// engine tells in whole seconds.
func waitForHandshake(ctx context.Context, tunnel *awg.Tunnel, since time.Time, limit time.Duration) error {
	deadline := time.Now().Add(limit)
	for {
		if _, _, handshake := tunnel.Statistics(); handshake > 0 && handshake >= since.Unix() {
			return nil
		}
		if time.Now().After(deadline) {
			return fmt.Errorf("no handshake in %v", limit)
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(500 * time.Millisecond):
		}
	}
}

// stopPostQuantum calls off an exchange in flight.
func (r *Router) stopPostQuantum() {
	if r.postQuantumCancel != nil {
		r.postQuantumCancel()
		r.postQuantumCancel = nil
	}
	r.postQuantum.Store(int32(pqpsk.StateOff))
}
