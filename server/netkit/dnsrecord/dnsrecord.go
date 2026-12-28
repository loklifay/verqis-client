// Package dnsrecord answers a name with the addresses a profile wrote for it,
// the same way in the desktop service's resolver and the Android router's.
package dnsrecord

import (
	"errors"
	"net/netip"
	"strings"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/nameindex"
)

// TTL is the lifetime of an own answer in seconds. A system's cache outlives the
// profile the record belongs to by no more than this.
const TTL = 30

// The types of RFC 9460, which carry addresses of their own.
const (
	typeSVCB  = dnsmessage.Type(64)
	typeHTTPS = dnsmessage.TypeHTTPS
)

// Record is one name of the session config. A family left empty is answered with no records.
type Record struct {
	Name string `json:"name"`
	IPv4 string `json:"ipv4,omitempty"`
	IPv6 string `json:"ipv6,omitempty"`
}

type addresses struct {
	v4, v6 netip.Addr
}

// Records are the names answered without asking anyone. The zero value answers none.
type Records struct {
	names map[string]addresses
}

// New keeps the first record of each name. One without a readable address or
// under a [Reserved] name is left out, as an empty answer would only hide the name.
func New(list []Record) Records {
	names := make(map[string]addresses, len(list))
	for _, record := range list {
		name := nameindex.Canonical(record.Name)
		if _, taken := names[name]; taken || name == "" || Reserved(name) {
			continue
		}
		v4, _ := netip.ParseAddr(record.IPv4)
		v6, _ := netip.ParseAddr(record.IPv6)
		if !v4.Is4() {
			v4 = netip.Addr{}
		}
		if !v6.Is6() || v6.Is4In6() || v6.Zone() != "" {
			v6 = netip.Addr{}
		}
		if v4.IsValid() || v6.IsValid() {
			names[name] = addresses{v4: v4, v6: v6}
		}
	}
	if len(names) == 0 {
		return Records{}
	}
	return Records{names: names}
}

// Reserved answers whether [name] has an answerer of its own that no record replaces:
// the device itself, mDNS, Tor, the reverse zones and the canary of the browsers.
func Reserved(name string) bool {
	canonical := nameindex.Canonical(name)
	if dnswire.IsCanary(canonical) || dnswire.IsOnion(canonical) {
		return true
	}
	if under(canonical, "home.arpa") {
		return false
	}
	return under(canonical, "localhost") || under(canonical, "local") || under(canonical, "arpa")
}

func under(canonical, zone string) bool {
	return canonical == zone || strings.HasSuffix(canonical, "."+zone)
}

func (r Records) Empty() bool { return len(r.names) == 0 }

// Named answers the record a question falls under. A service question is asked under labels
// of its own (`_8443._https.example.com`), and one about a recorded name belongs to the record too.
func (r Records) Named(name string, kind dnsmessage.Type) (string, bool) {
	if len(r.names) == 0 {
		return "", false
	}
	canonical := nameindex.Canonical(name)
	_, found := r.names[canonical]
	if kind != typeHTTPS && kind != typeSVCB {
		return canonical, found
	}
	for !found && strings.HasPrefix(canonical, "_") {
		_, rest, labelled := strings.Cut(canonical, ".")
		if !labelled {
			break
		}
		canonical = rest
		_, found = r.names[canonical]
	}
	return canonical, found
}

// Answer is the whole response to [query], nil when no record is about it. Every type but the
// recorded addresses is answered with no records, so nothing leads around them or leaves the device.
func (r Records) Answer(query []byte) []byte {
	return dnswire.Respond(query, func(builder *dnsmessage.Builder, question dnsmessage.Question) error {
		name, found := r.Named(question.Name.String(), question.Type)
		if !found {
			return errUnrecorded
		}
		if question.Class != dnsmessage.ClassINET {
			return nil
		}
		resource := dnsmessage.ResourceHeader{Name: question.Name, Class: question.Class, TTL: TTL}
		recorded := r.names[name]
		switch {
		case question.Type == dnsmessage.TypeA && recorded.v4.IsValid():
			return builder.AResource(resource, dnsmessage.AResource{A: recorded.v4.As4()})
		case question.Type == dnsmessage.TypeAAAA && recorded.v6.IsValid():
			return builder.AAAAResource(resource, dnsmessage.AAAAResource{AAAA: recorded.v6.As16()})
		}
		return nil
	})
}

var errUnrecorded = errors.New("dnsrecord: no record is about the question")
