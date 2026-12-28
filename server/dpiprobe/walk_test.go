package dpiprobe

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	"slices"
	"strings"
	"testing"
	"time"
)

var (
	firstV4  = netip.MustParseAddr("203.0.113.1")
	secondV4 = netip.MustParseAddr("203.0.113.2")
	firstV6  = netip.MustParseAddr("2001:db8::1")
)

// failing answers a handshake on every address but those it names, and keeps
// the order it was asked in.
func failing(asked *[]netip.Addr, refused ...netip.Addr) func(context.Context, netip.Addr) (time.Duration, error) {
	return func(_ context.Context, address netip.Addr) (time.Duration, error) {
		*asked = append(*asked, address)
		if slices.Contains(refused, address) {
			return 0, errors.New("the handshake froze")
		}
		return time.Duration(len(*asked)) * time.Millisecond, nil
	}
}

func TestEveryTargetAnsweringIsACandidateThatWorks(t *testing.T) {
	var asked []netip.Addr

	verdict := Walk(context.Background(), []netip.Addr{firstV4, secondV4, firstV6}, failing(&asked))

	if !verdict.Answered || verdict.Problem != "" || verdict.Slowest != 3*time.Millisecond {
		t.Errorf("verdict %+v, want answered at the slowest of three", verdict)
	}
}

// A family stops at its first failure, so a failing candidate costs one timeout
// a family. The other family is still asked, so the failure says which fails.
func TestAFailingFamilyStopsAndTheOtherIsStillAsked(t *testing.T) {
	var asked []netip.Addr

	verdict := Walk(context.Background(), []netip.Addr{firstV4, secondV4, firstV6}, failing(&asked, firstV4))

	if verdict.Answered {
		t.Fatal("a candidate one family refused was taken for working")
	}
	if !slices.Equal(asked, []netip.Addr{firstV4, firstV6}) {
		t.Errorf("asked %v, want the first of each family alone", asked)
	}
	if want := "IPv4: the handshake froze; IPv6 answered"; verdict.Problem != want {
		t.Errorf("problem %q, want %q", verdict.Problem, want)
	}
}

func TestBothFamiliesFailingAreBothSaid(t *testing.T) {
	var asked []netip.Addr

	verdict := Walk(context.Background(), []netip.Addr{firstV4, firstV6}, failing(&asked, firstV4, firstV6))

	if want := "IPv4: the handshake froze; IPv6: the handshake froze"; verdict.Problem != want {
		t.Errorf("problem %q, want %q", verdict.Problem, want)
	}
}

func TestOneFamilyFailingAloneIsSaidAsBefore(t *testing.T) {
	var asked []netip.Addr

	verdict := Walk(context.Background(), []netip.Addr{firstV4, secondV4}, failing(&asked, secondV4))

	if want := "IPv4: the handshake froze"; verdict.Problem != want {
		t.Errorf("problem %q, want %q", verdict.Problem, want)
	}
}

func TestAStoppedWalkAsksNothingMore(t *testing.T) {
	var asked []netip.Addr
	ctx, cancel := context.WithCancel(context.Background())
	cancel()

	verdict := Walk(ctx, []netip.Addr{firstV4, firstV6}, failing(&asked))

	if verdict.Answered || len(asked) != 0 || verdict.Problem != context.Canceled.Error() {
		t.Errorf("verdict %+v after asking %v, want a stop before anything", verdict, asked)
	}
}

// unreaching answers on every address but those it names, where no connection
// is made.
func unreaching(asked *[]netip.Addr, missed ...netip.Addr) func(context.Context, netip.Addr) (time.Duration, error) {
	return func(_ context.Context, address netip.Addr) (time.Duration, error) {
		*asked = append(*asked, address)
		if slices.Contains(missed, address) {
			return 0, fmt.Errorf("%w: connect: no route to host", ErrUnreached)
		}
		return time.Millisecond, nil
	}
}

// An address no connection reached says nothing about the candidate: it is left
// out of the verdict and does not stop its family, whose next address is asked.
func TestAnAddressNotReachedIsLeftOutOfTheVerdict(t *testing.T) {
	var asked []netip.Addr

	verdict := Walk(context.Background(), []netip.Addr{firstV4, secondV4, firstV6}, unreaching(&asked, firstV4))

	if !verdict.Answered || verdict.Unreachable {
		t.Errorf("verdict %+v, want answered on the addresses reached", verdict)
	}
	if !slices.Equal(asked, []netip.Addr{firstV4, secondV4, firstV6}) {
		t.Errorf("asked %v, want the family's next address too", asked)
	}
}

func TestNoAddressReachedIsANameOutOfReach(t *testing.T) {
	var asked []netip.Addr

	verdict := Walk(context.Background(), []netip.Addr{firstV4, firstV6}, unreaching(&asked, firstV4, firstV6))

	if verdict.Answered || !verdict.Unreachable {
		t.Errorf("verdict %+v, want the name out of reach", verdict)
	}
	if !strings.HasPrefix(verdict.Problem, "IPv4: ") || !strings.Contains(verdict.Problem, "IPv6: ") {
		t.Errorf("problem %q, want both families said", verdict.Problem)
	}
}

// A failure after a connection is the candidate's even where another address
// was not reached.
func TestAFailureBesideAnAddressNotReachedIsTheCandidates(t *testing.T) {
	var asked []netip.Addr
	try := func(ctx context.Context, address netip.Addr) (time.Duration, error) {
		if address == firstV6 {
			return unreaching(&asked, firstV6)(ctx, address)
		}
		return failing(&asked, firstV4)(ctx, address)
	}

	verdict := Walk(context.Background(), []netip.Addr{firstV4, firstV6}, try)

	if verdict.Answered || verdict.Unreachable {
		t.Errorf("verdict %+v, want the candidate failed", verdict)
	}
}
