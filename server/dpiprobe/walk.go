package dpiprobe

import (
	"context"
	"errors"
	"net/netip"
	"strings"
	"time"
)

// Verdict is one candidate over its targets: answered only when every target
// reached answered.
type Verdict struct {
	Answered bool
	Slowest  time.Duration
	Problem  string

	// Unreachable is no connection made to any target: a failure that is the
	// name's and not the candidate's.
	Unreachable bool
}

// Walk asks [targets] in order. A family stops at its first failure, so a
// failing candidate costs one timeout a family. The other family is still asked, so «IPv4 refuses,
// IPv6 answers» is told from both refusing. A target [try] answers [ErrUnreached] for is left out of the verdict.
func Walk(ctx context.Context, targets []netip.Addr, try func(context.Context, netip.Addr) (time.Duration, error)) Verdict {
	var verdict Verdict
	var said, missed []string
	failed := map[string]bool{}
	asked := map[string]bool{}
	reached := false
	for _, target := range targets {
		family := Family(target)
		if failed[family] {
			continue
		}
		if err := ctx.Err(); err != nil {
			return Verdict{Problem: err.Error()}
		}
		elapsed, err := try(ctx, target)
		if errors.Is(err, ErrUnreached) {
			missed = append(missed, family+": "+err.Error())
			continue
		}
		reached = true
		asked[family] = true
		if err != nil {
			failed[family] = true
			said = append(said, family+": "+err.Error())
			continue
		}
		verdict.Slowest = max(verdict.Slowest, elapsed)
	}
	if !reached {
		return Verdict{Problem: strings.Join(missed, "; "), Unreachable: len(missed) > 0}
	}
	if len(said) == 0 {
		verdict.Answered = true
		return verdict
	}
	for _, family := range []string{"IPv4", "IPv6"} {
		if asked[family] && !failed[family] {
			said = append(said, family+" answered")
		}
	}
	verdict.Slowest = 0
	verdict.Problem = strings.Join(said, "; ")
	return verdict
}
