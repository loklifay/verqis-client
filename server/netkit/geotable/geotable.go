// Package geotable reads the tables of countries and name categories the XRay core ships, for the desktop service
// and the Android router. The files are the protobuf `GeoIPList` and `GeoSiteList` of
// v2geo, read by hand as the router does not link the core's protobuf.
//
//	GeoIPList { repeated GeoIP entry = 1 }
//	GeoIP     { string code = 1; repeated CIDR cidr = 2; bool reverse_match = 3 }
//	CIDR      { bytes ip = 1; uint32 prefix = 2 }
//
//	GeoSiteList { repeated GeoSite entry = 1 }
//	GeoSite     { string code = 1; repeated Domain domain = 2 }
//	Domain      { Type type = 1; string value = 2; repeated Attribute attribute = 3 }
//	Attribute   { string key = 1 }
package geotable

import (
	"encoding/binary"
	"errors"
	"fmt"
	"net/netip"
	"strings"
)

const (
	wireVarint  = 0
	wireFixed64 = 1
	wireBytes   = 2
	wireFixed32 = 5
)

var errTruncated = errors.New("the geo table is truncated")

// Countries answers the prefixes of every entry whose code, lowered, [wanted] holds, by that lowered code. Entries
// repeating a code add up, a code the table lacks is no error. A wanted entry that matches in reverse is refused, as it
// would route the wrong half of the internet, and a prefix longer than its family is dropped.
func Countries(data []byte, wanted map[string]bool) (map[string][]netip.Prefix, error) {
	found := map[string][]netip.Prefix{}
	if len(wanted) == 0 {
		return found, nil
	}
	err := eachField(data, func(number, wire int, value []byte, _ uint64) error {
		if number != 1 || wire != wireBytes {
			return nil
		}
		code, prefixes, err := readCountry(value, wanted)
		if err != nil || code == "" {
			return err
		}
		found[code] = append(found[code], prefixes...)
		return nil
	})
	if err != nil {
		return nil, err
	}
	return found, nil
}

// readCountry returns the prefixes of one `GeoIP` message, and an empty code
// for a country nothing asked about. Fields arrive in any order and a repeated scalar keeps its
// last value, so the code and the reverse flag are settled before any prefix is read.
func readCountry(data []byte, wanted map[string]bool) (string, []netip.Prefix, error) {
	var code string
	reverse := false
	err := eachField(data, func(number, wire int, value []byte, scalar uint64) error {
		switch {
		case number == 1 && wire == wireBytes:
			code = strings.ToLower(string(value))
		case number == 3 && wire == wireVarint:
			reverse = scalar != 0
		}
		return nil
	})
	if err != nil || !wanted[code] {
		return "", nil, err
	}
	if reverse {
		return "", nil, fmt.Errorf("the geoip entry %q matches in reverse", code)
	}

	var prefixes []netip.Prefix
	err = eachField(data, func(number, wire int, value []byte, _ uint64) error {
		if number != 2 || wire != wireBytes {
			return nil
		}
		prefix, ok, err := readPrefix(value)
		if ok {
			prefixes = append(prefixes, prefix)
		}
		return err
	})
	if err != nil {
		return "", nil, err
	}
	return code, prefixes, nil
}

func readPrefix(data []byte) (netip.Prefix, bool, error) {
	var raw []byte
	bits := -1
	err := eachField(data, func(number, wire int, value []byte, scalar uint64) error {
		switch {
		case number == 1 && wire == wireBytes:
			raw = value
		case number == 2 && wire == wireVarint:
			bits = int(min(scalar, 255))
		}
		return nil
	})
	if err != nil {
		return netip.Prefix{}, false, err
	}
	address, ok := netip.AddrFromSlice(raw)
	if !ok {
		return netip.Prefix{}, false, nil
	}
	address = address.Unmap()
	if bits < 0 || bits > address.BitLen() {
		return netip.Prefix{}, false, nil
	}
	return netip.PrefixFrom(address, bits).Masked(), true, nil
}

// eachField walks a protobuf message, handing every field to [visit] and
// skipping by length what it does not claim, which keeps a field added
// upstream from breaking the read.
func eachField(data []byte, visit func(number, wire int, value []byte, scalar uint64) error) error {
	for len(data) > 0 {
		key, read := binary.Uvarint(data)
		if read <= 0 {
			return errTruncated
		}
		data = data[read:]
		number, wire := int(key>>3), int(key&7)

		switch wire {
		case wireVarint:
			value, read := binary.Uvarint(data)
			if read <= 0 {
				return errTruncated
			}
			if err := visit(number, wire, nil, value); err != nil {
				return err
			}
			data = data[read:]
		case wireBytes:
			length, read := binary.Uvarint(data)
			if read <= 0 || uint64(len(data[read:])) < length {
				return errTruncated
			}
			value := data[read : read+int(length)]
			if err := visit(number, wire, value, 0); err != nil {
				return err
			}
			data = data[read+int(length):]
		case wireFixed64:
			if len(data) < 8 {
				return errTruncated
			}
			data = data[8:]
		case wireFixed32:
			if len(data) < 4 {
				return errTruncated
			}
			data = data[4:]
		default:
			return fmt.Errorf("the geo table carries an unknown field type %d", wire)
		}
	}
	return nil
}
