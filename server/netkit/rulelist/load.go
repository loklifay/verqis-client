package rulelist

import (
	"fmt"
	"os"
	"slices"
	"sync"
)

// cachedSets bounds the lists one process keeps parsed, most recently used first.
const cachedSets = 8

type cached struct {
	digest string
	set    *Set
}

var (
	cacheLock sync.Mutex
	cache     []cached
)

// Load answers the list with [digest] from the cache, or reads it from [path],
// checks the bytes against [digest] and parses them once for the whole process.
func Load(path, digest string) (*Set, error) {
	if set := recall(digest); set != nil {
		return set, nil
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	if held := Digest(data); held != digest {
		return nil, fmt.Errorf("%w: %s holds %s, want %s", ErrDigestMismatch, path, held, digest)
	}
	set, err := Parse(data)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	remember(digest, set)
	return set, nil
}

// ResetCache forgets every parsed list.
func ResetCache() {
	cacheLock.Lock()
	defer cacheLock.Unlock()
	cache = nil
}

func recall(digest string) *Set {
	cacheLock.Lock()
	defer cacheLock.Unlock()
	at := slices.IndexFunc(cache, func(entry cached) bool { return entry.digest == digest })
	if at < 0 {
		return nil
	}
	entry := cache[at]
	copy(cache[1:at+1], cache[:at])
	cache[0] = entry
	return entry.set
}

func remember(digest string, set *Set) {
	cacheLock.Lock()
	defer cacheLock.Unlock()
	if slices.ContainsFunc(cache, func(entry cached) bool { return entry.digest == digest }) {
		return
	}
	cache = slices.Insert(cache, 0, cached{digest: digest, set: set})
	if len(cache) > cachedSets {
		cache[cachedSets] = cached{}
		cache = cache[:cachedSets]
	}
}
