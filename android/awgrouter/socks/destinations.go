package socks

import (
	"sync"
	"time"
)

const (
	// Each destination holds a socket and a 64 KiB buffer, so the cap bounds the engine process memory.
	mostDestinations = 256

	// A destination active within this long is in use and never closed to make room.
	destinationQuiet = 10 * time.Second
)

// destinations are the sockets of every association of one port.
// When all places are taken, a new destination takes the place of the one quiet the longest.
type destinations struct {
	// Zero means [mostDestinations] and [destinationQuiet].
	limit int
	quiet time.Duration

	mutex sync.Mutex
	// Places held for sockets still being dialled.
	opening int
	open    map[*farSocket]struct{}
}

// reserve holds a place for a socket about to be dialled, closing the quietest one if it has to.
// It answers false when every place is in use. A held place is then admitted or cancelled.
func (d *destinations) reserve() bool {
	d.mutex.Lock()
	limit := d.limit
	if limit == 0 {
		limit = mostDestinations
	}
	if d.opening+len(d.open) < limit {
		d.opening++
		d.mutex.Unlock()
		return true
	}
	victim := d.quietest()
	if victim == nil {
		d.mutex.Unlock()
		return false
	}
	delete(d.open, victim)
	d.opening++
	d.mutex.Unlock()
	victim.owner.forget(victim)
	return true
}

func (d *destinations) quietest() *farSocket {
	quiet := d.quiet
	if quiet == 0 {
		quiet = destinationQuiet
	}
	oldest := time.Now().Add(-quiet).UnixNano()
	var victim *farSocket
	for socket := range d.open {
		if active := socket.active.Load(); active <= oldest {
			victim, oldest = socket, active
		}
	}
	return victim
}

func (d *destinations) admit(socket *farSocket) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	d.opening--
	if d.open == nil {
		d.open = map[*farSocket]struct{}{}
	}
	d.open[socket] = struct{}{}
}

func (d *destinations) cancel() {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	d.opening--
}

func (d *destinations) leave(socket *farSocket) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	delete(d.open, socket)
}
