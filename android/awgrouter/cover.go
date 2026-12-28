package awgrouter

import (
	"net/netip"
	"time"

	"verqis-awg-router/mtu"

	"verqis.local/wgextras"
)

// coverRunner lays an echo request into the engine at the size and moment the plan draws and takes the reply off the delivery path.
// An echo reply is the size of its request, so the client alone decides how much traffic goes each way.
type coverRunner struct {
	*wgextras.CoverGenerator

	send    func(packet []byte) bool
	crossed func() uint64
	log     func(string)
	source  netip.Addr
	targets []netip.Addr

	// handshaken answers whether the session has had its first handshake, before which no target can answer. Nil asks nothing.
	handshaken func() bool
}

// coverHandshakePoll is how often a generator asks whether the session is up.
const coverHandshakePoll = time.Second

func newCoverRunner(
	plan wgextras.CoverPlan,
	source netip.Addr,
	targets []netip.Addr,
	send func([]byte) bool,
	crossed func() uint64,
	log func(string),
) *coverRunner {
	return &coverRunner{
		CoverGenerator: wgextras.NewCoverGenerator(plan),
		send:           send,
		crossed:        crossed,
		log:            log,
		source:         source,
		targets:        targets,
	}
}

func (c *coverRunner) start() { c.Go(c.run) }

// run waits for the session's first handshake, then finds a target and covers
// the session until it is closed.
func (c *coverRunner) run() {
	for c.handshaken != nil && !c.handshaken() {
		if !c.Sleep(coverHandshakePoll) {
			return
		}
	}
	c.Cover(c.source, c.targets, c.sessionBytes, c.emit, c.log)
}

// emit builds one cover packet and lays it into the engine.
// A packet the outbound queue refused counts as not sent and is not retried.
func (c *coverRunner) emit(target netip.Addr, size int, sequence uint16) bool {
	packet, err := mtu.EchoRequest(c.source, target, wgextras.CoverIdentifier, sequence, size)
	return err == nil && c.send(packet)
}

// consume takes the answers to cover off the delivery path and counts them as the second direction.
// No application asked the question, so passing a reply on would put it into the stack.
func (c *coverRunner) consume(packet []byte) bool {
	sequence, ours := mtu.IsEchoReply(packet, wgextras.CoverIdentifier)
	if !ours {
		return false
	}
	c.Answered(sequence, len(packet))
	return true
}

// sessionBytes is what crossed the tunnel that cover did not put there.
// Replies are taken off the delivery path before counting, so only the requests are subtracted.
// It is exact because quiet mode stands on it: counting its own packets would make every session look busy.
func (c *coverRunner) sessionBytes() uint64 {
	crossed, own := c.crossed(), c.SentBytes()
	if crossed <= own {
		return 0
	}
	return crossed - own
}

// coverTargets reads the addresses the client named, in order.
// Unreadable input drops the targets and does not fail the session.
func coverTargets(list string, log func(string)) []netip.Addr {
	addresses, err := readAddresses(list)
	if err != nil {
		log("cover was given a target it cannot read")
		return nil
	}
	return addresses
}
