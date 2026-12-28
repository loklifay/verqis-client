package relay

import "time"

// Deadline keeps a connection deadline at least [timeout] ahead of the last [Deadline.Extend] without setting it for
// every datagram, as a gVisor endpoint starts a timer per deadline set. It moves once a quarter of the timeout has
// gone and lands that far out, so nothing is cut sooner than [timeout] after its last datagram.
type Deadline struct {
	set     func(time.Time) error
	timeout time.Duration
	now     func() time.Time
	moved   time.Time
}

// NewDeadline keeps the deadline [set] applies, typically a connection's
// SetReadDeadline or SetWriteDeadline.
func NewDeadline(set func(time.Time) error, timeout time.Duration) Deadline {
	return Deadline{set: set, timeout: timeout, now: time.Now}
}

func (d *Deadline) Extend() error {
	now := d.now()
	if !d.moved.IsZero() && now.Sub(d.moved) < d.timeout/4 {
		return nil
	}
	d.moved = now
	return d.set(now.Add(d.timeout + d.timeout/4))
}
