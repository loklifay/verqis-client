package dpi

import (
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"time"

	"verqis.local/dpiprobe"
)

// How long the handshake is waited for, so a blocked one does not eat the
// per-candidate budget the body read needs.
const handshakeTimeout = 5 * time.Second

// ShortfallError is a candidate whose handshake went out without all of it.
type ShortfallError struct{ Short Shortfall }

func (e ShortfallError) Error() string {
	return fmt.Sprintf("the strategy was not applied in full: %s", e.Short)
}

// Dial opens the connection a probe runs over, the ordinary dialer of the
// process and not a tunnel, as the probe asks what this network does.
type Dial func(ctx context.Context, network, address string) (net.Conn, error)

// Try opens a connection to [address], writes the handshake for [name] through
// a strategy, and reads the page past the freeze ([dpiprobe.ReadPastFreeze]).
// [config] is for a test, nil verifies the certificate.
func Try(
	ctx context.Context,
	dial Dial,
	address string,
	name string,
	strategy Strategy,
	config *tls.Config,
) (time.Duration, dpiprobe.Reply, error) {
	started := time.Now()

	connection, err := dial(ctx, "tcp", address)
	if err != nil {
		return 0, dpiprobe.Reply{}, err
	}
	defer connection.Close()

	handshakeBy := time.Now().Add(handshakeTimeout)
	if deadline, ok := ctx.Deadline(); ok && deadline.Before(handshakeBy) {
		handshakeBy = deadline
	}
	if err := connection.SetDeadline(handshakeBy); err != nil {
		return 0, dpiprobe.Reply{}, err
	}

	if config == nil {
		config = &tls.Config{MinVersion: tls.VersionTLS12}
	} else {
		config = config.Clone()
	}
	if config.ServerName == "" {
		config.ServerName = name
	}

	var counts Counts
	client, err := dpiprobe.HandshakeAsBrowser(ctx, NewConn(connection, strategy, name, nil, &counts), config)
	if err != nil {
		return 0, dpiprobe.Reply{}, err
	}
	defer client.Close()
	// A lesser strategy or none at all must not be recommended as the full one.
	switch tally := counts.Read(); {
	case tally.Short > 0:
		return 0, dpiprobe.Reply{}, ShortfallError{tally.LastShort}
	case tally.Treated == 0 && !strategy.Empty():
		return 0, dpiprobe.Reply{}, ShortfallError{ShortUnapplied}
	}

	reply, err := dpiprobe.ReadPastFreezeAsBrowser(ctx, client, name)
	if err != nil {
		return 0, reply, err
	}
	return time.Since(started), reply, nil
}
