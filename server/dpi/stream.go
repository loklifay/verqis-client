package dpi

import (
	"errors"
	"sort"
	"time"
)

// Transport is what a strategy writes through: an ordinary socket, plus the
// two things a socket can still do that a plain Write cannot.
type Transport interface {
	Write(payload []byte) (int, error)

	// WriteWithHops sends one segment at a lowered hop limit and restores it before any retransmission.
	WriteWithHops(payload []byte, hops int) (int, error)

	// WriteOutOfBand sends a single byte of out-of-band data.
	WriteOutOfBand(value byte) error

	// WriteOutOfBandSegment sends [segment] with its last byte poisoned and urgent, which the caller re-sends.
	WriteOutOfBandSegment(segment []byte, hops int) (int, error)

	// WriteFake sends [decoy] at [hops] and leaves [real], of the same length, to be retransmitted.
	WriteFake(decoy []byte, real []byte, hops int, repeats int) (int, error)
}

// Apply writes one payload the way the strategy says to. The count is in bytes
// of [payload], not of the wire, which record headers enlarge.
func (s Stream) Apply(out Transport, payload []byte, name string, kind Payload) (int, error) {
	written, _, err := s.apply(out, payload, name, kind)
	return written, err
}

// apply is [Stream.Apply] naming the first step this payload could not take.
func (s Stream) apply(out Transport, payload []byte, name string, kind Payload) (int, Shortfall, error) {
	if s.Empty() || len(payload) == 0 {
		written, err := out.Write(payload)
		return written, ShortNone, err
	}
	short := ShortNone
	fallShort := func(reason Shortfall) {
		if short == ShortNone {
			short = reason
		}
	}

	name = nameOnTheWire(payload, name, kind)
	body := payload
	if kind == PayloadTLS && s.TLSMinor != 0 && len(body) >= recordHeader {
		body = append([]byte(nil), body...)
		body[2] = s.TLSMinor
	}
	// A rebuilt decoy is made before reframing, as the rebuild reads a single record.
	var decoy []byte
	decoyAligned := false
	if s.Fake {
		decoy, decoyAligned, _ = decoyOf(body, name, s.FakeName, s.FakeRandomize)
		switch {
		case decoy == nil:
			fallShort(ShortName)
		case decoyAligned && s.rebuilds(name):
			fallShort(ShortRebuild)
		}
	}
	nameAt := indexFold(body, name)
	if kind == PayloadTLS && len(s.Records) > 0 {
		boundaries := resolveAll(s.Records, body, name)
		if len(boundaries) < len(s.Records) {
			fallShort(ShortPosition)
		}
		reframed, added, ok := splitRecords(body, boundaries)
		if !ok {
			fallShort(ShortRecords)
		} else {
			body = reframed
			if nameAt >= 0 {
				nameAt = shiftedBy(nameAt, added)
			}
			switch {
			case decoy == nil:
			case decoyAligned:
				decoy, decoyAligned, _ = decoyOf(body, name, s.FakeName, s.FakeRandomize)
			default:
				decoy, _, _ = splitRecords(decoy, boundaries)
			}
		}
	}

	splits := resolveAll(s.Split, body, name)
	if len(splits) < len(s.Split) {
		fallShort(ShortPosition)
	}
	segments := cut(body, splits)
	if len(segments) < 2 && (s.OutOfBand || s.OutOfBandData || s.Disorder) {
		fallShort(ShortPosition)
	}
	fakeAt := s.fakeSegment(segments, nameAt, len(name), decoy, decoyAligned)
	if decoy != nil && fakeAt < 0 {
		fallShort(ShortSegment)
	}
	pause := s.pause(len(segments) - 1)
	written := 0
	offset := 0

	for index, segment := range segments {
		last := index == len(segments)-1

		count, err := s.writeSegment(out, segment, decoy, offset, index == fakeAt, last)
		if count == 0 && errors.Is(err, errSocketSetup) {
			fallShort(ShortSocket)
			count, err = out.Write(segment)
		}
		written += count
		offset += len(segment)
		if err != nil {
			return min(written, len(payload)), short, err
		}

		if s.OutOfBand && index == 0 && !last {
			if err := out.WriteOutOfBand(s.OutOfBandByte); err != nil {
				return min(written, len(payload)), short, err
			}
		}
		if pause > 0 && !last {
			if err := waitOn(out, pause); err != nil {
				return min(written, len(payload)), short, err
			}
		}
	}
	return min(written, len(payload)), short, nil
}

