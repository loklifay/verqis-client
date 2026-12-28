package direct

import (
	"context"
	"net"
	"net/netip"
	"testing"
	"time"

	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/stack"

	"verqis-awg-router/router"
)

const (
	drainHeadroom = 16
	drainMTU      = 1400
)

// answered puts one packet into the outbound side of an endpoint, the way the
// stack does when it answers the application.
func answered(t *testing.T, endpoint *channel.Endpoint, payload []byte) {
	t.Helper()
	packet := stack.NewPacketBuffer(stack.PacketBufferOptions{
		Payload: buffer.MakeWithData(payload),
	})
	defer packet.DecRef()

	var list stack.PacketBufferList
	list.PushBack(packet)
	if _, err := endpoint.WritePackets(list); err != nil {
		t.Fatalf("the packet would not queue: %v", err)
	}
}

// marked is an IPv4 packet of [size] bytes filled with [mark], so that one
// packet can be told from the next inside a buffer they share.
func marked(size int, mark byte) []byte {
	packet := make([]byte, size)
	for index := range packet {
		packet[index] = mark
	}
	packet[0] = 4 << 4
	return packet
}

// draining starts the loop and answers with the endpoint to queue packets on
// and a channel that carries what each call was handed.
func draining(t *testing.T, mtu int) (*channel.Endpoint, chan []byte) {
	t.Helper()
	endpoint := channel.New(8, uint32(mtu), "")
	t.Cleanup(endpoint.Close)

	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)

	handed := make(chan []byte, 4)
	go drain(ctx, endpoint, drainHeadroom, mtu, func(carried []byte, offset int) {
		if offset != drainHeadroom {
			t.Errorf("the packet was laid at %d instead of %d", offset, drainHeadroom)
		}
		handed <- carried
	})
	return endpoint, handed
}

func waitForOne(t *testing.T, handed chan []byte) []byte {
	t.Helper()
	select {
	case carried := <-handed:
		return carried
	case <-time.After(2 * time.Second):
		t.Fatal("the drain handed nothing over")
		return nil
	}
}

func TestThePacketIsLaidPastTheHeadroom(t *testing.T) {
	endpoint, handed := draining(t, drainMTU)

	answered(t, endpoint, marked(64, 0x3C))
	carried := waitForOne(t, handed)

	if len(carried) != drainHeadroom+64 {
		t.Fatalf("%d bytes were handed over instead of %d", len(carried), drainHeadroom+64)
	}
	if carried[drainHeadroom] != 4<<4 {
		t.Error("the packet does not start where the headroom ends")
	}
	if carried[drainHeadroom+1] != 0x3C {
		t.Error("what was handed over is not the packet that was answered")
	}
}

// The consumer writes its own header into the headroom of the same buffer.
func TestTheHeadroomIsTheConsumersToWrite(t *testing.T) {
	endpoint, handed := draining(t, drainMTU)

	answered(t, endpoint, marked(48, 0x7E))
	carried := waitForOne(t, handed)

	for index := range carried[:drainHeadroom] {
		carried[index] = 0xFF
	}
	if carried[drainHeadroom] != 4<<4 {
		t.Error("writing the headroom reached into the packet")
	}
}

// One buffer serves the whole loop, so a slice a consumer keeps becomes the next packet.
func TestTheBufferIsReusedByTheNextPacket(t *testing.T) {
	endpoint, handed := draining(t, drainMTU)

	answered(t, endpoint, marked(64, 0x11))
	kept := waitForOne(t, handed)
	if kept[drainHeadroom+1] != 0x11 {
		t.Fatal("the first packet is not what was handed over")
	}

	answered(t, endpoint, marked(64, 0x22))
	waitForOne(t, handed)

	if kept[drainHeadroom+1] != 0x22 {
		t.Error("a buffer per packet: the drain is allocating where it should reuse")
	}
}

// The stack can answer with more than the interface MTU, so the buffer grows.
func TestAPacketWiderThanTheMTUIsStillWhole(t *testing.T) {
	endpoint, handed := draining(t, 128)

	answered(t, endpoint, marked(3000, 0x0F))
	carried := waitForOne(t, handed)

	if len(carried) != drainHeadroom+3000 {
		t.Fatalf("%d bytes were handed over instead of %d", len(carried), drainHeadroom+3000)
	}
	if carried[len(carried)-1] != 0x0F {
		t.Error("the packet was cut short")
	}
}

