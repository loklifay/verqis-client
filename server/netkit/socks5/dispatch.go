package socks5

import (
	"bytes"
	"context"
	"net/netip"
	"sync"
)

const (
	// PreparingMost is how many new destinations one association makes ready
	// at once. A datagram to yet another one is dropped.
	PreparingMost = 8

	// QueuedMost is how many datagrams wait for one destination being made
	// ready, later ones are dropped.
	QueuedMost = 32
)

// Readiness is what [Dispatcher] learns of a destination without waiting.
type Readiness int

const (
	// Unknown needs [Dispatcher.Prepare] before a datagram can go.
	Unknown Readiness = iota
	Ready
	// Refused drops the datagram: blocked, or a lookup that failed a moment ago.
	Refused
)

// Grouping is which datagrams wait for each other. It follows what [Known] answers by.
type Grouping int

const (
	ByName Grouping = iota
	ByNameAndPort
)

// Dispatcher delivers the datagrams of one association, so that a destination still
// being prepared holds up its own datagrams alone. Datagrams to one destination keep
// their order. [Forward] is called by one reader only.
type Dispatcher[H any] struct {
	ctx      context.Context
	grouping Grouping

	// Known answers at once, with no I/O.
	known func(where Target) (H, Readiness)
	// Prepare may block, it ends when ctx does.
	prepare func(ctx context.Context, where Target) (H, error)
	// Send is never called twice at once, so a side keeps one writer.
	send func(handle H, where Target, body []byte)

	sending sync.Mutex

	mutex     sync.Mutex
	pending   map[pendingKey]*pending
	preparing int
}

// NewDispatcher dispatches until ctx ends, a datagram waiting then is dropped.
func NewDispatcher[H any](
	ctx context.Context,
	grouping Grouping,
	known func(where Target) (H, Readiness),
	prepare func(ctx context.Context, where Target) (H, error),
	send func(handle H, where Target, body []byte),
) *Dispatcher[H] {
	return &Dispatcher[H]{
		ctx: ctx, grouping: grouping,
		known: known, prepare: prepare, send: send,
		pending: map[pendingKey]*pending{},
	}
}

// pendingKey is a name, with its port where the grouping is by port too, or an address and port.
type pendingKey struct {
	name    string
	address netip.AddrPort
}

func (d *Dispatcher[H]) keyOf(where Target) pendingKey {
	if where.Named() && d.grouping == ByName {
		return pendingKey{name: where.Name}
	}
	return pendingKey{name: where.Name, address: netip.AddrPortFrom(where.Address, where.Port)}
}

type queued struct {
	where Target
	body  []byte
}

type pending struct {
	queue []queued
	// held counts the queue and the batch being sent from it.
	held int
}

// Forward is a [ReadDatagrams] callback, [body] is copied only when it waits.
func (d *Dispatcher[H]) Forward(where Target, body []byte) {
	key := d.keyOf(where)
	d.mutex.Lock()
	// While a destination is being made ready, later datagrams queue behind the first, or they would overtake it.
	if waiting, open := d.pending[key]; open {
		if waiting.held < QueuedMost {
			waiting.queue = append(waiting.queue, queued{where, bytes.Clone(body)})
			waiting.held++
		}
		d.mutex.Unlock()
		return
	}
	d.mutex.Unlock()

	handle, readiness := d.known(where)
	switch readiness {
	case Ready:
		d.deliver(handle, where, body)
		return
	case Refused:
		return
	}

	d.mutex.Lock()
	defer d.mutex.Unlock()
	if d.preparing >= PreparingMost || d.ctx.Err() != nil {
		return
	}
	d.preparing++
	waiting := &pending{queue: []queued{{where, bytes.Clone(body)}}, held: 1}
	d.pending[key] = waiting
	go d.prepareFor(key, waiting)
}

func (d *Dispatcher[H]) deliver(handle H, where Target, body []byte) {
	d.sending.Lock()
	defer d.sending.Unlock()
	d.send(handle, where, body)
}

// prepareFor drains what waits for [key] until nothing does. Each datagram
// asks [known] first, so a destination prepared once serves the rest, and a
// socket that went away since is prepared again rather than written to.
func (d *Dispatcher[H]) prepareFor(key pendingKey, waiting *pending) {
	failed := map[Target]bool{}
	var batch []queued
	for {
		d.mutex.Lock()
		waiting.held -= len(batch)
		batch = waiting.queue
		waiting.queue = nil
		if len(batch) == 0 || d.ctx.Err() != nil {
			delete(d.pending, key)
			d.preparing--
			d.mutex.Unlock()
			return
		}
		d.mutex.Unlock()

		for _, item := range batch {
			if failed[item.where] || d.ctx.Err() != nil {
				continue
			}
			handle, readiness := d.known(item.where)
			switch readiness {
			case Refused:
				continue
			case Unknown:
				var err error
				if handle, err = d.prepare(d.ctx, item.where); err != nil {
					failed[item.where] = true
					continue
				}
			}
			d.deliver(handle, item.where, item.body)
		}
	}
}
