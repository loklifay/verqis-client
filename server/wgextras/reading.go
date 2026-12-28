package wgextras

import (
	"net/netip"
	"strconv"
	"strings"
	"time"
)

// Reading is what one `get=1` answer says about a session: the counters summed
// over the peers, so a session standing on a chain reads as one, the newest
// handshake of them, and the endpoint with the peer it belongs to.
type Reading struct {
	Received  uint64
	Sent      uint64
	Handshake time.Time
	Endpoint  netip.AddrPort
	PeerKey   string

	peer string

	// The current peer's handshake second, which its nanoseconds complete.
	second int64
}

// Take reads one key of the answer. The engine lists a peer's keys after its
// public_key, which is how an endpoint is matched to its peer.
func (r *Reading) Take(key, value string) {
	switch key {
	case "public_key":
		r.peer = strings.TrimSpace(value)
		r.second = 0
	case "endpoint":
		if address, err := netip.ParseAddrPort(strings.TrimSpace(value)); err == nil {
			r.Endpoint = netip.AddrPortFrom(address.Addr().Unmap(), address.Port())
			r.PeerKey = r.peer
		}
	case "rx_bytes":
		r.Received += unsigned(value)
	case "tx_bytes":
		r.Sent += unsigned(value)
	case "last_handshake_time_sec":
		r.second = int64(unsigned(value))
		if r.second > 0 {
			r.handshakeAt(time.Unix(r.second, 0))
		}
	case "last_handshake_time_nsec":
		if r.second > 0 {
			r.handshakeAt(time.Unix(r.second, int64(unsigned(value))))
		}
	}
}

func (r *Reading) handshakeAt(at time.Time) {
	if at.After(r.Handshake) {
		r.Handshake = at
	}
}

// ReadingOf reads a whole answer held as text.
func ReadingOf(answer string) Reading {
	var reading Reading
	for line := range strings.SplitSeq(answer, "\n") {
		if key, value, found := strings.Cut(strings.TrimSpace(line), "="); found {
			reading.Take(key, value)
		}
	}
	return reading
}

func unsigned(value string) uint64 {
	parsed, err := strconv.ParseUint(strings.TrimSpace(value), 10, 64)
	if err != nil {
		return 0
	}
	return parsed
}
