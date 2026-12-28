package dpiprobe

import (
	"errors"
	"fmt"
	"net/netip"
	"sync"
)

// ErrUnreached is an attempt that made no connection to its address, which
// says nothing about the strategy it carried.
var ErrUnreached = errors.New("no connection was made")

// Reach remembers over one search which addresses a connection was made to. A plain connection that reached nothing
// is the address's, and later candidates skip it. A candidate that cannot connect where one was made before has
// failed itself, as one whose unusual SYN a box drops does.
type Reach struct {
	mutex sync.Mutex
	// True once a connection was made, false where a plain one missed and none ever was.
	reached map[netip.Addr]bool
}

// Usable is [targets] without the addresses a plain connection missed.
func (r *Reach) Usable(targets []netip.Addr) []netip.Addr {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	usable := make([]netip.Addr, 0, len(targets))
	for _, target := range targets {
		if reached, known := r.reached[target]; known && !reached {
			continue
		}
		usable = append(usable, target)
	}
	return usable
}

// Judge reads one attempt at [address]: [connected] is whether a connection
// was made, [plain] whether it was made as any connection is. What it answers
// wraps [ErrUnreached] where the failure is not the candidate's.
func (r *Reach) Judge(address netip.Addr, connected, plain bool, err error) error {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	if r.reached == nil {
		r.reached = map[netip.Addr]bool{}
	}
	if connected {
		r.reached[address] = true
		return err
	}
	if err == nil || r.reached[address] {
		return err
	}
	if plain {
		r.reached[address] = false
	}
	return fmt.Errorf("%w: %w", ErrUnreached, err)
}
