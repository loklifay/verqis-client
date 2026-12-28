// Package race connects to the first of several addresses that takes a
// connection, the way a dialer does with the addresses of a name, for a caller that
// has to dial the very address it decided on, as handing the name to a dialer would resolve it again.
package race

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"time"
)

// AttemptDelay is how long one address is waited for before the next is tried
// beside it (RFC 8305): a dead first address must not cost the whole open.
const AttemptDelay = 300 * time.Millisecond

// Dial dials [addresses] in order with the families taken in turn, each
// [AttemptDelay] after the one before or at once when every earlier one failed,
// and keeps the first that connects. What connects after it is closed.
func Dial(ctx context.Context, addresses []netip.Addr, dial func(context.Context, netip.Addr) (net.Conn, error)) (net.Conn, error) {
	if len(addresses) == 0 {
		return nil, errors.New("race: no address to dial")
	}
	if len(addresses) == 1 {
		return dial(ctx, addresses[0])
	}
	addresses = Interleaved(addresses)
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()

	type attempt struct {
		connection net.Conn
		err        error
	}
	attempts := make(chan attempt, len(addresses))
	next := time.NewTimer(0)
	defer next.Stop()
	started, answered := 0, 0
	var failures []error
	abandon := func() {
		left := started - answered
		go func() {
			for range left {
				if late := <-attempts; late.connection != nil {
					_ = late.connection.Close()
				}
			}
		}()
	}
	for {
		select {
		case <-next.C:
			address := addresses[started]
			started++
			go func() {
				connection, err := dial(ctx, address)
				attempts <- attempt{connection, err}
			}()
			if started < len(addresses) {
				next.Reset(AttemptDelay)
			}
		case got := <-attempts:
			answered++
			if got.err == nil {
				abandon()
				return got.connection, nil
			}
			failures = append(failures, got.err)
			if answered < started {
				continue
			}
			if started == len(addresses) {
				return nil, errors.Join(failures...)
			}
			next.Reset(0)
		case <-ctx.Done():
			abandon()
			return nil, errors.Join(append(failures, ctx.Err())...)
		}
	}
}

// Interleaved keeps the first address first and then alternates the families,
// each in its own order (RFC 8305 §4), as a resolver hands them over grouped and a silent group would hold the other
// family back. XRay's address probes on Android order them alike, against `android/xray/src/test/resources/family_order_cases.json`.
func Interleaved(addresses []netip.Addr) []netip.Addr {
	var first, other []netip.Addr
	for _, address := range addresses {
		if address.Unmap().Is4() == addresses[0].Unmap().Is4() {
			first = append(first, address)
		} else {
			other = append(other, address)
		}
	}
	ordered := make([]netip.Addr, 0, len(addresses))
	for index := range max(len(first), len(other)) {
		if index < len(first) {
			ordered = append(ordered, first[index])
		}
		if index < len(other) {
			ordered = append(ordered, other[index])
		}
	}
	return ordered
}
