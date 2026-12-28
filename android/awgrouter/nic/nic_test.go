package nic

import (
	"context"
	"sync"
	"testing"
	"time"

	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
)

// delivered is the stack as the endpoint sees it: what was injected, in order, kept as bytes.
type delivered struct {
	mutex     sync.Mutex
	protocols []tcpip.NetworkProtocolNumber
	payloads  [][]byte
}

func (d *delivered) DeliverNetworkPacket(
	protocol tcpip.NetworkProtocolNumber,
	packet *stack.PacketBuffer,
) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	d.protocols = append(d.protocols, protocol)
	d.payloads = append(d.payloads, packet.ToView().AsSlice())
}

func (d *delivered) DeliverLinkPacket(tcpip.NetworkProtocolNumber, *stack.PacketBuffer) {}

func (d *delivered) count() int {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	return len(d.payloads)
}

func attached(t *testing.T, mtu int) (*channel.Endpoint, *delivered) {
	t.Helper()
	endpoint := channel.New(8, uint32(mtu), "")
	t.Cleanup(endpoint.Close)
	stub := &delivered{}
	endpoint.Attach(stub)
	return endpoint, stub
}

// datagram is an IPv4 or IPv6 packet of [size] bytes of the byte [mark], so a copy differs from an alias.
func datagram(version int, size int, mark byte) []byte {
	packet := make([]byte, size)
	for index := range packet {
		packet[index] = mark
	}
	packet[0] = byte(version) << 4
	return packet
}

func TestOnlyTheTwoFamiliesAreInjected(t *testing.T) {
	endpoint, stub := attached(t, 1400)

	if !Inject(endpoint, datagram(4, 64, 0x11)) {
		t.Fatal("an IPv4 packet was refused")
	}
	if !Inject(endpoint, datagram(6, 64, 0x22)) {
		t.Fatal("an IPv6 packet was refused")
	}
	if Inject(endpoint, datagram(5, 64, 0x33)) {
		t.Error("a packet of no known family was taken")
	}
	if Inject(endpoint, nil) {
		t.Error("an empty packet was taken")
	}

	if stub.count() != 2 {
		t.Fatalf("%d packets reached the stack instead of two", stub.count())
	}
	if stub.protocols[0] != header.IPv4ProtocolNumber {
		t.Error("an IPv4 packet was delivered under another protocol")
	}
	if stub.protocols[1] != header.IPv6ProtocolNumber {
		t.Error("an IPv6 packet was delivered under another protocol")
	}
}

// The demultiplexer reuses the caller's buffer for the next packet, so an injected packet must not reference it.
func TestTheInjectedPacketDoesNotFollowTheCallersBuffer(t *testing.T) {
	endpoint, stub := attached(t, 1400)

	reused := datagram(4, 128, 0x5A)
	if !Inject(endpoint, reused) {
		t.Fatal("the packet was refused")
	}
	copy(reused, datagram(4, 128, 0xA5))

	if stub.count() != 1 {
		t.Fatalf("%d packets reached the stack instead of one", stub.count())
	}
	for index, value := range stub.payloads[0][1:] {
		if value != 0x5A {
			t.Fatalf(
				"byte %d of the injected packet became %#x: the caller's buffer was aliased",
				index+1, value,
			)
		}
	}
}

// queued puts one packet into the outbound side of the endpoint. [reserved] is the headroom [Lay] steps over.
func queued(t *testing.T, endpoint *channel.Endpoint, reserved int, pushed int, payload []byte) {
	t.Helper()
	packet := stack.NewPacketBuffer(stack.PacketBufferOptions{
		ReserveHeaderBytes: reserved,
		Payload:            buffer.MakeWithData(payload),
	})
	defer packet.DecRef()

	pushedHeader := packet.NetworkHeader().Push(pushed)
	for index := range pushedHeader {
		pushedHeader[index] = byte(0xE0 + index)
	}

	var list stack.PacketBufferList
	list.PushBack(packet)
	if _, err := endpoint.WritePackets(list); err != nil {
		t.Fatalf("the packet would not queue: %v", err)
	}
}