// waiter is a transport whose pause between segments ends when the flow closes.
type waiter interface {
	Wait(pause time.Duration) error
}

func waitOn(out Transport, pause time.Duration) error {
	if waiting, ok := out.(waiter); ok {
		return waiting.Wait(pause)
	}
	time.Sleep(pause)
	return nil
}

// rebuilds answers whether the decoy asked for is a hello rebuilt rather than
// one edited in place, as [decoyOf] decides.
func (s Stream) rebuilds(name string) bool {
	return (s.FakeName != "" && len(s.FakeName) != len(name)) || s.FakeRandomize
}

// nameOnTheWire is the name positions are measured from: the classified one, else
// the handshake's own. Under ECH the outer hello names the provider's front.
func nameOnTheWire(payload []byte, name string, kind Payload) string {
	if kind != PayloadTLS || nameIn(payload, name) != nil {
		return name
	}
	hello, ok := parseClientHello(payload)
	if !ok {
		return name
	}
	sni := hello.find(tlsServerName)
	if sni == nil {
		return name
	}
	if host, ok := hostInSNI(sni.value); ok && host != "" {
		return host
	}
	return name
}

// fakeSegment answers which segment goes out as the decoy, or -1. It must hold
// the whole name starting at [at] and not be the last, a rebuilt decoy only
// fits the front one.
func (s Stream) fakeSegment(segments [][]byte, at, length int, decoy []byte, aligned bool) int {
	if decoy == nil || length == 0 || at < 0 {
		return -1
	}

	offset := 0
	for index, segment := range segments {
		start, end := offset, offset+len(segment)
		offset = end
		if index == len(segments)-1 {
			continue
		}
		if aligned {
			if start <= at && at+length <= end {
				return index
			}
			continue
		}
		if start == 0 && at < end {
			return index
		}
	}
	return -1
}

// writeSegment sends one segment as a decoy, sacrificed to the hop limit, or
// plainly. The last segment is always plain, so something arrives the first
// time. [fake] is set on the segment [fakeSegment] chose.
func (s Stream) writeSegment(
	out Transport,
	segment []byte,
	decoy []byte,
	offset int,
	fake bool,
	last bool,
) (int, error) {
	if last {
		return out.Write(segment)
	}
	if fake {
		return out.WriteFake(decoy[offset:offset+len(segment)], segment, s.fakeHops(), s.fakeRepeats())
	}
	if s.OutOfBandData {
		hops := 0
		if s.Disorder {
			hops = s.hops()
		}
		count, err := out.WriteOutOfBandSegment(segment, hops)
		if err != nil {
			return count, err
		}
		tail, err := out.Write(segment[len(segment)-1:])
		return count + tail, err
	}
	if s.Disorder {
		return out.WriteWithHops(segment, s.hops())
	}
	return out.Write(segment)
}

// resolveAll turns the markers of a strategy into offsets into these bytes,
// dropping the ones this payload has no answer for.
func resolveAll(markers []Marker, payload []byte, name string) []int {
	positions := make([]int, 0, len(markers))
	for _, marker := range markers {
		if position, ok := marker.Resolve(payload, name); ok {
			positions = append(positions, position)
		}
	}
	return positions
}

// cut splits the payload at the given offsets, sorted and without repeats, as
// two markers can land on the same byte.
func cut(body []byte, at []int) [][]byte {
	if len(at) == 0 {
		return [][]byte{body}
	}
	sort.Ints(at)

	segments := make([][]byte, 0, len(at)+1)
	start := 0
	for _, position := range at {
		if position <= start || position >= len(body) {
			continue
		}
		segments = append(segments, body[start:position])
		start = position
	}
	return append(segments, body[start:])
}
