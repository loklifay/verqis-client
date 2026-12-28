package router

import (
	"net/netip"
	"sync"
	"sync/atomic"
	"time"
)

// staleAfter is how long a reading of the branch past the tunnel is trusted, as
// a network can gain or lose a family unnoticed.
const staleAfter = 30 * time.Second

// Delivery answers whether an address family has anywhere to go. A stack that
// terminates a connection it cannot complete stops the application from falling
// back to the other family, so the router must refuse what AmneziaWG would drop.
type Delivery interface {
	// CanTunnel answers whether the tunnel interface carries this family.
	CanTunnel(address netip.Addr) bool

	// CanBypass answers whether a protected socket can reach this family.
	CanBypass(address netip.Addr) bool
}

// Deliverable is whether either branch could carry this address. A nil
// [Delivery] means the question was never asked and everything passes.
func Deliverable(delivery Delivery, address netip.Addr) bool {
	if delivery == nil {
		return true
	}
	return delivery.CanTunnel(address) || delivery.CanBypass(address)
}

// CanCarry is the same question for one branch. A local flow depends on neither.
func CanCarry(delivery Delivery, direction Direction, address netip.Addr) bool {
	if delivery == nil || direction == DirectionLocal {
		return true
	}
	if direction == DirectionTunnel {
		return delivery.CanTunnel(address)
	}
	return delivery.CanBypass(address)
}

// Probe takes one reading of what a protected socket can still reach, per
// family. It costs sockets and, on Android, calls through JNI.
type Probe func() (v4, v6 bool)

// Reach is the [Delivery] a session runs with. The tunnel half is fixed by the
// addresses given, the bypass half is a reading retaken when a question finds it
// stale, beside that question as [Reach.CanBypass] runs per packet.
type Reach struct {
	tunnel4, tunnel6 bool
	bypass4, bypass6 atomic.Bool

	probe Probe
	now   func() time.Time

	// The reading time in nanoseconds, and whether a probe is in progress.
	taken   atomic.Int64
	probing atomic.Bool

	// readings counts the probes begun, so one overtaken by a later one is dropped.
	mutex    sync.Mutex
	readings uint64
}

// NewReach answers for the families of [local] and measures the rest with
// [probe]. A nil probe never refreshes: the reading is then whatever
// [Reach.SetBypass] was last given.
func NewReach(local []netip.Addr, probe Probe) *Reach {
	reach := &Reach{probe: probe, now: time.Now}
	for _, address := range local {
		if address.Unmap().Is4() {
			reach.tunnel4 = true
		} else {
			reach.tunnel6 = true
		}
	}
	return reach
}

// Measure takes a reading now, on the caller's thread. A session takes one
// before carrying traffic, as an untaken reading says nothing is reachable.
func (r *Reach) Measure() {
	if r.probe == nil {
		return
	}
	reading := r.begin()
	v4, v6 := r.probe()
	r.mutex.Lock()
	defer r.mutex.Unlock()
	if reading == r.readings {
		r.publish(v4, v6)
	}
}

func (r *Reach) begin() uint64 {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	r.readings++
	return r.readings
}

// SetBypass records what a protected socket could reach a moment ago, and
// starts the clock on that reading.
func (r *Reach) SetBypass(v4, v6 bool) {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	r.readings++
	r.publish(v4, v6)
}

func (r *Reach) publish(v4, v6 bool) {
	r.bypass4.Store(v4)
	r.bypass6.Store(v6)
	r.taken.Store(r.now().UnixNano())
}

func (r *Reach) CanTunnel(address netip.Addr) bool {
	if address.Unmap().Is4() {
		return r.tunnel4
	}
	return r.tunnel6
}

func (r *Reach) CanBypass(address netip.Addr) bool {
	r.refreshIfStale()
	if address.Unmap().Is4() {
		return r.bypass4.Load()
	}
	return r.bypass6.Load()
}

// refreshIfStale starts the reading again when it has aged out. The question
// that found it stale is answered from the old reading.
func (r *Reach) refreshIfStale() {
	if r.probe == nil {
		return
	}
	if r.now().UnixNano()-r.taken.Load() < int64(staleAfter) {
		return
	}
	if !r.probing.CompareAndSwap(false, true) {
		return
	}
	go func() {
		defer r.probing.Store(false)
		r.Measure()
	}()
}
