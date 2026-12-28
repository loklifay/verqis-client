package xrayprobe

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"sync"
	"sync/atomic"
	"time"

	"github.com/xtls/xray-core/app/proxyman"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/protocol"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
	"github.com/xtls/xray-core/transport/internet"
	"github.com/xtls/xray-core/transport/internet/reality"
	xtls "github.com/xtls/xray-core/transport/internet/tls"
)

// Door is what a TCP handshake at an address came to.
type Door string

const (
	DoorOpen Door = "open"

	// DoorRefused is a machine that is there with nothing listening.
	DoorRefused Door = "refused"

	DoorSilent Door = "silent"
)

// Heard is what came back to a TLS greeting.
type Heard string

const (
	// HeardAccepted is the server itself: its REALITY took the key, or its
	// certificate is the name's.
	HeardAccepted Heard = "accepted"

	// HeardStranger is a certificate that is not the server's. REALITY hands a
	// greeting whose key it does not take over to the site it hides behind.
	HeardStranger Heard = "stranger"

	// HeardRefused is a TLS alert.
	HeardRefused Heard = "refused"

	// HeardBroken is an answer that stopped before the handshake was over.
	HeardBroken Heard = "broken"

	// HeardCut is a connection closed with nothing said.
	HeardCut Heard = "cut"

	HeardSilent Heard = "silent"
)

// Greeting is what the entrance answered, each name on a connection of its own.
type Greeting struct {
	Own Heard `json:"own"`

	// Other is a name no filter looks for, asked when nothing whole came back to Own.
	Other Heard `json:"other,omitempty"`

	// Keyless is REALITY's own name with no key, asked once Other was heard. A
	// server heard here hangs up on the key itself: its site no longer fits it.
	Keyless Heard `json:"keyless,omitempty"`
}

// ErrNoGreeting is an entrance that does not open with TLS over TCP.
var ErrNoGreeting = errors.New("the entrance greets with no TLS over TCP")

// otherNames are open everywhere, the second is for an entrance under the first.
var otherNames = [2]string{"www.apple.com", "www.microsoft.com"}

// Knock opens a TCP connection to each of [doors], host and port, together and
// closes it at once, each under [timeout].
func Knock(ctx context.Context, doors []string, timeout time.Duration) []Door {
	answers := make([]Door, len(doors))
	var waiting sync.WaitGroup
	for index, door := range doors {
		waiting.Go(func() {
			answers[index] = knock(ctx, door, timeout)
		})
	}
	waiting.Wait()
	return answers
}

func knock(ctx context.Context, door string, timeout time.Duration) Door {
	destination, err := xnet.ParseDestination("tcp:" + door)
	if err != nil {
		return DoorSilent
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	connection, err := internet.DialSystem(ctx, destination, nil)
	switch {
	case err == nil:
		_ = connection.Close()
		return DoorOpen
	case refused(err):
		return DoorRefused
	default:
		return DoorSilent
	}
}

// Greet opens the TLS of the first server [document] dials as a session does,
// each greeting on a connection of its own under [timeout].
func Greet(ctx context.Context, document []byte, timeout time.Duration) (Greeting, error) {
	stream, destination, err := firstHop(document)
	if err != nil {
		return Greeting{}, err
	}
	own, name := greetingOf(stream, destination)
	if own == nil {
		return Greeting{}, ErrNoGreeting
	}
	answer := Greeting{Own: greet(ctx, stream, destination, timeout, own)}
	switch answer.Own {
	case HeardBroken, HeardCut, HeardSilent:
	default:
		return answer, nil
	}
	other := otherNames[0]
	if name == other {
		other = otherNames[1]
	}
	answer.Other = greet(ctx, stream, destination, timeout, asBrowser(other))
	masked := reality.ConfigFromStreamSettings(stream) != nil
	if masked && answer.Other != HeardCut && answer.Other != HeardSilent {
		answer.Keyless = greet(ctx, stream, destination, timeout, asBrowser(name))
	}
	return answer, nil
}

// asBrowser greets as Chrome opening the site [name].
func asBrowser(name string) handshake {
	return func(ctx context.Context, connection net.Conn) error {
		_, err := xtls.ChromeClient(ctx, connection, (&xtls.Config{ServerName: name}).GetTLSConfig())
		return err
	}
}

type handshake func(ctx context.Context, connection net.Conn) error

// greetingOf is the handshake [stream] opens with and the name it goes under,
// nil where it opens with none.
func greetingOf(stream *internet.MemoryStreamConfig, destination xnet.Destination) (handshake, string) {
	if config := reality.ConfigFromStreamSettings(stream); config != nil {
		return func(ctx context.Context, connection net.Conn) error {
			_, err := reality.UClient(connection, config, ctx, destination)
			return err
		}, config.ServerName
	}
	config := xtls.ConfigFromStreamSettings(stream)
	if config == nil {
		return nil, ""
	}
	settings := config.GetTLSConfig(xtls.WithDestination(destination))
	return func(ctx context.Context, connection net.Conn) error {
		fingerprint := xtls.GetFingerprint(config.Fingerprint)
		if fingerprint == nil {
			return xtls.Client(connection, settings).(*xtls.Conn).HandshakeContext(ctx)
		}
		return xtls.UClient(connection, settings, fingerprint).(*xtls.UConn).HandshakeContext(ctx)
	}, settings.ServerName
}

func greet(
	ctx context.Context,
	stream *internet.MemoryStreamConfig,
	destination xnet.Destination,
	timeout time.Duration,
	shake handshake,
) Heard {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	dialled, err := stream.FinalMask.DialTCP(ctx, destination)
	if err != nil {
		return HeardSilent
	}
	defer dialled.Close()
	// Behind a mask the connection has no deadline a handshake could end by.
	stop := context.AfterFunc(ctx, func() { _ = dialled.Close() })
	defer stop()
	counted := &countedReads{Conn: dialled}
	return heard(ctx, shake(ctx, counted), counted.any.Load())
}

// heard reads a handshake's end: one the network brought about, or a
// certificate that was read and turned down. [answered] is whether a byte came.
func heard(ctx context.Context, err error, answered bool) Heard {
	var operation *net.OpError
	network := errors.As(err, &operation)
	switch {
	case err == nil:
		return HeardAccepted
	case network && operation.Op == "remote error":
		return HeardRefused
	case ctx.Err() == nil && !network && !hungUp(err):
		return HeardStranger
	case answered:
		return HeardBroken
	case ctx.Err() != nil || errors.Is(err, os.ErrDeadlineExceeded):
		return HeardSilent
	default:
		return HeardCut
	}
}

func hungUp(err error) bool {
	return errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) ||
		errors.Is(err, io.ErrClosedPipe) || errors.Is(err, net.ErrClosed)
}

