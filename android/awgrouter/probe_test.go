package awgrouter

import (
	"context"
	"net/netip"
	"testing"
	"time"
)

func TestThePickTakesTheTargetThatAnswersWithoutWaitingOutTheSilentOne(t *testing.T) {
	silent := netip.MustParseAddr("10.8.1.1")
	answering := netip.MustParseAddr("172.29.172.254")
	source := netip.MustParseAddr("10.8.1.2")

	var probe *echoProbe
	probe = &echoProbe{wait: 5 * time.Second, send: func(packet []byte) bool {
		if netip.AddrFrom4([4]byte(packet[16:20])) != answering {
			return true
		}
		reply := append([]byte(nil), packet...)
		reply[20] = 0 // an echo reply
		go probe.consume(reply)
		return true
	}}
	sources := func(netip.Addr) (netip.Addr, bool) { return source, true }

	started := time.Now()
	picked, answered, err := probe.pick(context.Background(), sources, []netip.Addr{silent, answering}, 576)
	if err != nil {
		t.Fatal(err)
	}
	if !answered || picked != answering {
		t.Fatalf("picked %v (answered %v), want %v", picked, answered, answering)
	}
	if waited := time.Since(started); waited > time.Second {
		t.Errorf("waited %v for an answer that came at once", waited)
	}
}

func TestThePickSaysSoWhenNobodyAnswers(t *testing.T) {
	probe := &echoProbe{wait: 50 * time.Millisecond, send: func([]byte) bool { return true }}
	sources := func(netip.Addr) (netip.Addr, bool) { return netip.MustParseAddr("10.8.1.2"), true }

	_, answered, err := probe.pick(context.Background(), sources, []netip.Addr{netip.MustParseAddr("10.8.1.1")}, 576)
	if err != nil || answered {
		t.Fatalf("answered %v, err %v; want silence", answered, err)
	}
}

func TestASizeIsWaitedForByTheRoundTrip(t *testing.T) {
	for roundTrip, want := range map[time.Duration]time.Duration{
		30 * time.Millisecond:  probePatience,
		200 * time.Millisecond: 800 * time.Millisecond,
		time.Second:            probeTimeout,
	} {
		if got := patienceFor(roundTrip); got != want {
			t.Errorf("after %v: wait %v, want %v", roundTrip, got, want)
		}
	}
}
