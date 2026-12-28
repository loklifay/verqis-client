package dnswire

import "time"

// How long an address a name answered stays bound to that name, whatever TTL
// the answer carried: a few seconds would drop it while its connection is open, as CDNs hand out
// ten and thirty, and a day would keep it past the session. Desktop routes and Android's names share the bounds.
const (
	MinimumLifetime = 5 * time.Minute
	MaximumLifetime = 30 * time.Minute
)

// Lifetime is [ttl] within [MinimumLifetime] and [MaximumLifetime].
func Lifetime(ttl time.Duration) time.Duration {
	return min(max(ttl, MinimumLifetime), MaximumLifetime)
}
