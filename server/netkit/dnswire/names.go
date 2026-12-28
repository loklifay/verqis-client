package dnswire

import (
	"strconv"
	"strings"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/nameindex"
)

// IsCanary matches the name a browser asks before turning DNS-over-HTTPS on,
// and the names under it: NXDOMAIN there leaves the browser's own resolver off.
func IsCanary(name string) bool { return within(name, "use-application-dns.net") }

// IsOnion matches the onion zone and its names, which a Tor client on the
// server answers only when it sees the query inside the tunnel.
func IsOnion(name string) bool { return within(name, "onion") }

// InTheOpen is the zones a server catches only in a plain query inside the
// tunnel: the onion zone always, and the ones a session names, each with the
// names under it. The zero value holds the onion zone alone.
type InTheOpen struct {
	zones []string
}

// NewInTheOpen reads [zones] the way a question's name is read.
func NewInTheOpen(zones []string) InTheOpen {
	kept := make([]string, 0, len(zones))
	for _, zone := range zones {
		if canonical := nameindex.Canonical(zone); canonical != "" {
			kept = append(kept, canonical)
		}
	}
	return InTheOpen{zones: kept}
}

// Has matches [name] in one of the zones or under it.
func (o InTheOpen) Has(name string) bool {
	canonical := nameindex.Canonical(name)
	if under(canonical, "onion") {
		return true
	}
	for _, zone := range o.zones {
		if under(canonical, zone) {
			return true
		}
	}
	return false
}

// Site is the name the rules are asked about for a question of [kind] under [name]: an
// HTTPS record for a port of its own stands at `_8443._https.example.com` (RFC 9460 §9.1).
func Site(name string, kind dnsmessage.Type) string {
	labelled, service := strings.CutPrefix(name, "_")
	if kind != dnsmessage.TypeHTTPS || !service {
		return name
	}
	port, rest, _ := strings.Cut(labelled, ".")
	scheme, site, _ := strings.Cut(rest, ".")
	number, err := strconv.ParseUint(port, 10, 16)
	if err != nil || number == 0 || !strings.EqualFold(scheme, "_https") || nameindex.Canonical(site) == "" {
		return name
	}
	return site
}

func within(name, zone string) bool { return under(nameindex.Canonical(name), zone) }

func under(canonical, zone string) bool {
	return canonical == zone || strings.HasSuffix(canonical, "."+zone)
}
