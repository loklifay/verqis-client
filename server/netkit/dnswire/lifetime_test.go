package dnswire

import (
	"testing"
	"time"
)

func TestALifetimeStaysWithinItsBounds(t *testing.T) {
	for _, check := range []struct {
		ttl, want time.Duration
	}{
		{-time.Second, MinimumLifetime},
		{0, MinimumLifetime},
		{30 * time.Second, MinimumLifetime},
		{MinimumLifetime, MinimumLifetime},
		{10 * time.Minute, 10 * time.Minute},
		{MaximumLifetime, MaximumLifetime},
		{24 * time.Hour, MaximumLifetime},
	} {
		if got := Lifetime(check.ttl); got != check.want {
			t.Errorf("Lifetime(%v) = %v, want %v", check.ttl, got, check.want)
		}
	}
}
