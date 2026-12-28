package wghop

import (
	"os"
	"sync"
	"sync/atomic"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// injectedPackets is how many packets wait for a server's engine. A stalled
// one drops them, as the session's interface must not block on it.
const injectedPackets = 512

// Fork is the interface of a session that takes out, before the session's own
// engine, what leaves from a server of the chain itself. With no such server
// it is the interface alone.
type Fork struct {
	tun.Device
	ways     atomic.Pointer[[]*Outer]
	diverted atomic.Uint64
}

func NewFork(session tun.Device) *Fork { return &Fork{Device: session} }

// Follow takes the servers of the chain the session goes through now, the first
// to be reached first: an address two of them keep leaves from the first.
func (f *Fork) Follow(servers []*Outer) {
	var ways []*Outer
	for _, server := range servers {
		if server.way != nil {
			server.way.session.Store(f)
			ways = append(ways, server)
		}
	}
	f.ways.Store(&ways)
}

// Diverted is how many bytes of the session went out from a server before the last.
func (f *Fork) Diverted() uint64 { return f.diverted.Load() }

// Read answers the session's packets, one taken elsewhere with a size of zero,
// which the engine skips.
func (f *Fork) Read(bufs [][]byte, sizes []int, offset int) (int, error) {
	count, err := f.Device.Read(bufs, sizes, offset)
	ways := f.ways.Load()
	if ways == nil || len(*ways) == 0 {
		return count, err
	}
	now := time.Now()
	for index := range count {
		packet := bufs[index][offset : offset+sizes[index]]
		destination, ok := destinationOf(packet)
		if !ok {
			continue
		}
		for _, server := range *ways {
			if !server.stay.Holds(destination) {
				continue
			}
			if server.way.translator.leave(packet, now) {
				f.diverted.Add(uint64(len(packet)))
				server.way.inject(packet)
				sizes[index] = 0
			}
			break
		}
	}
	return count, err
}

// way is the interface of a server some addresses leave from: what its own
// stack sends, and beside it the packets of the session.
type way struct {
	tun.Device
	translator *translator
	session    atomic.Pointer[Fork]

	injected chan []byte
	own      chan []byte
	buffers  sync.Pool

	once   sync.Once
	closed chan struct{}
}

func newWay(stack tun.Device, translator *translator, mtu int) *way {
	w := &way{
		Device:     stack,
		translator: translator,
		injected:   make(chan []byte, injectedPackets),
		own:        make(chan []byte),
		closed:     make(chan struct{}),
	}
	w.buffers.New = func() any { return make([]byte, mtu) }
	go w.pump()
	return w
}

// pump reads the stack on a goroutine of its own, since its read waits on
// nothing else.
func (w *way) pump() {
	sizes := []int{0}
	for {
		buffer := w.buffers.Get().([]byte)
		count, err := w.Device.Read([][]byte{buffer[:cap(buffer)]}, sizes, 0)
		if err != nil {
			w.end()
			return
		}
		if count == 0 {
			continue
		}
		select {
		case w.own <- buffer[:sizes[0]]:
		case <-w.closed:
			return
		}
	}
}

func (w *way) inject(packet []byte) {
	buffer := w.buffers.Get().([]byte)
	if len(packet) > cap(buffer) {
		return
	}
	buffer = buffer[:copy(buffer[:cap(buffer)], packet)]
	select {
	case w.injected <- buffer:
	default:
		w.buffers.Put(buffer[:cap(buffer)])
	}
}

func (w *way) Read(bufs [][]byte, sizes []int, offset int) (int, error) {
	var packet []byte
	select {
	case packet = <-w.own:
	case packet = <-w.injected:
	case <-w.closed:
		return 0, os.ErrClosed
	}
	sizes[0] = copy(bufs[0][offset:], packet)
	w.buffers.Put(packet[:cap(packet)])
	return 1, nil
}

// Write gives the session its answers and the rest to the server's own stack.
func (w *way) Write(bufs [][]byte, offset int) (int, error) {
	session := w.session.Load()
	if session == nil {
		return w.Device.Write(bufs, offset)
	}
	now := time.Now()
	var own, answers [][]byte
	for _, buffer := range bufs {
		if len(buffer) > offset && w.translator.arrive(buffer[offset:], now) {
			answers = append(answers, buffer)
		} else {
			own = append(own, buffer)
		}
	}
	if len(answers) > 0 {
		if _, err := session.Device.Write(answers, offset); err != nil {
			// The session's interface closing is no failure of this server.
			answers = nil
		}
	}
	if len(own) == 0 {
		return len(bufs), nil
	}
	if _, err := w.Device.Write(own, offset); err != nil {
		return 0, err
	}
	return len(bufs), nil
}

func (w *way) end() { w.once.Do(func() { close(w.closed) }) }

func (w *way) Close() error {
	w.end()
	return w.Device.Close()
}
