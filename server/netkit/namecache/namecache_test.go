package namecache

import (
	"fmt"
	"testing"
	"time"
)

func cacheAt(clock *time.Time) *Cache[string] {
	return &Cache[string]{now: func() time.Time { return *clock }}
}

func TestAnAnswerStandsForTheResolverUntilItIsOld(t *testing.T) {
	clock := time.Unix(1_000, 0)
	cache := cacheAt(&clock)

	cache.Answered("example.com", "192.0.2.1")
	clock = clock.Add(Kept - time.Second)
	if value, known, failed := cache.Get("example.com"); !known || failed || value != "192.0.2.1" {
		t.Fatalf("got %q known %v failed %v before the answer was old", value, known, failed)
	}

	clock = clock.Add(time.Second)
	if _, known, failed := cache.Get("example.com"); known || failed {
		t.Errorf("an old answer still stood for the resolver")
	}
}

func TestAFailureIsBelievedForLessThanAnAnswer(t *testing.T) {
	clock := time.Unix(1_000, 0)
	cache := cacheAt(&clock)

	cache.Failed("example.com", "")
	if _, known, failed := cache.Get("example.com"); known || !failed {
		t.Fatalf("known %v failed %v right after the failure", known, failed)
	}

	clock = clock.Add(FailedFor)
	if _, known, failed := cache.Get("example.com"); known || failed {
		t.Errorf("a failure was believed past its time")
	}
}

func TestAFailureKeepsWhatItWasKeptWith(t *testing.T) {
	clock := time.Unix(1_000, 0)
	cache := cacheAt(&clock)

	cache.Failed("example.com", "policy-1")

	if value, known, failed := cache.Get("example.com"); known || !failed || value != "policy-1" {
		t.Errorf("got %q known %v failed %v", value, known, failed)
	}
}

func TestAnAnswerAfterAFailureReplacesIt(t *testing.T) {
	clock := time.Unix(1_000, 0)
	cache := cacheAt(&clock)

	cache.Failed("example.com", "")
	cache.Answered("example.com", "192.0.2.1")

	if value, known, failed := cache.Get("example.com"); !known || failed || value != "192.0.2.1" {
		t.Errorf("got %q known %v failed %v", value, known, failed)
	}
}

func TestAFullCacheDropsOnlyItsOldestName(t *testing.T) {
	clock := time.Unix(1_000, 0)
	cache := cacheAt(&clock)
	for index := range Most {
		cache.Answered(fmt.Sprintf("name-%d", index), "192.0.2.1")
		clock = clock.Add(time.Millisecond)
	}

	cache.Answered("one-more", "192.0.2.2")

	if _, known, _ := cache.Get("name-0"); known {
		t.Error("the oldest name outlived a full cache")
	}
	for _, name := range []string{"name-1", fmt.Sprintf("name-%d", Most-1), "one-more"} {
		if _, known, _ := cache.Get(name); !known {
			t.Errorf("%s was dropped with the oldest", name)
		}
	}
}

func TestRenewingANameInAFullCacheDropsNothing(t *testing.T) {
	clock := time.Unix(1_000, 0)
	cache := cacheAt(&clock)
	for index := range Most {
		cache.Answered(fmt.Sprintf("name-%d", index), "192.0.2.1")
	}

	cache.Answered("name-5", "192.0.2.2")

	if _, known, _ := cache.Get("name-0"); !known {
		t.Error("renewing a kept name dropped another")
	}
}
