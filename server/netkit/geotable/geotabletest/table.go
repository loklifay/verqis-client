// Package geotabletest writes the wire format of `geoip.dat` and `geosite.dat` for tests.
//
// The real table is fetched by the build, so the reader's tests and the classifier's
// build their own. One writer serves both, as a writer of its own could agree with a reader that reads wrongly.
package geotabletest

import (
	"encoding/binary"
	"net/netip"
)

const (
	wireVarint = 0
	wireBytes  = 2
)

// Table is a `GeoIPList` holding the given countries and their prefixes.
func Table(countries map[string][]string) []byte {
	var document []byte
	for code, prefixes := range countries {
		var entry []byte
		entry = append(entry, Field(1, []byte(code))...)
		for _, text := range prefixes {
			prefix := netip.MustParsePrefix(text)
			var cidr []byte
			cidr = append(cidr, Field(1, prefix.Addr().AsSlice())...)
			cidr = append(cidr, Varint(2<<3|wireVarint, uint64(prefix.Bits()))...)
			entry = append(entry, Field(2, cidr)...)
		}
		document = append(document, Field(1, entry)...)
	}
	return document
}

// Domain is one name of a category: its type as v2geo numbers it, its value and its attributes.
type Domain struct {
	Type       uint64
	Value      string
	Attributes []string
}

// Sites is a `GeoSiteList` holding the given categories.
func Sites(categories map[string][]Domain) []byte {
	var document []byte
	for code, domains := range categories {
		entry := Field(1, []byte(code))
		for _, domain := range domains {
			body := append(Varint(1<<3|wireVarint, domain.Type), Field(2, []byte(domain.Value))...)
			for _, attribute := range domain.Attributes {
				body = append(body, Field(3, Field(1, []byte(attribute)))...)
			}
			entry = append(entry, Field(2, body)...)
		}
		document = append(document, Field(1, entry)...)
	}
	return document
}

// Field is one length-delimited protobuf field.
func Field(number int, value []byte) []byte {
	head := Varint(uint64(number<<3|wireBytes), uint64(len(value)))
	return append(head, value...)
}

// Varint is a key and a varint value, which together are one integer field.
func Varint(key uint64, value uint64) []byte {
	buffer := make([]byte, 0, binary.MaxVarintLen64*2)
	buffer = binary.AppendUvarint(buffer, key)
	return binary.AppendUvarint(buffer, value)
}
