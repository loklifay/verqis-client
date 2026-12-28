package awgrouter

import (
	"context"
	"net/netip"
	"sync"
	"time"

	"verqis-awg-router/mtu"
)

// The identifier every probe of this process carries. Replies are addressed to
// the tunnel's own address, and a probe listens only while one is in flight.
const echoIdentifier = 0xa46c

// echoProbe sends echo requests into the tunnel and waits for their replies.
// It sits on the delivery path with no stack of its own, which would measure the stack,
// and it is not a resolver query, as a resolver caps the query size below the sizes worth measuring.
type echoProbe struct {
	send   func(packet []byte) bool
	source netip.Addr
	target netip.Addr
	wait   time.Duration

	mutex    sync.Mutex
	sequence uint16
	replies  chan uint16
}

// probe answers whether a packet of [size] bytes made the round trip.
func (p *echoProbe) probe(ctx context.Context, size int) (bool, error) {
	sequence, replies := p.expect()
	defer p.stopExpecting()

	packet, err := mtu.EchoRequest(p.source, p.target, echoIdentifier, sequence, size)
	if err != nil {
		return false, err
	}
	// A refused packet counts as dropped, as the search tries every size more than once.
	if !p.send(packet) {
		return false, nil
	}

	deadline := time.NewTimer(p.wait)
	defer deadline.Stop()
	for {
		select {
		case answered := <-replies:
			if answered == sequence {
				return true, nil
			}
		case <-deadline.C:
			return false, nil
		case <-ctx.Done():
			return false, ctx.Err()
		}
	}
}

func (p *echoProbe) expect() (uint16, chan uint16) {
	p.mutex.Lock()
	defer p.mutex.Unlock()

	p.sequence++
	// Room for the answers of probes that gave up, so a full channel does not drop the one that matters.
	p.replies = make(chan uint16, 8)
	return p.sequence, p.replies
}

func (p *echoProbe) stopExpecting() {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	p.replies = nil
}

// pick asks every target at once with a packet of size and answers the first that replied.
// Each target is asked from the tunnel address of its own family.
func (p *echoProbe) pick(ctx context.Context, sources func(netip.Addr) (netip.Addr, bool), targets []netip.Addr, size int) (netip.Addr, bool, error) {
	p.mutex.Lock()
	replies := make(chan uint16, 2*len(targets)+8)
	asked := make(map[uint16]netip.Addr, len(targets))
	for _, target := range targets {
		p.sequence++
		asked[p.sequence] = target
	}
	p.replies = replies
	p.mutex.Unlock()
	defer p.stopExpecting()

	for sequence, target := range asked {
		source, addressed := sources(target)
		if !addressed {
			continue
		}
		packet, err := mtu.EchoRequest(source, target, echoIdentifier, sequence, size)
		if err != nil {
			return netip.Addr{}, false, err
		}
		p.send(packet)
	}

	deadline := time.NewTimer(p.wait)
	defer deadline.Stop()
	for {
		select {
		case answered := <-replies:
			if target, ours := asked[answered]; ours {
				return target, true, nil
			}
		case <-deadline.C:
			return netip.Addr{}, false, nil
		case <-ctx.Done():
			return netip.Addr{}, false, ctx.Err()
		}
	}
}

// consume takes the replies to this probe off the delivery path, and only while
// one is in flight: outside that window the packet belongs to whoever else on
// the device is pinging.
func (p *echoProbe) consume(packet []byte) bool {
	p.mutex.Lock()
	replies := p.replies
	p.mutex.Unlock()

	if replies == nil {
		return false
	}
	sequence, ours := mtu.IsEchoReply(packet, echoIdentifier)
	if !ours {
		return false
	}
	select {
	case replies <- sequence:
	default:
	}
	return true
}
