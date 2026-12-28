package mtu

import (
	"context"
	"errors"
	"testing"
)

// ceiling is a path that carries everything up to [limit] and nothing above it,
// counting what it was asked.
func ceiling(limit int, asked *[]int) Probe {
	return func(_ context.Context, size int) (bool, error) {
		*asked = append(*asked, size)
		return size <= limit, nil
	}
}

func search(probe Probe) Search {
	return Search{Low: 1280, High: 1420, Step: 16, Attempts: 1, Probe: probe}
}

func TestAPathThatCarriesTheWholeSizeIsAskedOnce(t *testing.T) {
	var asked []int
	size, err := search(ceiling(1500, &asked)).Run(context.Background())
	if err != nil {
		t.Fatalf("the search failed on a path that carries everything: %v", err)
	}
	if size != 1420 {
		t.Errorf("the search answered %d where the whole size arrives", size)
	}
	if len(asked) != 1 {
		t.Errorf("confirming the whole size cost %d packets", len(asked))
	}
}

func TestTheAnswerIsBelowTheCeilingByLessThanAStep(t *testing.T) {
	var asked []int
	size, err := search(ceiling(1392, &asked)).Run(context.Background())
	if err != nil {
		t.Fatalf("the search failed on a narrow path: %v", err)
	}
	if size > 1392 {
		t.Errorf("the search answered %d on a path that carries 1392", size)
	}
	if 1392-size >= 16 {
		t.Errorf("the search answered %d, a whole step below the 1392 it could have found", size)
	}
}

func TestAPathThatCarriesNothingIsAFailure(t *testing.T) {
	var asked []int
	_, err := search(ceiling(0, &asked)).Run(context.Background())
	if !errors.Is(err, ErrNoSize) {
		t.Errorf("a path that carries nothing answered %v", err)
	}
}

func TestASizeIsRetriedBeforeItIsCalledTooBig(t *testing.T) {
	silences := 2
	probe := func(_ context.Context, size int) (bool, error) {
		if silences > 0 {
			silences--
			return false, nil
		}
		return true, nil
	}

	plan := search(probe)
	plan.Attempts = 3
	size, err := plan.Run(context.Background())
	if err != nil {
		t.Fatalf("the search failed on a lossy path: %v", err)
	}
	if size != 1420 {
		t.Errorf("two lost packets cost the whole size: answered %d", size)
	}
}

func TestAFailingProbeEndsTheSearch(t *testing.T) {
	broken := errors.New("the socket is gone")
	probe := func(_ context.Context, _ int) (bool, error) { return false, broken }

	if _, err := search(probe).Run(context.Background()); !errors.Is(err, broken) {
		t.Errorf("a broken probe was read as a narrow path: %v", err)
	}
}

func TestASearchWithoutARangeIsRefused(t *testing.T) {
	var asked []int
	plan := search(ceiling(1500, &asked))
	plan.Low, plan.High = 1420, 1280

	if _, err := plan.Run(context.Background()); err == nil {
		t.Error("an empty range was searched instead of refused")
	}
}
