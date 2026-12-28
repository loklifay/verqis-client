// Package censortest stands in for a box on the path that lets a connection
// open and stops carrying it past a number of bytes, for the tests of the probe
// and of the bypass.
package censortest

import (
	"context"
	"net"
	"sync"
	"sync/atomic"
	"testing"
)

// Counting answers an address that relays to [upstream] until [budget] bytes have passed
// in both directions together, then holds the connection silent to the end of [t].
func Counting(t *testing.T, upstream string, budget int64) string {
	t.Helper()
	return relaying(t, upstream, func() (up, down func(int64) bool) {
		var passed atomic.Int64
		within := func(count int64) bool { return passed.Add(count) <= budget }
		return within, within
	})
}

// Freezing is [Counting] for a box that counts only what comes back, and lets
// through the piece that crosses [budget].
func Freezing(t *testing.T, upstream string, budget int64) string {
	t.Helper()
	return relaying(t, upstream, func() (up, down func(int64) bool) {
		var passed atomic.Int64
		return func(int64) bool { return true },
			func(count int64) bool { return passed.Add(count)-count < budget }
	})
}

// relaying asks [budgets] for the two directions of each connection whether to
// forward a piece of the given size.
func relaying(t *testing.T, upstream string, budgets func() (up, down func(int64) bool)) string {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("no listener: %v", err)
	}
	// Done before the cleanup below waits for the connections.
	ctx := t.Context()
	var running sync.WaitGroup
	t.Cleanup(func() {
		listener.Close()
		running.Wait()
	})
	running.Go(func() {
		for {
			inbound, err := listener.Accept()
			if err != nil {
				return
			}
			running.Go(func() {
				up, down := budgets()
				carry(ctx, inbound, upstream, up, down)
			})
		}
	})
	return listener.Addr().String()
}

func carry(ctx context.Context, inbound net.Conn, upstream string, up, down func(int64) bool) {
	defer inbound.Close()
	var dialer net.Dialer
	outbound, err := dialer.DialContext(ctx, "tcp", upstream)
	if err != nil {
		return
	}
	defer outbound.Close()
	// Ends the reads and writes nothing more comes of.
	defer context.AfterFunc(ctx, func() {
		_ = inbound.Close()
		_ = outbound.Close()
	})()

	relay := func(to, from net.Conn, allowed func(int64) bool) {
		buffer := make([]byte, 1024)
		for {
			count, err := from.Read(buffer)
			if count > 0 {
				if !allowed(int64(count)) {
					<-ctx.Done()
					return
				}
				if _, err := to.Write(buffer[:count]); err != nil {
					return
				}
			}
			if err != nil {
				return
			}
		}
	}
	var sending sync.WaitGroup
	sending.Go(func() { relay(outbound, inbound, up) })
	relay(inbound, outbound, down)
	_ = inbound.Close()
	_ = outbound.Close()
	sending.Wait()
}
