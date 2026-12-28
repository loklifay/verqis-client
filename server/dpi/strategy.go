// Package dpi writes the first payload of a flow past the tunnel in a shape a
// DPI box does not reassemble, using an ordinary socket only (cuts, hop limits,
// out-of-band bytes, gifted-page decoys, fake datagrams) in zapret2's vocabulary.
package dpi

import (
	"encoding/json"
	"errors"
	"time"
)

// Payload is what the first bytes of a flow turned out to be. A strategy is
// per payload, as port 443 carries both TLS and QUIC.
type Payload uint8

const (
	PayloadUnknown Payload = iota
	PayloadTLS
	PayloadHTTP
	PayloadQUIC
)

// ErrNoSocketControl is what a transport answers when the socket underneath
// cannot do what the strategy asked of it.
var ErrNoSocketControl = errors.New("the socket does not allow the hop limit or out-of-band data to be set")

// ErrDecoyLength is returned for a decoy that differs in length from its segment,
// as the retransmission must occupy exactly the same sequence numbers.
var ErrDecoyLength = errors.New("a decoy is not the length of the segment it stands in for")

// errSocketSetup is a trick that failed before a byte of its segment went out,
// which leaves the segment to be written plainly.
var errSocketSetup = errors.New("the socket could not be set up for the trick")

// Strategy is the whole of what a flow past the tunnel is written with.
type Strategy struct {
	TLS      Stream   `json:"tls"`
	HTTP     Stream   `json:"http"`
	Datagram Datagram `json:"datagram"`

	// The largest segment a connection may send, set on the socket before it
	// exists (see [SetMaxSegment]). Zero leaves the path to decide.
	MaxSegment int `json:"maxSegment,omitempty"`

	// Whether a QUIC flow of this name is dropped so the application falls back
	// to TCP, where a handshake can be cut and faked. The classifier reads it.
	BlockQUIC bool `json:"blockQuic,omitempty"`
}

// ParseStrategy reads the strategy out of the policy document. An unreadable
// one is an error, as an empty strategy would show the bypass on and do nothing.
func ParseStrategy(document json.RawMessage) (Strategy, error) {
	var strategy Strategy
	if len(document) == 0 {
		return Strategy{}, nil
	}
	if err := json.Unmarshal(document, &strategy); err != nil {
		return Strategy{}, err
	}
	return strategy, nil
}

// Empty answers whether nothing would be done to anything, so the flow can take
// the ordinary path with no wrapper.
func (s Strategy) Empty() bool {
	return s.TLS.Empty() && s.HTTP.Empty() && s.Datagram.Empty() && s.MaxSegment <= 0
}

// TouchesPayload answers whether anything is done to what an application
// writes, which decides whether a connection needs a wrapper. The largest
// segment is set on the socket and does not count.
func (s Strategy) TouchesPayload() bool {
	return !s.TLS.Empty() || !s.HTTP.Empty()
}

// For answers which half of the strategy applies to a payload.
func (s Strategy) For(payload Payload) Stream {
	switch payload {
	case PayloadTLS:
		return s.TLS
	case PayloadHTTP:
		return s.HTTP
	default:
		return Stream{}
	}
}

