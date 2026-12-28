package router

import (
	"errors"
	"os"
	"sync"
	"sync/atomic"

	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// ErrDeviceClosed is what every call answers once the router is down.
var ErrDeviceClosed = errors.New("the router device is closed")

// queueDepth is how many outbound packets may wait for AmneziaWG to pick them
// up. A stalled tunnel drops packets once it is full.
const queueDepth = 512

// batchSize is how many packets are handed over per call. The demultiplexer
// decides packet by packet.
const batchSize = 1

// Device is the tun device AmneziaWG runs on, fed by the demultiplexer instead
// of by a file descriptor. A tun on the descriptor owns it and `tun/netstack`
// terminates every flow, so neither keeps the tunnel branch to raw packets.
type Device struct {
	name string
	mtu  int

	events   chan tun.Event
	outbound chan []byte

	// free is the buffers that have been handed to AmneziaWG and copied out again.
	free *FreeList

	// deliver takes decrypted packets, set after construction as the demultiplexer needs the device first.
	deliver func(buffer []byte, offset int) error

	// The plaintext bytes queued for the tunnel.
	sent atomic.Uint64

	closeOnce sync.Once
	closed    chan struct{}
}

var _ tun.Device = (*Device)(nil)

func NewDevice(name string, mtu int) *Device {
	device := &Device{
		name:     name,
		mtu:      mtu,
		events:   make(chan tun.Event, 1),
		outbound: make(chan []byte, queueDepth),
		free:     NewFreeList(queueDepth, mtu),
		closed:   make(chan struct{}),
	}
	device.events <- tun.EventUp
	return device
}

// SetDeliver names where decrypted packets go. Called once, before AmneziaWG
// is brought up.
func (d *Device) SetDeliver(deliver func(buffer []byte, offset int) error) {
	d.deliver = deliver
}

// Borrow answers with a buffer of [size] bytes from the device's own list, for
// a packet that is going to be queued with [Device.Queue]. Terminating stacks
// lay a packet straight into it, which costs one copy.
func (d *Device) Borrow(size int) []byte { return d.free.Take(size) }

// Queue hands one packet to AmneziaWG, on a buffer from [Device.Borrow] that now
// belongs to the device. A full queue drops it, as the caller must not block.
func (d *Device) Queue(packet []byte) bool {
	select {
	case <-d.closed:
		d.free.Recycle(packet)
		return false
	default:
	}

	select {
	case d.outbound <- packet:
		d.sent.Add(uint64(len(packet)))
		return true
	default:
		d.free.Recycle(packet)
		return false
	}
}

// Send queues a copy of one packet, for a caller that reuses its buffer.
func (d *Device) Send(packet []byte) bool {
	owned := d.Borrow(len(packet))
	copy(owned, packet)
	return d.Queue(owned)
}

// Sent is how many bytes have been queued for the tunnel, before AmneziaWG has
// encrypted any of them. The engine's own counter includes padding and tags, so
// generated packets cannot be subtracted from it.
func (d *Device) Sent() uint64 { return d.sent.Load() }

// Read hands AmneziaWG the packets the demultiplexer routed to the tunnel. The
// packet starts at [offset], where the engine writes its own header.
func (d *Device) Read(bufs [][]byte, sizes []int, offset int) (int, error) {
	if len(bufs) == 0 {
		return 0, nil
	}
	select {
	case packet := <-d.outbound:
		if offset+len(packet) > len(bufs[0]) {
			// Larger than the MTU: dropped, as an error would take the tunnel down.
			d.free.Recycle(packet)
			return 0, nil
		}
		sizes[0] = copy(bufs[0][offset:], packet)
		d.free.Recycle(packet)
		return 1, nil
	case <-d.closed:
		return 0, os.ErrClosed
	}
}

// Write takes decrypted packets back from AmneziaWG.
func (d *Device) Write(bufs [][]byte, offset int) (int, error) {
	if d.deliver == nil {
		return len(bufs), nil
	}
	written := 0
	for _, buffer := range bufs {
		if offset > len(buffer) {
			continue
		}
		if err := d.deliver(buffer, offset); err != nil {
			return written, err
		}
		written++
	}
	return written, nil
}

func (d *Device) MTU() (int, error) { return d.mtu, nil }

func (d *Device) Name() (string, error) { return d.name, nil }

func (d *Device) Events() <-chan tun.Event { return d.events }

func (d *Device) BatchSize() int { return batchSize }

// File is nil, as there is no descriptor behind this device.
func (d *Device) File() *os.File { return nil }

func (d *Device) Close() error {
	d.closeOnce.Do(func() {
		close(d.closed)
		close(d.events)
	})
	return nil
}