// syn is the first packet of a TCP flow from 10.8.1.2:51234 to [target]:443.
func syn(target [4]byte) []byte {
	packet := make([]byte, header.IPv4MinimumSize+header.TCPMinimumSize)
	source := tcpip.AddrFrom4([4]byte{10, 8, 1, 2})
	destination := tcpip.AddrFrom4(target)
	ip := header.IPv4(packet)
	ip.Encode(&header.IPv4Fields{
		TotalLength: uint16(len(packet)),
		TTL:         64,
		Protocol:    uint8(header.TCPProtocolNumber),
		SrcAddr:     source,
		DstAddr:     destination,
	})
	ip.SetChecksum(^ip.CalculateChecksum())
	segment := header.TCP(packet[header.IPv4MinimumSize:])
	segment.Encode(&header.TCPFields{
		SrcPort:    51234,
		DstPort:    443,
		SeqNum:     1,
		DataOffset: header.TCPMinimumSize,
		Flags:      header.TCPFlagSyn,
		WindowSize: 65535,
	})
	sum := header.PseudoHeaderChecksum(header.TCPProtocolNumber, source, destination, uint16(len(segment)))
	segment.SetChecksum(^segment.CalculateChecksum(sum))
	return packet
}

// The handler does not know of a refusal and would carry the flow into the tunnel.
func TestARefusedFlowIsResetBeforeAnythingIsDialled(t *testing.T) {
	tunnel := &dialingTunnel{}
	answers := make(chan []byte, 4)
	created, err := New(Config{
		MTU: drainMTU,
		Outbound: func(carried []byte, offset int) {
			answers <- append([]byte(nil), carried[offset:]...)
		},
		Decider:   refusingDecider{direction: router.DirectionTunnel},
		Tunneller: tunnel,
		Delivery:  fakeDelivery{canTunnel: true, canBypass: true},
		Refused:   func(netip.AddrPort, netip.AddrPort) bool { return true },
	})
	if err != nil {
		t.Fatal(err)
	}
	defer created.Close()

	created.Inject(syn([4]byte{198, 51, 100, 7}))

	select {
	case answer := <-answers:
		segment := header.TCP(header.IPv4(answer).Payload())
		if !segment.Flags().Contains(header.TCPFlagRst) || segment.Flags().Contains(header.TCPFlagSyn) {
			t.Errorf("the refused flow was answered with %v, want a reset", segment.Flags())
		}
	case <-time.After(2 * time.Second):
		t.Fatal("the refused flow was not answered")
	}
	time.Sleep(100 * time.Millisecond)
	if dialled := tunnel.dialled.Load(); dialled != 0 {
		t.Errorf("the refused flow was dialled %d times", dialled)
	}
}

type lastingTelegram struct {
	servingTelegram
	serving, ended chan struct{}
}

func (l *lastingTelegram) Serve(ctx context.Context, _ int, _ netip.AddrPort, _ net.Conn) (int64, int64, []byte) {
	close(l.serving)
	<-ctx.Done()
	close(l.ended)
	return 0, 0, nil
}

func TestATelegramFlowEndsWithTheStack(t *testing.T) {
	relay := &lastingTelegram{serving: make(chan struct{}), ended: make(chan struct{})}
	created, err := New(Config{
		MTU:      drainMTU,
		Outbound: func([]byte, int) {},
		Decider:  refusingDecider{direction: router.DirectionDirect},
		Delivery: fakeDelivery{canBypass: true},
		Telegram: relay,
	})
	if err != nil {
		t.Fatal(err)
	}
	application, terminating := net.Pipe()
	defer application.Close()
	go created.Handler().serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
		LocalAddress: tcpip.AddrFrom4([4]byte{149, 154, 167, 51}), LocalPort: 443,
	}})
	<-relay.serving

	created.Close()

	select {
	case <-relay.ended:
	case <-time.After(2 * time.Second):
		t.Error("the relay outlived the stack")
	}
}
