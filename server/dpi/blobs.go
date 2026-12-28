package dpi

import _ "embed"

// quicGoogleInitial is a recorded QUIC Initial for www.google.com from zapret2
// (MIT), used as a datagram decoy against a censor that parses the packet.
//
//go:embed blobs/quic_google_initial.bin
var quicGoogleInitial []byte

// namedBlob answers the fixed decoy datagrams a strategy can name instead of
// carrying as hex.
func namedBlob(name string) ([]byte, bool) {
	switch name {
	case "quic", "quicgoogle":
		return quicGoogleInitial, true
	default:
		return nil, false
	}
}
