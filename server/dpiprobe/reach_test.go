package dpiprobe

import (
	"errors"
	"net/netip"
	"slices"
	"testing"
)

var errTimedOut = errors.New("i/o timeout")

// A plain connection that reaches nothing is the address's: later candidates
// skip it rather than each spending a timeout on it.
func TestAnAddressAPlainConnectionMissedIsSkippedLater(t *testing.T) {
	var reach Reach

	if err := reach.Judge(firstV6, false, true, errTimedOut); !errors.Is(err, ErrUnreached) {
		t.Errorf("judged %v, want the address out of reach", err)
	}

	if usable := reach.Usable([]netip.Addr{firstV4, firstV6}); !slices.Equal(usable, []netip.Addr{firstV4}) {
		t.Errorf("usable %v, want the address missed left out", usable)
	}
}

// A candidate that cannot connect where a connection was made before has
// failed itself: a box dropping its unusual SYN is what it ran into.
func TestNoConnectionWhereOneWasMadeIsTheCandidates(t *testing.T) {
	var reach Reach

	_ = reach.Judge(firstV4, true, true, nil)

	if err := reach.Judge(firstV4, false, false, errTimedOut); errors.Is(err, ErrUnreached) || err == nil {
		t.Errorf("judged %v, want the candidate's own failure", err)
	}
}

// A candidate whose connection differs from a plain one says nothing about the
// address when it misses one never reached: it is neither blamed nor taken for
// the address's verdict.
func TestAnUnusualConnectionMissingAnUnknownAddressBlamesNeither(t *testing.T) {
	var reach Reach

	if err := reach.Judge(firstV4, false, false, errTimedOut); !errors.Is(err, ErrUnreached) {
		t.Errorf("judged %v, want it out of reach", err)
	}
	if usable := reach.Usable([]netip.Addr{firstV4}); len(usable) != 1 {
		t.Errorf("usable %v, want the address still asked", usable)
	}
}

func TestAnAddressReachedOnceStaysUsable(t *testing.T) {
	var reach Reach

	_ = reach.Judge(firstV4, true, false, nil)
	_ = reach.Judge(firstV4, false, true, errTimedOut)

	if usable := reach.Usable([]netip.Addr{firstV4}); len(usable) != 1 {
		t.Errorf("usable %v, want the address reached before", usable)
	}
}