type countedReads struct {
	net.Conn
	any atomic.Bool
}

func (c *countedReads) Read(into []byte) (int, error) {
	count, err := c.Conn.Read(into)
	if count > 0 {
		c.any.Store(true)
	}
	return count, err
}

// firstHop is how the device itself reaches the entrance of [document]: the
// server at the start of its chain, past a last hop that only shapes the dial.
func firstHop(document []byte) (*internet.MemoryStreamConfig, xnet.Destination, error) {
	var none xnet.Destination
	var decoded map[string]any
	if err := json.Unmarshal(document, &decoded); err != nil {
		return nil, none, fmt.Errorf("%w: not a JSON object", ErrInvalidDocument)
	}
	chain, err := entrance(decoded)
	if err != nil {
		return nil, none, err
	}
	hop := chain[len(chain)-1]
	if hop["protocol"] == "freedom" && len(chain) > 1 {
		hop = chain[len(chain)-2]
	}
	hop = deepCopy(hop)
	delete(hop, "proxySettings")
	if stream, ok := hop["streamSettings"].(map[string]any); ok {
		if sockopt, ok := stream["sockopt"].(map[string]any); ok {
			delete(sockopt, "dialerProxy")
		}
	}
	encoded, err := json.Marshal(map[string]any{"outbounds": []any{hop}})
	if err != nil {
		return nil, none, fmt.Errorf("%w: %v", ErrInvalidDocument, err)
	}
	config, err := serial.DecodeJSONConfig(bytes.NewReader(encoded))
	if err != nil {
		return nil, none, fmt.Errorf("%w: %v", ErrInvalidDocument, err)
	}
	built, err := config.OutboundConfigs[0].Build()
	if err != nil {
		return nil, none, fmt.Errorf("%w: %v", ErrInvalidDocument, err)
	}
	return dialled(built)
}

// dialled is the transport of [outbound] and the server it dials.
func dialled(outbound *core.OutboundHandlerConfig) (*internet.MemoryStreamConfig, xnet.Destination, error) {
	var none xnet.Destination
	sender, err := outbound.SenderSettings.GetInstance()
	if err != nil {
		return nil, none, fmt.Errorf("%w: %v", ErrInvalidDocument, err)
	}
	proxy, err := outbound.ProxySettings.GetInstance()
	if err != nil {
		return nil, none, fmt.Errorf("%w: %v", ErrInvalidDocument, err)
	}
	var server *protocol.ServerEndpoint
	switch typed := proxy.(type) {
	case interface {
		GetServer() *protocol.ServerEndpoint
	}:
		server = typed.GetServer()
	case interface {
		GetVnext() *protocol.ServerEndpoint
	}:
		server = typed.GetVnext()
	case interface {
		GetReceiver() *protocol.ServerEndpoint
	}:
		server = typed.GetReceiver()
	}
	settings, ok := sender.(*proxyman.SenderConfig)
	if !ok || server == nil {
		return nil, none, fmt.Errorf("%w: the outbound names no server", ErrInvalidDocument)
	}
	stream, err := internet.ToMemoryStreamConfig(settings.StreamSettings)
	if err != nil {
		return nil, none, fmt.Errorf("%w: %v", ErrInvalidDocument, err)
	}
	return stream, xnet.TCPDestination(server.Address.AsAddress(), xnet.Port(server.Port)), nil
}
