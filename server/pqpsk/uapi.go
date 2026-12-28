package pqpsk

import (
	"bufio"
	"fmt"
	"net/netip"
	"strconv"
	"strings"
	"time"
)

// Peer is one peer as a `get=1` answer lists it.
type Peer struct {
	PublicKey     Key
	PresharedKey  Key
	AllowedIPs    []netip.Prefix
	Endpoint      netip.AddrPort
	LastHandshake time.Time
	ReceivedBytes uint64
	SentBytes     uint64
}

// ParsePeers reads one answer to `get=1` up to the blank line that ends it,
// leaving whatever follows for the next command on the same connection.
func ParsePeers(reader *bufio.Reader) ([]Peer, error) {
	var peers []Peer
	var failure error
	for {
		line, err := reader.ReadString('\n')
		if err != nil {
			return nil, err
		}
		line = strings.TrimRight(line, "\r\n")
		if line == "" {
			if failure != nil {
				return nil, failure
			}
			return peers, nil
		}
		key, value, found := strings.Cut(line, "=")
		if !found {
			continue
		}
		if key == "public_key" {
			public, err := ParseHexKey(value)
			if err != nil {
				failure = fmt.Errorf("pqpsk: uapi public_key: %w", err)
				continue
			}
			peers = append(peers, Peer{PublicKey: public})
			continue
		}
		if key == "errno" {
			if value != "0" {
				failure = fmt.Errorf("pqpsk: uapi returned errno %s", value)
			}
			continue
		}
		if len(peers) == 0 {
			continue
		}
		peer := &peers[len(peers)-1]
		switch key {
		case "preshared_key":
			if preshared, err := ParseHexKey(value); err == nil {
				peer.PresharedKey = preshared
			}
		case "allowed_ip":
			if prefix, err := netip.ParsePrefix(value); err == nil {
				peer.AllowedIPs = append(peer.AllowedIPs, prefix)
			}
		case "endpoint":
			peer.Endpoint, _ = netip.ParseAddrPort(value)
		case "rx_bytes":
			peer.ReceivedBytes, _ = strconv.ParseUint(value, 10, 64)
		case "tx_bytes":
			peer.SentBytes, _ = strconv.ParseUint(value, 10, 64)
		case "last_handshake_time_sec":
			if seconds, err := strconv.ParseInt(value, 10, 64); err == nil && seconds > 0 {
				peer.LastHandshake = time.Unix(seconds, int64(peer.LastHandshake.Nanosecond()))
			}
		case "last_handshake_time_nsec":
			if nanoseconds, err := strconv.ParseInt(value, 10, 64); err == nil && !peer.LastHandshake.IsZero() {
				peer.LastHandshake = time.Unix(peer.LastHandshake.Unix(), nanoseconds)
			}
		}
	}
}

// PeerOf is the peer the tunnel accepts packets from address for: the one
// with the longest allowed prefix holding it, as cryptokey routing decides.
// Inside the tunnel the source address is therefore the peer's identity.
func PeerOf(peers []Peer, address netip.Addr) (Peer, bool) {
	address = address.Unmap()
	best, bits := -1, -1
	for index, peer := range peers {
		for _, prefix := range peer.AllowedIPs {
			if prefix.Contains(address) && prefix.Bits() > bits {
				best, bits = index, prefix.Bits()
			}
		}
	}
	if best < 0 {
		return Peer{}, false
	}
	return peers[best], true
}
