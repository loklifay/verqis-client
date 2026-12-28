package router

import (
	"testing"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip/header"
)

func TestARefusedDatagramIsToldItsPortIsClosed(t *testing.T) {
	question := make([]byte, 1200)
	for name, datagram := range map[string][]byte{
		"IPv4": udp("10.8.0.2", "203.0.113.7", 51234, 443, question),
		"IPv6": ipv6(protocolUDP, "fd00::2", "2606:4700::1111", udpSegment(51234, 443, question)),
	} {
		t.Run(name, func(t *testing.T) {
			setup := newHarness(t, &scriptedDecider{answers: []answer{{DirectionBlock, VerdictForward}}})
			asked, _ := ParseFlow(datagram)

			setup.send(t, datagram, func() bool { return len(setup.descriptor.Packets()) == 1 })

			refusal := setup.descriptor.Packets()[0]
			if quoted, related := RelatedFlow(refusal); !related || quoted != asked {
				t.Errorf("the refusal is about %v, want %v", quoted, asked)
			}
			if target, _ := TargetOf(refusal); target != asked.Source.Addr() {
				t.Errorf("the refusal goes to %v", target)
			}
			if !soundRefusal(refusal) {
				t.Error("the kernel would drop the refusal")
			}
			if got := setup.demux.Blocked(); got != 1 {
				t.Errorf("%d packets are counted as blocked", got)
			}
		})
	}
}

// soundRefusal is what a kernel checks before it believes the message.
func soundRefusal(packet []byte) bool {
	if packet[0]>>4 == 4 {
		outer := header.IPv4(packet)
		message := header.ICMPv4(outer.Payload())
		return outer.IsValid(len(packet)) && outer.IsChecksumValid() && len(packet) <= 576 &&
			message.Code() == header.ICMPv4PortUnreachable && header.ICMPv4Checksum(message, 0) == message.Checksum()
	}
	outer := header.IPv6(packet)
	message := header.ICMPv6(outer.Payload())
	return outer.IsValid(len(packet)) && len(packet) <= 1280 && message.Code() == header.ICMPv6PortUnreachable &&
		header.ICMPv6Checksum(header.ICMPv6ChecksumParams{
			Header: message, Src: outer.SourceAddress(), Dst: outer.DestinationAddress(),
		}) == message.Checksum()
}

func TestAHeldDatagramIsRefusedOnceDecided(t *testing.T) {
	setup := newHarness(t, &scriptedDecider{answers: []answer{
		{DirectionUnknown, VerdictHold},
		{DirectionBlock, VerdictForward},
	}})
	first := udp("10.8.0.2", "203.0.113.7", 51234, 443, []byte("one"))
	second := udp("10.8.0.2", "203.0.113.7", 51234, 443, []byte("two"))

	setup.send(t, first, func() bool { return setup.demux.Held() == 1 })
	setup.send(t, second, func() bool { return len(setup.descriptor.Packets()) == 2 })

	if got := setup.demux.Blocked(); got != 2 {
		t.Errorf("%d packets are counted as blocked", got)
	}
}

func TestRefusalsAreBoundedBySecond(t *testing.T) {
	setup := newHarness(t, &scriptedDecider{})
	datagram := udp("10.8.0.2", "203.0.113.7", 51234, 443, []byte("again"))
	flow, _ := ParseFlow(datagram)

	for second := 1; second <= 2; second++ {
		for range refusalsPerSecond + 5 {
			setup.demux.refuse(flow, datagram)
		}
		if got := len(setup.descriptor.Packets()); got != second*refusalsPerSecond {
			t.Errorf("%d answers after %d s", got, second)
		}
		setup.now = setup.now.Add(time.Second)
	}
}
