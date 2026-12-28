package dpi

import (
	"encoding/hex"
	"math/rand/v2"
	"strings"
)

// Datagram is what happens in front of the first datagram of an association.
//
// A fake that dies on the way is seen by everything up to where it died and by
// nothing after.
type Datagram struct {
	Fake *Fake `json:"fake,omitempty"`
}

func (d Datagram) Empty() bool { return d.Fake == nil }

// Fake is the datagram sent in front of the real one.
type Fake struct {
	// What it carries: `random`, `zero`, `copy`, a named blob (`quic`), or the
	// bytes in hex. A recorded initial works against a censor that parses, random
	// bytes against one that only counts.
	Payload string `json:"payload,omitempty"`

	// How long a generated fake is, the real datagram's length by default as a
	// QUIC initial is padded to a fixed size.
	Length int `json:"length,omitempty"`

	// How many go out, as a censor that samples needs more than one.
	Repeats int `json:"repeats,omitempty"`

	// How far they travel, enough to pass the censor and not to reach the server.
	Hops int `json:"hops,omitempty"`

	// The shape of the datagram it goes in front of: [ShapeQUIC], [ShapeSTUN]
	// or [ShapeDiscord]. Empty is the first datagram of the association, which
	// is often not the one the box reads.
	On string `json:"on,omitempty"`
}

// HopWriter is the datagram half of [Transport]: a socket that can send with a
// hop limit of its own and put the limit back.
type HopWriter interface {
	WriteWithHops(payload []byte, hops int) (int, error)
}

// Before sends the fakes that go in front of a real datagram.
func (d Datagram) Before(out HopWriter, real []byte) error {
	if d.Fake == nil {
		return nil
	}
	payload := d.Fake.bytes(real)
	if len(payload) == 0 {
		return nil
	}
	for repeat := 0; repeat < d.Fake.repeats(); repeat++ {
		if _, err := out.WriteWithHops(payload, d.Fake.hops()); err != nil {
			return err
		}
	}
	return nil
}

func (f Fake) repeats() int {
	if f.Repeats <= 0 {
		return 1
	}
	return min(f.Repeats, maxDatagramRepeats)
}

func (f Fake) hops() int {
	if f.Hops <= 0 {
		return defaultFakeHops
	}
	return min(f.Hops, maxHops)
}

func (f Fake) length(real []byte) int {
	if f.Length > 0 {
		return min(f.Length, maxDatagramLength)
	}
	return len(real)
}

// bytes builds one fake. An unreadable hex string produces nothing.
func (f Fake) bytes(real []byte) []byte {
	switch strings.ToLower(f.Payload) {
	case "", "random":
		payload := make([]byte, f.length(real))
		for index := range payload {
			payload[index] = byte(rand.UintN(256))
		}
		return payload
	case "zero":
		return make([]byte, f.length(real))
	case "copy":
		// The one fake guaranteed to parse as whatever the real one is.
		payload := make([]byte, len(real))
		copy(payload, real)
		return payload
	default:
		if blob, named := namedBlob(strings.ToLower(f.Payload)); named {
			return blob
		}
		payload, err := hex.DecodeString(strings.TrimPrefix(f.Payload, "0x"))
		if err != nil {
			return nil
		}
		return payload
	}
}
