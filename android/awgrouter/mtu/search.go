// Package mtu finds the largest packet the tunnel actually delivers.
//
// The interface size comes from the link under the tunnel, but a hop on the path can carry less.
// Small packets then arrive and full ones do not, so the tunnel looks healthy while bulk transfers crawl.
package mtu

import (
	"context"
	"errors"
	"fmt"
)

// ErrNoSize is the answer when even the smallest candidate never arrives: the path is broken, not narrow.
var ErrNoSize = errors.New("no packet size reached the peer")

// Probe sends one packet of [size] bytes through the tunnel and answers
// whether it came back.
//
// False means this size did not get through. A network failure is the error and ends the search.
type Probe func(ctx context.Context, size int) (bool, error)

// Search is a binary search down from the size the interface was given to the size that arrives.
// It runs once, before any connection starts, so it needs no upward probing as in RFC 8899.
type Search struct {
	// Low is the smallest size worth having. Below it the answer is ErrNoSize.
	Low int

	// High is the size to confirm first, which costs one packet where it arrives.
	High int

	// Step is how close the answer has to be. Content is padded to a multiple of sixteen before encryption.
	Step int

	// Attempts is how many times one size is tried before it is called too big, as datagrams get lost.
	Attempts int

	Probe Probe
}

// Run answers the largest size that arrived, rounded down to [Step].
func (s Search) Run(ctx context.Context) (int, error) {
	if s.Probe == nil {
		return 0, errors.New("the search was given no probe")
	}
	if s.Step < 1 {
		return 0, fmt.Errorf("the search step is %d", s.Step)
	}
	if s.Low > s.High {
		return 0, fmt.Errorf("the search range is empty: [%d, %d]", s.Low, s.High)
	}

	arrived, err := s.attempt(ctx, s.High)
	if err != nil {
		return 0, err
	}
	if arrived {
		return s.High, nil
	}

	arrived, err = s.attempt(ctx, s.Low)
	if err != nil {
		return 0, err
	}
	if !arrived {
		return 0, ErrNoSize
	}

	// Invariant from here down: low arrives, high does not.
	low, high := s.Low, s.High
	for high-low > s.Step {
		middle := low + (high-low)/2
		arrived, err := s.attempt(ctx, middle)
		if err != nil {
			return 0, err
		}
		if arrived {
			low = middle
		} else {
			high = middle
		}
	}
	return low, nil
}

// attempt tries one size until it arrives or the attempts run out.
func (s Search) attempt(ctx context.Context, size int) (bool, error) {
	attempts := max(s.Attempts, 1)
	for range attempts {
		arrived, err := s.Probe(ctx, size)
		if err != nil {
			return false, err
		}
		if arrived {
			return true, nil
		}
	}
	return false, nil
}
