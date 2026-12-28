package dpi

import (
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// Landmark is what a position is measured from.
//
// The set is zapret2's minus the ones that need the handshake dissected. Every
// landmark is found by looking for the name the flow was classified by.
type Landmark uint8

const (
	// LandmarkAbsolute is a plain number: from the start of the payload, or
	// from its end when the offset is negative.
	LandmarkAbsolute Landmark = iota

	// LandmarkHost is where the name itself begins — inside the server name
	// extension of a TLS handshake, inside the `Host` header of an HTTP
	// request.
	LandmarkHost

	// LandmarkEndHost is the byte after the name.
	LandmarkEndHost

	// LandmarkSLD is where the second level domain begins: `example` of
	// `www.example.com`.
	LandmarkSLD

	// LandmarkMidSLD is the middle of it, where most published strategies cut.
	LandmarkMidSLD

	// LandmarkMethod is the start of an HTTP request line, the start of the
	// payload, kept so zapret2 strategies can be typed in as written.
	LandmarkMethod
)

var landmarkNames = map[string]Landmark{
	"host":    LandmarkHost,
	"endhost": LandmarkEndHost,
	"sld":     LandmarkSLD,
	"midsld":  LandmarkMidSLD,
	"method":  LandmarkMethod,
}

func (l Landmark) String() string {
	for name, landmark := range landmarkNames {
		if landmark == l {
			return name
		}
	}
	return ""
}

// Marker is one position in the payload, written the way zapret2 writes it: a
// number, or a landmark with an offset — `midsld`, `host+1`, `method+2`,
// `endhost-4`.
type Marker struct {
	Landmark Landmark
	Offset   int
}

var errBadMarker = errors.New("a split position is not a number and not a known landmark")

// ParseMarker reads one position.
func ParseMarker(text string) (Marker, error) {
	text = strings.TrimSpace(strings.ToLower(text))
	if text == "" {
		return Marker{}, errBadMarker
	}

	name, offset := text, 0
	if cut := strings.LastIndexAny(text[1:], "+-"); cut >= 0 {
		cut++
		value, err := strconv.Atoi(text[cut:])
		if err != nil {
			return Marker{}, fmt.Errorf("%w: %q", errBadMarker, text)
		}
		name, offset = text[:cut], value
	}

	if landmark, known := landmarkNames[name]; known {
		return Marker{Landmark: landmark, Offset: offset}, nil
	}
	if value, err := strconv.Atoi(text); err == nil {
		return Marker{Landmark: LandmarkAbsolute, Offset: value}, nil
	}
	return Marker{}, fmt.Errorf("%w: %q", errBadMarker, text)
}

func (m Marker) String() string {
	if m.Landmark == LandmarkAbsolute {
		return strconv.Itoa(m.Offset)
	}
	if m.Offset == 0 {
		return m.Landmark.String()
	}
	return fmt.Sprintf("%s%+d", m.Landmark.String(), m.Offset)
}

func (m *Marker) UnmarshalJSON(data []byte) error {
	// A bare number is accepted beside its string form.
	var number int
	if err := json.Unmarshal(data, &number); err == nil {
		*m = Marker{Landmark: LandmarkAbsolute, Offset: number}
		return nil
	}
	var text string
	if err := json.Unmarshal(data, &text); err != nil {
		return err
	}
	parsed, err := ParseMarker(text)
	if err != nil {
		return err
	}
	*m = parsed
	return nil
}

func (m Marker) MarshalJSON() ([]byte, error) {
	return json.Marshal(m.String())
}

// Resolve turns a marker into an offset into the payload. The second result is
// false for a position the payload has no answer for, which is dropped and not
// clamped.
func (m Marker) Resolve(payload []byte, name string) (int, bool) {
	if m.Landmark == LandmarkAbsolute {
		position := m.Offset
		if position < 0 {
			position += len(payload)
		}
		return position, position > 0 && position < len(payload)
	}
	if m.Landmark == LandmarkMethod {
		position := m.Offset
		return position, position > 0 && position < len(payload)
	}

	at := nameIn(payload, name)
	if at == nil {
		return 0, false
	}

	position := at[0]
	switch m.Landmark {
	case LandmarkEndHost:
		position = at[len(name)]
	case LandmarkSLD, LandmarkMidSLD:
		offset, length := secondLevel(name)
		if m.Landmark == LandmarkMidSLD {
			offset += length / 2
		}
		position = at[offset]
	}
	position += m.Offset
	return position, position > 0 && position < len(payload)
}

// nameIn answers where in [payload] each byte of [name] lies, with one more
// entry for the place just past it, or nil. The name is searched for, not
// parsed, so a payload the TLS parser refuses still works.
func nameIn(payload []byte, name string) []int {
	if name == "" || len(payload) == 0 {
		return nil
	}
	if payload[0] == recordHandshake {
		return nameInHandshake(payload, name)
	}
	start := -1
	if value := hostValue(payload); value >= 0 && value+len(name) <= len(payload) &&
		indexFold(payload[value:value+len(name)], name) == 0 {
		start = value
	} else {
		start = indexFold(payload, name)
	}
	if start < 0 {
		return nil
	}
	at := make([]int, len(name)+1)
	for index := range at {
		at[index] = start + index
	}
	return at
}

// nameInHandshake finds the name in the handshake bytes the records carry and
// maps it back past their headers.
func nameInHandshake(payload []byte, name string) []int {
	var handshake []byte
	var origin []int
	for at := 0; len(payload)-at >= recordHeader && payload[at] == recordHandshake; {
		start := at + recordHeader
		end := min(start+int(binary.BigEndian.Uint16(payload[at+3:start])), len(payload))
		handshake = append(handshake, payload[start:end]...)
		for offset := start; offset < end; offset++ {
			origin = append(origin, offset)
		}
		at = end
	}
	start := indexFold(handshake, name)
	if start < 0 {
		return nil
	}
	at := make([]int, len(name)+1)
	for index := range name {
		at[index] = origin[start+index]
	}
	at[len(name)] = at[len(name)-1] + 1
	return at
}

// hostValue is where the value of the `Host` header of a request head starts,
// or -1 where it has none.
func hostValue(payload []byte) int {
	const field = "\r\nhost:"
	at := indexFold(payload, field)
	if at < 0 {
		return -1
	}
	at += len(field)
	for at < len(payload) && (payload[at] == ' ' || payload[at] == '\t') {
		at++
	}
	return at
}

// secondLevel answers where the second level domain sits inside a name and how
// long it is: `example` of `www.example.com`, counted from the right by dots
// as zapret does, without a public suffix list.
func secondLevel(name string) (int, int) {
	last := strings.LastIndexByte(name, '.')
	if last < 0 {
		return 0, len(name)
	}
	start := strings.LastIndexByte(name[:last], '.') + 1
	return start, last - start
}

// indexFold is a case-insensitive search for ASCII, as a rule name is lowercased
// and a `Host` header keeps the case of its writer.
func indexFold(haystack []byte, needle string) int {
	if len(needle) == 0 || len(needle) > len(haystack) {
		return -1
	}
	for start := 0; start+len(needle) <= len(haystack); start++ {
		matched := true
		for index := 0; index < len(needle); index++ {
			if lower(haystack[start+index]) != lower(needle[index]) {
				matched = false
				break
			}
		}
		if matched {
			return start
		}
	}
	return -1
}

func lower(character byte) byte {
	if character >= 'A' && character <= 'Z' {
		return character + ('a' - 'A')
	}
	return character
}
