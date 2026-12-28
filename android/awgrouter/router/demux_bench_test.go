package router

import (
	"testing"
	"time"
)

// What the demultiplexer costs on a flow that is already decided, to be read
// against [BenchmarkStraightToTheDevice]. The ratio carries over to a phone, the
// absolute numbers do not.
func BenchmarkAnEstablishedFlow(b *testing.B) {
	demux, drain := benchDemux(b)
	packet := tcp("10.8.0.2", "93.184.216.34", 44444, 443, make([]byte, 1240))
	buffer := make([]byte, Offset+len(packet))
	copy(buffer[Offset:], packet)

	// The first packet decides, the rest is the steady state.
	demux.route(buffer, len(packet))
	drain()

	b.SetBytes(int64(len(packet)))
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		demux.route(buffer, len(packet))
		drain()
	}
}

func BenchmarkStraightToTheDevice(b *testing.B) {
	demux, drain := benchDemux(b)
	packet := tcp("10.8.0.2", "93.184.216.34", 44444, 443, make([]byte, 1240))
	buffer := make([]byte, Offset+len(packet))
	copy(buffer[Offset:], packet)

	b.SetBytes(int64(len(packet)))
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		demux.forward(DirectionTunnel, buffer, len(packet))
		drain()
	}
}

// benchDemux is the demultiplexer with an empty policy and a drain that reads
// one packet, which also returns the buffer to the free list.
func benchDemux(b *testing.B) (*Demux, func()) {
	b.Helper()

	tunnel := NewDevice("awg0", 1280)
	demux := NewDemux(
		newFakeDescriptor(),
		tunnel,
		&recordingSink{},
		&recordingSink{},
		NewConntrack(4096, time.Minute, 30*time.Minute),
		&scriptedDecider{fallback: DirectionTunnel},
		nil,
		nil,
		nil,
	)
	b.Cleanup(func() {
		demux.Close()
		tunnel.Close()
	})

	buffers := [][]byte{make([]byte, Offset+1280+Offset)}
	sizes := make([]int, 1)
	return demux, func() {
		if _, err := tunnel.Read(buffers, sizes, Offset); err != nil {
			b.Fatalf("the device stopped answering: %v", err)
		}
	}
}
