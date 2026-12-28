package classify

import (
	"slices"
	"sync"
)

// recentLimit is enough to find the site that just failed.
const recentLimit = 200

// Recent is the names this session resolved last, newest at the end. It is kept
// in memory only, as it is a history of the device's traffic.
type Recent struct {
	mutex sync.Mutex
	names []string
}

// Note moves [name] to the newest end, dropping the oldest past the limit.
func (r *Recent) Note(name string) {
	if name == "" {
		return
	}
	r.mutex.Lock()
	defer r.mutex.Unlock()
	if at := slices.Index(r.names, name); at >= 0 {
		r.names = slices.Delete(r.names, at, at+1)
	}
	r.names = append(r.names, name)
	if extra := len(r.names) - recentLimit; extra > 0 {
		r.names = slices.Delete(r.names, 0, extra)
	}
}

// Newest first.
func (r *Recent) Names() []string {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	names := slices.Clone(r.names)
	slices.Reverse(names)
	return names
}
