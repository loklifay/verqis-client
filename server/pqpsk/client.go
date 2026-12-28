package pqpsk

import (
	"context"
	"errors"
	"fmt"
	"net"
	"strings"
	"time"
)

// State is what a session tells its screen about the exchange.
type State int32

const (
	// StateOff is a session that was not asked to exchange: another protocol,
	// an imported config, a server without the peer.
	StateOff State = 0
	// StateNegotiating is the exchange in flight.
	StateNegotiating State = 1
	// StateActive is a session on the ephemeral key and the derived PSK.
	StateActive State = 2
	// StateFallback is a session that asked, did not get there, and runs on
	// the installation keys it came up with.
	StateFallback State = 3
)

const (
	// How long the offer and its answer may take together.
	offerTimeout = 10 * time.Second

	// How long the client waits for confirmation, less than [pendingTimeout], so it is back on its installation keys first.
	confirmTimeout = 15 * time.Second
)

// Installation is what the session came up with: the keys every later session
// comes up with too.
type Installation struct {
	Private Key
	Server  Key
	PSK     Key
}

// InstallationOf reads the installation keys out of a UAPI configuration
// string: the interface's private key and the first peer with its preshared
// key.
func InstallationOf(configuration string) (Installation, error) {
	var installation Installation
	var private, server bool
	for line := range strings.SplitSeq(configuration, "\n") {
		key, value, found := strings.Cut(strings.TrimSpace(line), "=")
		if !found {
			continue
		}
		switch key {
		case "private_key":
			parsed, err := ParseHexKey(value)
			if err != nil {
				return Installation{}, err
			}
			installation.Private, private = parsed, true
		case "public_key":
			if server {
				return installation, nil
			}
			parsed, err := ParseHexKey(value)
			if err != nil {
				return Installation{}, err
			}
			installation.Server, server = parsed, true
		case "preshared_key":
			if server {
				parsed, err := ParseHexKey(value)
				if err != nil {
					return Installation{}, err
				}
				installation.PSK = parsed
			}
		}
	}
	if !private || !server {
		return Installation{}, errors.New("pqpsk: the configuration names no keys")
	}
	return installation, nil
}

// SwitchLines is the UAPI `set` body that puts the interface on a private
// key and gives the server peer a preshared key, touching nothing else.
func SwitchLines(private, server, psk Key) string {
	return fmt.Sprintf(
		"private_key=%s\npublic_key=%s\nupdate_only=true\npreshared_key=%s\n",
		private.Hex(), server.Hex(), psk.Hex(),
	)
}

// Engine is the running tunnel as the exchange needs it.
type Engine interface {
	// Set applies a UAPI `set` body to the live interface.
	Set(lines string) error
}

// Dial opens a connection to the peer inside the tunnel.
type Dial func(ctx context.Context) (net.Conn, error)

// Negotiate runs the exchange on a tunnel that is up, and answers where the
// session ends up. It never leaves the interface on keys the server did not
// confirm: any failure after the switch puts the installation keys back.
func Negotiate(ctx context.Context, dial Dial, engine Engine, installation Installation) (State, error) {
	dialing, cancel := context.WithTimeout(ctx, offerTimeout)
	defer cancel()
	connection, err := dial(dialing)
	if err != nil {
		return StateFallback, fmt.Errorf("pqpsk: reach the peer: %w", err)
	}
	defer connection.Close()
	stop := context.AfterFunc(ctx, func() { connection.Close() })
	defer stop()

	if err := connection.SetDeadline(time.Now().Add(offerTimeout)); err != nil {
		return StateFallback, err
	}
	proposal, err := Propose(connection, installation.PSK)
	if err != nil {
		return StateFallback, err
	}

	if err := engine.Set(SwitchLines(proposal.Private, installation.Server, proposal.PSK)); err != nil {
		return StateFallback, errors.Join(err, revert(engine, installation))
	}
	if err := connection.SetDeadline(time.Now().Add(confirmTimeout)); err != nil {
		return StateFallback, errors.Join(err, revert(engine, installation))
	}
	if err := Confirm(connection); err != nil {
		return StateFallback, errors.Join(err, revert(engine, installation))
	}
	return StateActive, nil
}

func revert(engine Engine, installation Installation) error {
	return engine.Set(SwitchLines(installation.Private, installation.Server, installation.PSK))
}