// Stream is what happens to the first payload of a connection.
type Stream struct {
	// Where the payload is cut into segments. Empty means it is not.
	Split []Marker `json:"split,omitempty"`

	// Where the handshake is cut into TLS records, before the cut above. A censor
	// that reassembles the stream but reads one record at a time is blind to it.
	// TLS only.
	Records []Marker `json:"records,omitempty"`

	// Whether every segment but the last is sent with the hop limit below, so it
	// dies before the server and arrives on retransmission after the later
	// segments, and the censor reads the stream in an order the server never sees.
	Disorder bool `json:"disorder,omitempty"`

	// An out-of-band byte after the first segment. A censor that honours the
	// urgent pointer reads the stream one byte out of step with the server.
	OutOfBand bool `json:"outOfBand,omitempty"`

	// The byte itself. Zero is what zapret sends and a censor least likely
	// treats as text.
	OutOfBandByte byte `json:"outOfBandByte,omitempty"`

	// How far the sacrificial segments travel. One hop dies at the first router,
	// a censor sitting deeper needs a larger number.
	Hops int `json:"hops,omitempty"`

	// Whether the first segment goes out as a decoy: bytes the censor reads and
	// the server never does, as the retransmission carries the real payload. It
	// needs a split position, and the name must lie inside that segment.
	Fake bool `json:"fake,omitempty"`

	// How far the decoy travels, the inverse of [Hops]: a decoy has to pass the
	// censor and die before the server.
	FakeHops int `json:"fakeHops,omitempty"`

	// The name written into the decoy. Empty is a scrambled name, which defeats a
	// box holding a block list, a name is for a box that passes what it
	// recognises. A name of another length has the handshake rebuilt around it.
	FakeName string `json:"fakeName,omitempty"`

	// Whether the decoy's random and session id are filled afresh, so a box that
	// remembers a handshake by its bytes does not match the retransmission. It
	// rebuilds the handshake, so it works only where the decoy is the whole of it.
	FakeRandomize bool `json:"fakeRandomize,omitempty"`

	// How many more times the censor sees the decoy, by leaving it to the kernel
	// for that many retransmissions. It helps against a box that does not read
	// every packet and costs a retransmission timeout each.
	FakeRepeats int `json:"fakeRepeats,omitempty"`

	// A pause between segments, for boxes that reassemble only within a window.
	// Paid on every handshake, so off by default.
	DelayMillis int `json:"delayMillis,omitempty"`

	// The byte written over the minor version of the first TLS record header, zero
	// leaves it. A box that recognises TLS by the exact `16 03 01` stops doing so,
	// and the server ignores the record version. TLS only.
	TLSMinor byte `json:"tlsMinor,omitempty"`

	// Whether sacrificial segments go out with the last byte poisoned and urgent,
	// the real byte re-sent after, for a box reading urgent data inline. With
	// [Disorder] it also uses the low hop limit (byedpi disoob).
	OutOfBandData bool `json:"outOfBandData,omitempty"`
}

// Empty answers whether this half of the strategy would do anything at all.
func (s Stream) Empty() bool {
	return len(s.Split) == 0 && len(s.Records) == 0 &&
		!s.Disorder && !s.OutOfBand && !s.OutOfBandData && !s.Fake &&
		s.TLSMinor == 0
}

// The numbers of a strategy are bounded where they are used, as a set reaches
// here from several sources and must not flood datagrams or stall a handshake.
const (
	maxHops            = 255
	maxPauses          = time.Second
	maxDatagramRepeats = 16
	maxDatagramLength  = 1500
	// Each repeat is one retransmission timeout before the real bytes go.
	maxFakeRepeats = 4
)

// pause is the wait after each of [gaps] segments: the one asked for, shared
// out where together they would pass [maxPauses].
func (s Stream) pause(gaps int) time.Duration {
	if s.DelayMillis <= 0 || gaps <= 0 {
		return 0
	}
	return min(time.Duration(s.DelayMillis)*time.Millisecond, maxPauses/time.Duration(gaps))
}

// hops is the hop limit the sacrificial segments go out with. The default of one
// dies at the first router, where a transparent censor almost never is, so a
// disorder strategy usually names its own number.
func (s Stream) hops() int {
	if s.Hops <= 0 {
		return 1
	}
	return min(s.Hops, maxHops)
}

// fakeHops is how far a decoy travels. Its default reaches the censor, as a
// decoy that died at the first router was read by nobody.
func (s Stream) fakeHops() int {
	if s.FakeHops <= 0 {
		return defaultFakeHops
	}
	return min(s.FakeHops, maxHops)
}

func (s Stream) fakeRepeats() int { return min(max(s.FakeRepeats, 0), maxFakeRepeats) }
