package ephemeral

import (
	"errors"
	"log"
	"net"
	"net/netip"
	"time"

	"verqis.local/pqpsk"
)

const (
	// A client that has not finished within this is gone, the ephemeral peer it left runs out on its own.
	exchangeTimeout = pendingTimeout + 5*time.Second

	// At most this many exchanges run at once, as anyone inside the tunnel can connect and nobody needs more than one.
	concurrentExchanges = 16

	reconcileInterval = time.Second
	pendingInterval   = 250 * time.Millisecond
)

// Keep reconciles until stop is closed, looking more often while a peer waits
// for its first handshake.
func (r *Registry) Keep(stop <-chan struct{}) {
	for {
		if err := r.Reconcile(); err != nil {
			log.Printf("reconciliation: %v", err)
		}
		interval := reconcileInterval
		if r.Pending() {
			interval = pendingInterval
		}
		select {
		case <-stop:
			return
		case <-time.After(interval):
		}
	}
}

// Serve answers exchanges until the listener is closed.
func Serve(listener net.Listener, registry *Registry) error {
	slots := make(chan struct{}, concurrentExchanges)
	for {
		connection, err := listener.Accept()
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return nil
			}
			return err
		}
		select {
		case slots <- struct{}{}:
			go func() {
				defer func() { <-slots }()
				exchange(connection, registry)
			}()
		default:
			connection.Close()
		}
	}
}

// exchange serves one client. It never logs a key or an address.
func exchange(connection net.Conn, registry *Registry) {
	defer connection.Close()
	if err := connection.SetDeadline(time.Now().Add(exchangeTimeout)); err != nil {
		return
	}
	remote, err := netip.ParseAddrPort(connection.RemoteAddr().String())
	if err != nil {
		return
	}
	owner, err := registry.Owner(remote.Addr())
	if err != nil {
		_ = pqpsk.Refuse(connection, pqpsk.RefusedUnknown)
		return
	}
	offered, err := pqpsk.Answer(connection, owner.PresharedKey)
	if err != nil {
		return
	}
	entry, err := registry.Begin(owner, offered)
	if err != nil {
		log.Printf("an ephemeral peer was not added: %v", err)
		_ = pqpsk.Refuse(connection, pqpsk.RefusedUnknown)
		return
	}
	if err := pqpsk.AwaitConfirm(connection); err != nil {
		return
	}
	if !registry.Await(entry, pendingTimeout) {
		_ = pqpsk.Refuse(connection, pqpsk.RefusedExpired)
		return
	}
	_ = pqpsk.Confirmed(connection)
}