func TestLayWritesThePacketWithoutTheReservedHeadroom(t *testing.T) {
	endpoint, _ := attached(t, 1400)

	queued(t, endpoint, 8, 4, datagram(4, 64, 0x3C))

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	handed := make(chan []byte, 1)
	go Drain(ctx, endpoint, func(packet *stack.PacketBuffer) {
		laid := make([]byte, packet.Size())
		Lay(laid, packet)
		handed <- laid
	})

	var laid []byte
	select {
	case laid = <-handed:
	case <-time.After(2 * time.Second):
		t.Fatal("the drain handed nothing over")
	}

	if len(laid) != 4+64 {
		t.Fatalf("%d bytes were laid instead of %d", len(laid), 4+64)
	}
	if laid[0] != 0xE0 {
		t.Error("the header the stack pushed is not the start of the packet")
	}
	if laid[4] != 4<<4 {
		t.Error("the payload does not follow the pushed header")
	}
}

// The release is not observable directly, as the endpoint queues a clone that drops the `OnRelease` hook.
// It is counted instead: leaving the release out takes it from one allocation per packet to five.
func TestTheDrainCostsNoAllocationPerPacket(t *testing.T) {
	endpoint, _ := attached(t, 1400)

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	carried := make([]byte, 1400)
	handed := make(chan struct{})
	go Drain(ctx, endpoint, func(packet *stack.PacketBuffer) {
		Lay(carried[:packet.Size()], packet)
		handed <- struct{}{}
	})

	payload := datagram(4, 1400, 0x42)
	allocations := testing.AllocsPerRun(200, func() {
		packet := stack.NewPacketBuffer(stack.PacketBufferOptions{
			Payload: buffer.MakeWithData(payload),
		})
		var list stack.PacketBufferList
		list.PushBack(packet)
		if _, err := endpoint.WritePackets(list); err != nil {
			t.Fatalf("the packet would not queue: %v", err)
		}
		packet.DecRef()
		<-handed
	})

	// Queueing the packet costs one, so three or more is the drain holding on to its packets.
	if allocations > 2 {
		t.Errorf(
			"a packet cost %.1f allocations; the drain is not giving them back",
			allocations,
		)
	}
}

func TestTheDrainEndsWithItsContext(t *testing.T) {
	endpoint, _ := attached(t, 1400)

	ctx, cancel := context.WithCancel(context.Background())
	ended := make(chan struct{})
	go func() {
		defer close(ended)
		Drain(ctx, endpoint, func(*stack.PacketBuffer) {})
	}()

	cancel()
	select {
	case <-ended:
	case <-time.After(2 * time.Second):
		t.Fatal("the drain outlived its context")
	}
}

// A packet in either direction costs no allocation, as -benchmem shows.
func BenchmarkInject(b *testing.B) {
	endpoint := channel.New(8, 1400, "")
	defer endpoint.Close()
	endpoint.Attach(&counting{})

	packet := datagram(4, 1400, 0x42)
	for b.Loop() {
		Inject(endpoint, packet)
	}
}

func BenchmarkDrain(b *testing.B) {
	endpoint := channel.New(1, 1400, "")
	defer endpoint.Close()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	carried := make([]byte, 1400)
	handed := make(chan struct{})
	go Drain(ctx, endpoint, func(packet *stack.PacketBuffer) {
		Lay(carried[:packet.Size()], packet)
		handed <- struct{}{}
	})

	payload := datagram(4, 1400, 0x42)
	for b.Loop() {
		packet := stack.NewPacketBuffer(stack.PacketBufferOptions{
			Payload: buffer.MakeWithData(payload),
		})
		var list stack.PacketBufferList
		list.PushBack(packet)
		if _, err := endpoint.WritePackets(list); err != nil {
			b.Fatalf("the packet would not queue: %v", err)
		}
		packet.DecRef()
		<-handed
	}
}

// counting is the stack for the benchmarks: it releases what it is given and keeps nothing.
type counting struct{}

func (counting) DeliverNetworkPacket(tcpip.NetworkProtocolNumber, *stack.PacketBuffer) {}

func (counting) DeliverLinkPacket(tcpip.NetworkProtocolNumber, *stack.PacketBuffer) {}
