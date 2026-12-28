package wgextras

import (
	"sync/atomic"
	"time"
)

// CoverEcho passes the sequence of each reply the platform reads to the probe
// waiting for it. A reply nobody waits for is dropped.
type CoverEcho struct {
	waiting atomic.Pointer[chan uint16]
}

// Deliver never blocks: it runs on the path that reads the tunnel.
func (e *CoverEcho) Deliver(sequence uint16) {
	answers := e.waiting.Load()
	if answers == nil {
		return
	}
	select {
	case *answers <- sequence:
	default:
	}
}

// Await sends one probe with [send] and answers whether the reply to the
// sequence it names arrives within [wait], or until [closed] closes. It
// listens before sending, so a reply read inside [send] is not lost.
func (e *CoverEcho) Await(send func() (uint16, bool), wait time.Duration, closed <-chan struct{}) bool {
	answers := make(chan uint16, 4)
	e.waiting.Store(&answers)
	defer e.waiting.Store(nil)

	sequence, sent := send()
	if !sent {
		return false
	}

	deadline := time.NewTimer(wait)
	defer deadline.Stop()
	for {
		select {
		case answered := <-answers:
			if answered == sequence {
				return true
			}
		case <-deadline.C:
			return false
		case <-closed:
			return false
		}
	}
}
