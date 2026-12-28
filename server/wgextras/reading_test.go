package wgextras

import (
	"net/netip"
	"testing"
	"time"
)

// Two peers, as a session standing on a chain lists them: the counters add up,
// the newest handshake wins and the endpoint keeps the peer it was listed under.
const chainAnswer = `private_key=aa
public_key=entrance
endpoint=[::ffff:198.51.100.7]:51820
rx_bytes=100
tx_bytes=200
last_handshake_time_sec=1700000000
last_handshake_time_nsec=5
public_key=exit
rx_bytes=10
tx_bytes=20
last_handshake_time_sec=1700000100
errno=0
`

func TestAReadingSumsThePeersAndKeepsTheNewestHandshake(t *testing.T) {
	reading := ReadingOf(chainAnswer)

	if reading.Received != 110 || reading.Sent != 220 {
		t.Errorf("counters %d and %d, want 110 and 220", reading.Received, reading.Sent)
	}
	if !reading.Handshake.Equal(time.Unix(1700000100, 0)) {
		t.Errorf("handshake %v, want the newest of the two", reading.Handshake)
	}
	if reading.Endpoint != netip.MustParseAddrPort("198.51.100.7:51820") || reading.PeerKey != "entrance" {
		t.Errorf("endpoint %v of %q, want the unmapped address of the entrance", reading.Endpoint, reading.PeerKey)
	}
}

// A handshake in the same second as a moment the session waits past must read
// as after it: the seconds alone put it before.
func TestAHandshakeKeepsItsNanoseconds(t *testing.T) {
	reading := ReadingOf(chainAnswer)
	later := ReadingOf("public_key=exit\nlast_handshake_time_sec=1700000100\nlast_handshake_time_nsec=369000000\n" +
		"public_key=entrance\nlast_handshake_time_sec=1700000100\nlast_handshake_time_nsec=5\n")

	if !reading.Handshake.Equal(time.Unix(1700000100, 0)) {
		t.Errorf("handshake %v, want the second of the peer that named no nanoseconds", reading.Handshake)
	}
	if !later.Handshake.Equal(time.Unix(1700000100, 369000000)) {
		t.Errorf("handshake %v, want the newest with its nanoseconds", later.Handshake)
	}
}

func TestAPeerThatNeverAnsweredHasNoHandshake(t *testing.T) {
	if reading := ReadingOf("public_key=entrance\nlast_handshake_time_sec=0\n"); !reading.Handshake.IsZero() {
		t.Errorf("handshake %v, want none", reading.Handshake)
	}
}
