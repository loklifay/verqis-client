// Package dials closes what xray-core's Instance.Close leaves running: it stops
// the listeners only, and every accepted connection keeps relaying through the
// one its outbound dialed. Shared by the desktop service and the Android wrapper.
package dials

import (
	"context"
	"net"
	"sync"
	"syscall"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/transport/internet"
)

// sweepAt is how many connections an instance holds before the closed ones are
// let go, it doubles with what stays open.
const sweepAt = 1024

type ledger struct {
	open    map[net.Conn]struct{}
	sweepAt int
}

var (
	install sync.Once
	mutex   sync.Mutex
	held    = map[*core.Instance]*ledger{}
)

// Install routes the core's dials through the ledger. It goes after every
// dialer controller is registered: the core refuses one under a replaced
// dialer, though ours still runs them.
func Install() {
	install.Do(func() { internet.UseAlternativeSystemDialer(&dialer{}) })
}

// CloseStopped closes every connection dialed by an instance that no longer
// runs, which ends the relays it left. A running one, a probe's among them,
// keeps its own.
func CloseStopped() {
	mutex.Lock()
	var stopped []*ledger
	for instance, ledger := range held {
		if !instance.IsRunning() {
			stopped = append(stopped, ledger)
			delete(held, instance)
		}
	}
	mutex.Unlock()
	for _, ledger := range stopped {
		for connection := range ledger.open {
			_ = connection.Close()
		}
	}
}

// dialer keeps the default dialer and its controllers. The connection itself
// is not wrapped, since Vision splices only a bare *net.TCPConn.
type dialer struct {
	internet.DefaultSystemDialer
}

func (d *dialer) Dial(ctx context.Context, source xnet.Address, destination xnet.Destination, options *internet.SocketConfig) (net.Conn, error) {
	connection, err := d.DefaultSystemDialer.Dial(ctx, source, destination, options)
	if err != nil {
		return nil, err
	}
	if instance := core.FromContext(ctx); instance != nil {
		hold(instance, connection)
		// A dial that outlived its instance's stop is closed now, not at the next.
		if !instance.IsRunning() {
			CloseStopped()
		}
	}
	return connection, nil
}

func hold(instance *core.Instance, connection net.Conn) {
	mutex.Lock()
	defer mutex.Unlock()
	entry := held[instance]
	if entry == nil {
		entry = &ledger{open: map[net.Conn]struct{}{}, sweepAt: sweepAt}
		held[instance] = entry
	}
	entry.open[connection] = struct{}{}
	if len(entry.open) < entry.sweepAt {
		return
	}
	for open := range entry.open {
		if closed(open) {
			delete(entry.open, open)
		}
	}
	entry.sweepAt = max(sweepAt, 2*len(entry.open))
}

// closed reads a closed descriptor as one Control refuses. A connection it
// cannot ask stays held.
func closed(connection net.Conn) bool {
	var socket any = connection
	if wrapper, ok := connection.(*xnet.PacketConnWrapper); ok {
		socket = wrapper.PacketConn
	}
	descriptor, ok := socket.(syscall.Conn)
	if !ok {
		return false
	}
	raw, err := descriptor.SyscallConn()
	if err != nil {
		return true
	}
	return raw.Control(func(uintptr) {}) != nil
}
