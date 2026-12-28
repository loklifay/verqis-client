// Package rulelist reads the names and zones of a rule list kept in a file named
// by the SHA-256 of its bytes. The file is the header line, then `.zone` and
// `=name` entries sorted bytewise and unique, every line ending in LF.
package rulelist

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"math"
	"slices"
	"sort"

	"verqis.local/netkit/nameindex"
)

const header = "#verqis-rule-list 1"

const (
	zoneMark = '.'
	nameMark = '='
)

var (
	ErrMalformed      = errors.New("malformed rule list")
	ErrDigestMismatch = errors.New("rule list digest mismatch")
)

// Set answers lookups by binary search over the file bytes it keeps: the zones
// block, then the names block, each entry found by its offset.
type Set struct {
	data    []byte
	offsets []uint32
	zones   int
}

// Encode writes the canonical file for [names] and [zones], so one list always
// has one digest. Values are made [nameindex.Canonical] and are not checked.
func Encode(names, zones []string) []byte {
	lines := make([]string, 0, len(names)+len(zones))
	for _, zone := range zones {
		lines = append(lines, string(zoneMark)+nameindex.Canonical(zone))
	}
	for _, name := range names {
		lines = append(lines, string(nameMark)+nameindex.Canonical(name))
	}
	slices.Sort(lines)
	lines = slices.Compact(lines)
	var out bytes.Buffer
	out.WriteString(header + "\n")
	for _, line := range lines {
		out.WriteString(line)
		out.WriteByte('\n')
	}
	return out.Bytes()
}

// Digest is the name of a list file: the lowercase hex SHA-256 of its bytes.
func Digest(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

// Parse checks [data] and keeps it as the storage of the set, so the caller
// must not change it afterwards.
func Parse(data []byte) (*Set, error) {
	if !bytes.HasPrefix(data, []byte(header+"\n")) {
		return nil, malformed(1, fmt.Sprintf("the first line is not %q", header))
	}
	if uint64(len(data)) > math.MaxUint32 {
		return nil, malformed(1, fmt.Sprintf("%d bytes do not fit 32-bit offsets", len(data)))
	}
	set := &Set{data: data, offsets: make([]uint32, 0, bytes.Count(data, []byte{'\n'})-1)}
	var previous []byte
	line := 1
	for at := len(header) + 1; at < len(data); {
		line++
		length := bytes.IndexByte(data[at:], '\n')
		if length < 0 {
			return nil, malformed(line, "the last line has no line feed")
		}
		entry := data[at : at+length]
		if reason := entryFault(entry); reason != "" {
			return nil, malformed(line, reason)
		}
		if previous != nil && bytes.Compare(entry, previous) <= 0 {
			return nil, malformed(line, fmt.Sprintf("%q does not sort after %q", entry, previous))
		}
		if entry[0] == zoneMark {
			set.zones++
		}
		set.offsets = append(set.offsets, uint32(at))
		previous = entry
		at += length + 1
	}
	return set, nil
}

func malformed(line int, reason string) error {
	return fmt.Errorf("%w: line %d: %s", ErrMalformed, line, reason)
}

// entryFault takes the label characters of punycode names, with underscore,
// which published names carry.
func entryFault(entry []byte) string {
	if len(entry) == 0 {
		return "the line is empty"
	}
	if entry[0] != zoneMark && entry[0] != nameMark {
		return fmt.Sprintf("the line starts with %q, not %q or %q", entry[0], zoneMark, nameMark)
	}
	value := entry[1:]
	if len(value) == 0 {
		return "the value is empty"
	}
	label := 0
	for _, char := range value {
		switch {
		case char == '.':
			if label == 0 {
				return fmt.Sprintf("%q has an empty label", value)
			}
			label = 0
		case 'a' <= char && char <= 'z', '0' <= char && char <= '9', char == '-', char == '_':
			label++
		default:
			return fmt.Sprintf("%q carries the byte %#02x", value, char)
		}
	}
	if label == 0 {
		return fmt.Sprintf("%q has an empty label", value)
	}
	return ""
}

// HasName answers whether the list holds exactly [name], given canonical.
func (s *Set) HasName(name string) bool { return s.holds(s.zones, len(s.offsets), name) }

// HasZone answers whether the list holds [zone] as a zone, given canonical.
func (s *Set) HasZone(zone string) bool { return s.holds(0, s.zones, zone) }

func (s *Set) Len() int { return len(s.offsets) }

func (s *Set) Names() int { return len(s.offsets) - s.zones }

func (s *Set) Zones() int { return s.zones }

func (s *Set) holds(from, to int, value string) bool {
	at := from + sort.Search(to-from, func(index int) bool { return string(s.value(from+index)) >= value })
	return at < to && string(s.value(at)) == value
}

func (s *Set) value(index int) []byte {
	end := len(s.data)
	if index+1 < len(s.offsets) {
		end = int(s.offsets[index+1])
	}
	return s.data[s.offsets[index]+1 : end-1]
}
