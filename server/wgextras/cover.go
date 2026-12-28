package wgextras

import (
	"math/rand/v2"
	"sync"
	"time"
)

// CoverMode is what a session does about the shape of its own traffic. Padding
// changes the size of a packet that exists, cover hides the packets that do not.
type CoverMode int

const (
	// CoverOff is every session nobody asked cover for.
	CoverOff CoverMode = iota

	// CoverQuiet sends only while nothing else is. It takes away the strongest
	// signal an observer gets for free — idle told apart from working — and it
	// is the only mode cheap enough to be a default.
	CoverQuiet

	// CoverSteady holds the stream whatever else is happening. It costs about
	// twice what quiet does, and it is the only one that hides a burst.
	CoverSteady
)

// The names the client and both platforms spell a mode with.
const (
	coverNameQuiet  = "quiet"
	coverNameSteady = "steady"
)

// CoverModeNamed reads the mode off the wire. Anything else is off, so a misspelt
// word never starts traffic on a metered plan.
func CoverModeNamed(name string) CoverMode {
	switch name {
	case coverNameQuiet:
		return CoverQuiet
	case coverNameSteady:
		return CoverSteady
	default:
		return CoverOff
	}
}

func (m CoverMode) String() string {
	switch m {
	case CoverQuiet:
		return coverNameQuiet
	case CoverSteady:
		return coverNameSteady
	default:
		return "off"
	}
}

// The bounds a plan is held to, shared with the client so that one screen and
// two implementations cannot disagree about what is askable.
const (
	// The smallest cover packet is an echo request with room for nothing much,
	// and the largest is the smallest MTU a tunnel is ever raised with: a size
	// drawn at the ceiling still fits a path nobody measured.
	MinCoverSize = 64
	MaxCoverSize = 1280

	// How far apart two cover packets may be asked to be. The floor keeps a
	// setting from turning into a flood, the ceiling from being no cadence at all.
	MinCoverPeriod = 50 * time.Millisecond
	MaxCoverPeriod = 10 * time.Second

	// How long a session has to have said nothing before quiet mode calls it
	// quiet.
	MinCoverQuiet = 250 * time.Millisecond
	MaxCoverQuiet = time.Minute

	// How long a generator with nothing to do sleeps, a plan arriving meanwhile wakes whoever drives it.
	coverIdleWait = time.Minute
)

// CoverPlan is the profile a session was given: what to send, how big, and how
// far apart. The zero value is «send nothing».
type CoverPlan struct {
	Mode      CoverMode
	MinSize   int
	MaxSize   int
	MinPeriod time.Duration
	MaxPeriod time.Duration

	// How much silence counts as silence, and read only by [CoverQuiet].
	QuietFor time.Duration
}

// CoverPlanOf reads a profile in the units every contract carries it in:
// sizes in bytes, periods in milliseconds.
func CoverPlanOf(mode string, minSize, maxSize, minPeriod, maxPeriod, quietFor int) CoverPlan {
	return CoverPlan{
		Mode:      CoverModeNamed(mode),
		MinSize:   minSize,
		MaxSize:   maxSize,
		MinPeriod: time.Duration(minPeriod) * time.Millisecond,
		MaxPeriod: time.Duration(maxPeriod) * time.Millisecond,
		QuietFor:  time.Duration(quietFor) * time.Millisecond,
	}
}

// Valid refuses the nonsense along with everything outside the bounds both
// platforms agree on. A plan that does not pass sends nothing rather than
// falling back on numbers nobody chose.
func (p CoverPlan) Valid() bool {
	if p.Mode != CoverQuiet && p.Mode != CoverSteady {
		return false
	}
	if p.MinSize < MinCoverSize || p.MaxSize > MaxCoverSize || p.MaxSize < p.MinSize {
		return false
	}
	if p.MinPeriod < MinCoverPeriod || p.MaxPeriod > MaxCoverPeriod || p.MaxPeriod < p.MinPeriod {
		return false
	}
	if p.Mode == CoverQuiet && (p.QuietFor < MinCoverQuiet || p.QuietFor > MaxCoverQuiet) {
		return false
	}
	return true
}

// Capped returns the plan with its sizes brought under what the path carries, as the tunnel loses a larger
// packet silently and a generator whose packets are all lost is pure battery cost. A ceiling below the floor
// collapses the band onto the ceiling, as the smallest cover packet is still cover.
func (p CoverPlan) Capped(pathMTU int) CoverPlan {
	if pathMTU <= 0 || pathMTU >= p.MaxSize {
		return p
	}
	p.MaxSize = max(pathMTU, MinCoverSize)
	p.MinSize = min(p.MinSize, p.MaxSize)
	return p
}

// CoverReading is one look at the session: the moment, and how many bytes of
// real traffic have crossed the tunnel so far. Cover is not in that number: a generator reading its own output would
// find the session busy, and quiet mode would send exactly one packet per session.
type CoverReading struct {
	At   time.Time
	Real uint64
}

// Coverer decides when a cover packet is due and how big it is. It never acts, as
// [Hopper] does not: whatever drives it hands it a reading and is handed back a size, which keeps the drawing
// testable and the sending on the one goroutine that owns the way out.
type Coverer struct {
	mutex  sync.Mutex
	plan   CoverPlan
	random func(int) int

	next  time.Time
	spoke time.Time
	real  uint64
	seen  bool
}

func NewCoverer() *Coverer {
	return &Coverer{random: rand.IntN}
}

// SetPlan takes the profile a session is to keep, and the zero plan stops it.
// The cadence starts afresh: a plan that arrived mid-session must not inherit
// the moment the one before it had drawn.
func (c *Coverer) SetPlan(plan CoverPlan) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	c.plan = plan
	c.next = time.Time{}
}

// Due answers one reading with the size of the packet to send now and how long
// there is nothing to do for afterwards. A size of zero is «not yet», and the
// wait is then how long until the answer could change.
func (c *Coverer) Due(reading CoverReading) (int, time.Duration) {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	plan := c.plan
	if !plan.Valid() {
		return 0, coverIdleWait
	}

	// The first reading is not a burst of traffic, taking it as one would make quiet mode wait out a silence already past.
	if !c.seen || reading.Real != c.real {
		c.seen = true
		c.real = reading.Real
		c.spoke = reading.At
	}
	if plan.Mode == CoverQuiet {
		if quiet := reading.At.Sub(c.spoke); quiet < plan.QuietFor {
			return 0, plan.QuietFor - quiet
		}
	}

	if c.next.IsZero() {
		c.next = reading.At
	}
	if wait := c.next.Sub(reading.At); wait > 0 {
		return 0, wait
	}

	size := plan.MinSize + c.draw(plan.MaxSize-plan.MinSize+1)
	period := plan.MinPeriod +
		time.Duration(c.draw(int(plan.MaxPeriod-plan.MinPeriod)+1))
	c.next = reading.At.Add(period)
	return size, period
}

// draw is one number out of [0, span), and zero for a band of one: a generator
// asked for a fixed size and a fixed cadence is allowed, it is simply the one
// shape of cover that hides the least.
func (c *Coverer) draw(span int) int {
	if span <= 1 {
		return 0
	}
	return c.random(span)
}
