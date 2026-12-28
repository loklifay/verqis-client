package awg

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
	"golang.org/x/net/dns/dnsmessage"
	"verqis-awg-router/classify"
	"verqis-awg-router/direct"
	"verqis-awg-router/resolve"
	"verqis-awg-router/router"
)

const (
	seamMTU     = 1420
	nearAddress = "10.8.1.2"
	farAddress  = "10.8.1.1"

	resolvedAddress = "198.51.100.7"
	resolvedName    = "example.ru."
	echoPort        = 80
	drainPort       = 81
	datagramPort    = 53

	// Kept apart from datagramPort so the name test does not share its association.
	namePort = 5353

	seamDeadline = 15 * time.Second
)

// seam is one real AmneziaWG session over loopback with the router on one side
// and an ordinary netstack tunnel on the other, covering the join between the
// slow-path stack, the cipher, the far end and the demultiplexer.
type seam struct {
	slow     *Netstack
	registry *slowRegistry
	tunnel   *Tunnel
	far      netip.Addr
}

func newSeam(t *testing.T) *seam { return raiseSeam(t, 0) }

// raiseSeam is the same stand with room for [extra] links beyond the first.
func raiseSeam(t *testing.T, extra int) *seam {
	t.Helper()

	nearPrivate, nearPublic := keyPair(t)
	farPrivate, farPublic := keyPair(t)

	near := netip.MustParseAddr(nearAddress)
	far := netip.MustParseAddr(farAddress)

	// The far end is stock amneziawg-go on its own netstack, as a control.
	farDescriptor, farNet, err := netstack.CreateNetTUN([]netip.Addr{far}, nil, seamMTU)
	if err != nil {
		t.Fatalf("the far end of the tunnel could not be built: %v", err)
	}
	farDevice := device.NewDevice(farDescriptor, DefaultBind(), silentLogger())
	err = farDevice.IpcSet(fmt.Sprintf(
		"private_key=%s\nlisten_port=0\nreplace_peers=true\npublic_key=%s\nallowed_ip=%s/32\n",
		farPrivate, nearPublic, near,
	))
	if err != nil {
		t.Fatalf("the far end refused its configuration: %v", err)
	}
	if err := farDevice.Up(); err != nil {
		t.Fatalf("the far end did not come up: %v", err)
	}
	t.Cleanup(farDevice.Close)

	serveEcho(t, farNet, netip.AddrPortFrom(far, echoPort))
	serveDrain(t, farNet, netip.AddrPortFrom(far, drainPort))
	serveDatagrams(t, farNet, netip.AddrPortFrom(far, datagramPort))
	serveNames(t, farNet, netip.AddrPortFrom(far, namePort), netip.MustParseAddr(resolvedAddress))

	inner := router.NewDevice("awg0", seamMTU)
	registry := &slowRegistry{live: make(map[router.Flow]struct{})}
	slow, err := NewNetstack([]netip.Addr{near}, seamMTU, registry, inner)
	if err != nil {
		t.Fatalf("the tunnel-side stack could not be built: %v", err)
	}

	demux := router.NewDemux(
		&descriptorSink{},
		inner,
		&discardSink{},
		slow,
		router.NewConntrack(64, time.Minute, 30*time.Minute),
		silentDecider{},
		nil,
		nil,
		nil,
	)
	registry.attach(demux)
	inner.SetDeliver(demux.Deliver)

	tunnel, err := Start(Options{
		Device:        inner,
		ExtraChannels: extra,
		Binder:        &acceptingBinder{},
		Configuration: fmt.Sprintf(
			"private_key=%s\nlisten_port=0\nreplace_peers=true\npublic_key=%s\n"+
				"allowed_ip=%s/32\nendpoint=127.0.0.1:%d\n",
			nearPrivate, farPublic, far, portOf(t, farDevice),
		),
	})
	if err != nil {
		t.Fatalf("the router side of the tunnel did not start: %v", err)
	}
	t.Cleanup(func() {
		tunnel.Close()
		inner.Close()
		slow.Close()
		demux.Close()
	})

	return &seam{slow: slow, registry: registry, tunnel: tunnel, far: far}
}

func TestAStreamDialledInsideTheTunnelCarriesBytesBothWays(t *testing.T) {
	seam := newSeam(t)

	ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
	defer cancel()

	connection, err := seam.slow.DialTunnel(ctx, netip.AddrPortFrom(seam.far, echoPort))
	if err != nil {
		t.Fatalf("the dial inside the tunnel failed: %v", err)
	}
	defer connection.Close()
	_ = connection.SetDeadline(time.Now().Add(seamDeadline))

	if _, err := connection.Write([]byte("through the tunnel")); err != nil {
		t.Fatalf("the request could not be written: %v", err)
	}
	answer := make([]byte, len("through the tunnel"))
	if _, err := io.ReadFull(connection, answer); err != nil {
		t.Fatalf("the answer never came back: %v", err)
	}
	if string(answer) != "through the tunnel" {
		t.Errorf("the far end answered %q", answer)
	}
}

// The connection is handed out as a [net.Conn], so the half-close can only be
// passed on by the concrete type underneath.
func TestAHalfCloseTravelsThroughTheTunnelSideStack(t *testing.T) {
	seam := newSeam(t)

	ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
	defer cancel()

	connection, err := seam.slow.DialTunnel(ctx, netip.AddrPortFrom(seam.far, drainPort))
	if err != nil {
		t.Fatalf("the dial inside the tunnel failed: %v", err)
	}
	defer connection.Close()
	_ = connection.SetDeadline(time.Now().Add(seamDeadline))

	if _, err := connection.Write([]byte("question")); err != nil {
		t.Fatalf("the request could not be written: %v", err)
	}
	closer, ok := connection.(interface{ CloseWrite() error })
	if !ok {
		t.Fatal("a connection dialled inside the tunnel cannot pass a half-close on")
	}
	if err := closer.CloseWrite(); err != nil {
		t.Fatalf("the half-close failed: %v", err)
	}

	answer, err := io.ReadAll(connection)
	if err != nil {
		t.Fatalf("the answer never came back: %v", err)
	}
	if string(answer) != "seen question" {
		t.Errorf("the far end answered %q, so it never saw the end of the request", answer)
	}
}

func TestADatagramDialledInsideTheTunnelIsAnswered(t *testing.T) {
	seam := newSeam(t)

	connection := seam.dialDatagram(t, netip.AddrPortFrom(seam.far, datagramPort))
	defer connection.Close()
	_ = connection.SetDeadline(time.Now().Add(seamDeadline))

	if _, err := connection.Write([]byte("a datagram")); err != nil {
		t.Fatalf("the datagram could not be written: %v", err)
	}
	answer := make([]byte, 64)
	count, err := connection.Read(answer)
	if err != nil {
		t.Fatalf("the datagram was never answered: %v", err)
	}
	if string(answer[:count]) != "a datagram" {
		t.Errorf("the far end answered %q", answer[:count])
	}
}

func TestAStreamThatEndedGivesItsFlowBack(t *testing.T) {
	seam := newSeam(t)

	ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
	defer cancel()

	connection, err := seam.slow.DialTunnel(ctx, netip.AddrPortFrom(seam.far, echoPort))
	if err != nil {
		t.Fatalf("the dial inside the tunnel failed: %v", err)
	}
	if held := seam.registry.count(); held != 1 {
		t.Fatalf("an open connection holds %d flows, want 1", held)
	}

	if err := connection.Close(); err != nil {
		t.Fatalf("the connection did not close: %v", err)
	}
	if held := seam.registry.count(); held != 0 {
		t.Errorf("a closed connection still holds %d flows", held)
	}
}

func TestADialAfterTheRangeTurnedSkipsAPortStillHeld(t *testing.T) {
	seam := newSeam(t)

	ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
	defer cancel()

	held, err := seam.slow.DialTunnel(ctx, netip.AddrPortFrom(seam.far, echoPort))
	if err != nil {
		t.Fatalf("the dial inside the tunnel failed: %v", err)
	}
	defer held.Close()

	seam.slow.next = firstDialPort
	next, err := seam.slow.DialTunnel(ctx, netip.AddrPortFrom(seam.far, drainPort))
	if err != nil {
		t.Fatalf("the dial after the range turned failed: %v", err)
	}
	defer next.Close()

	if next.LocalAddr().String() == held.LocalAddr().String() {
		t.Errorf("both connections dialled from %v", held.LocalAddr())
	}
}

func TestATargetTheTunnelHasNoAddressForIsRefused(t *testing.T) {
	seam := newSeam(t)

	ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
	defer cancel()

	_, err := seam.slow.DialTunnel(ctx, netip.MustParseAddrPort("[2606:4700::1111]:443"))
	if !errors.Is(err, direct.ErrNoAddress) {
		t.Fatalf("a tunnel with no address of that family answered %v", err)
	}
	if held := seam.registry.count(); held != 0 {
		t.Errorf("a refused dial left %d flows in the table", held)
	}
}

// The resolver chain end to end: a query crosses a real session, the answer
// comes back through the demultiplexer, and the name lands in the classifier.
func TestANameIsResolvedThroughTheTunnelAndLearned(t *testing.T) {
	seam := newSeam(t)

	rules, err := classify.ParseRules(`{"default":"tunnel","rules":[
		{"kind":"zone","value":"ru","direction":"bypass"}
	]}`)
	if err != nil {
		t.Fatalf("the policy did not parse: %v", err)
	}
	classifier := classify.NewClassifier(rules, nil, nil, nil)

	resolver, err := resolve.New(resolve.Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.AddrPortFrom(seam.far, namePort)},
		Tunnel: func(ctx context.Context, _ string, target netip.AddrPort) (net.Conn, error) {
			return seam.slow.DialDatagram(ctx, target)
		},
		Observe: classifier.ObserveQuestion,
	})
	if err != nil {
		t.Fatalf("the resolver was not built: %v", err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
	defer cancel()

	if answer := resolver.Exchange(ctx, "udp", askFor(t, resolvedName)); len(answer) == 0 {
		t.Fatal("the query was never answered")
	}
	if resolver.Failed() != 0 || resolver.Bypassed() != 0 {
		t.Errorf("failed = %d, bypassed = %d, want the tunnel to have carried it",
			resolver.Failed(), resolver.Bypassed())
	}

	name, known := classifier.KnownName(netip.AddrPortFrom(netip.MustParseAddr(resolvedAddress), 443), router.ProtocolTCP)
	if !known || name != "example.ru" {
		t.Errorf("the classifier learned %q, %v", name, known)
	}
	if held := seam.registry.count(); held != 0 {
		t.Errorf("the resolver left %d flows in the table", held)
	}
}

// dialDatagram opens a datagram association inside the tunnel through the method
// the resolver uses.
func (s *seam) dialDatagram(t *testing.T, target netip.AddrPort) net.Conn {
	t.Helper()

	connection, err := s.slow.DialDatagram(context.Background(), target)
	if err != nil {
		t.Fatalf("the datagram association could not be opened: %v", err)
	}
	t.Cleanup(func() { _ = connection.Close() })
	return connection
}

// slowRegistry is the indirection that lets the stack and the demultiplexer be
// built in either order, and records live flows so a leaked one fails a test.
type slowRegistry struct {
	mutex sync.Mutex
	demux *router.Demux
	live  map[router.Flow]struct{}
}

func (r *slowRegistry) attach(demux *router.Demux) {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	r.demux = demux
}

func (r *slowRegistry) RegisterSlow(flow router.Flow) {
	r.mutex.Lock()
	r.live[flow] = struct{}{}
	demux := r.demux
	r.mutex.Unlock()

	if demux != nil {
		demux.RegisterSlow(flow)
	}
}

func (r *slowRegistry) ForgetSlow(flow router.Flow) {
	r.mutex.Lock()
	delete(r.live, flow)
	demux := r.demux
	r.mutex.Unlock()

	if demux != nil {
		demux.ForgetSlow(flow)
	}
}

func (r *slowRegistry) count() int {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	return len(r.live)
}

func serveEcho(t *testing.T, far *netstack.Net, address netip.AddrPort) {
	t.Helper()

	listener, err := far.ListenTCPAddrPort(address)
	if err != nil {
		t.Fatalf("the far end could not listen on %v: %v", address, err)
	}
	t.Cleanup(func() { _ = listener.Close() })

	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer connection.Close()
				_, _ = io.Copy(connection, connection)
			}()
		}
	}()
}

// serveDrain answers only once the request has ended, so an answer proves the
// half-close arrived rather than that the bytes did.
func serveDrain(t *testing.T, far *netstack.Net, address netip.AddrPort) {
	t.Helper()

	listener, err := far.ListenTCPAddrPort(address)
	if err != nil {
		t.Fatalf("the far end could not listen on %v: %v", address, err)
	}
	t.Cleanup(func() { _ = listener.Close() })

	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer connection.Close()
				request, err := io.ReadAll(connection)
				if err != nil {
					return
				}
				_, _ = connection.Write(append([]byte("seen "), request...))
			}()
		}
	}()
}

func serveDatagrams(t *testing.T, far *netstack.Net, address netip.AddrPort) {
	t.Helper()

	datagrams, err := far.ListenUDPAddrPort(address)
	if err != nil {
		t.Fatalf("the far end could not listen on %v: %v", address, err)
	}
	t.Cleanup(func() { _ = datagrams.Close() })

	go func() {
		buffer := make([]byte, 2048)
		for {
			count, from, err := datagrams.ReadFrom(buffer)
			if count > 0 {
				if _, err := datagrams.WriteTo(buffer[:count], from); err != nil {
					return
				}
			}
			if err != nil {
				return
			}
		}
	}()
}

// serveNames answers every query with one address under the name asked for.
func serveNames(t *testing.T, far *netstack.Net, address netip.AddrPort, answer netip.Addr) {
	t.Helper()

	datagrams, err := far.ListenUDPAddrPort(address)
	if err != nil {
		t.Fatalf("the far end could not listen on %v: %v", address, err)
	}
	t.Cleanup(func() { _ = datagrams.Close() })

	go func() {
		buffer := make([]byte, 2048)
		for {
			count, from, err := datagrams.ReadFrom(buffer)
			if count > 0 {
				if reply, built := answerOf(buffer[:count], answer); built == nil {
					if _, err := datagrams.WriteTo(reply, from); err != nil {
						return
					}
				}
			}
			if err != nil {
				return
			}
		}
	}()
}

// answerOf builds the response to one query: its question and one address.
func answerOf(query []byte, address netip.Addr) ([]byte, error) {
	var parser dnsmessage.Parser
	header, err := parser.Start(query)
	if err != nil {
		return nil, err
	}
	question, err := parser.Question()
	if err != nil {
		return nil, err
	}

	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: header.ID, Response: true})
	if err := builder.StartQuestions(); err != nil {
		return nil, err
	}
	if err := builder.Question(question); err != nil {
		return nil, err
	}
	if err := builder.StartAnswers(); err != nil {
		return nil, err
	}
	err = builder.AResource(
		dnsmessage.ResourceHeader{
			Name:  question.Name,
			Type:  dnsmessage.TypeA,
			Class: dnsmessage.ClassINET,
			TTL:   600,
		},
		dnsmessage.AResource{A: address.As4()},
	)
	if err != nil {
		return nil, err
	}
	return builder.Finish()
}

// askFor is one query as a stub would send it.
func askFor(t *testing.T, name string) []byte {
	t.Helper()

	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: 0x4d2, RecursionDesired: true})
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	err := builder.Question(dnsmessage.Question{
		Name:  dnsmessage.MustNewName(name),
		Type:  dnsmessage.TypeA,
		Class: dnsmessage.ClassINET,
	})
	if err != nil {
		t.Fatal(err)
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return message
}

// keyPair is one X25519 key as the engine spells it, with the public half
// derived by the standard library because the engine's derivation is unexported.
func keyPair(t *testing.T) (private string, public string) {
	t.Helper()

	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("a key could not be generated: %v", err)
	}
	return hex.EncodeToString(key.Bytes()), hex.EncodeToString(key.PublicKey().Bytes())
}

// portOf is the port the far end bound when asked for any free port.
func portOf(t *testing.T, listening *device.Device) int {
	t.Helper()

	configuration, err := listening.IpcGet()
	if err != nil {
		t.Fatalf("the far end would not say what it bound: %v", err)
	}
	for line := range strings.SplitSeq(configuration, "\n") {
		if value, found := strings.CutPrefix(line, "listen_port="); found {
			port, err := strconv.Atoi(strings.TrimSpace(value))
			if err != nil {
				t.Fatalf("the far end bound %q", value)
			}
			return port
		}
	}
	t.Fatal("the far end bound no port at all")
	return 0
}

func silentLogger() *device.Logger {
	return &device.Logger{
		Verbosef: func(string, ...any) {},
		Errorf:   func(string, ...any) {},
	}
}

// descriptorSink stands in for the tun descriptor the system hands over. Nothing
// reads it here.
type descriptorSink struct {
	mutex   sync.Mutex
	packets [][]byte
}

var _ tun.Device = (*descriptorSink)(nil)

func (d *descriptorSink) Read([][]byte, []int, int) (int, error) { return 0, os.ErrClosed }

func (d *descriptorSink) Write(bufs [][]byte, offset int) (int, error) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	for _, buffer := range bufs {
		d.packets = append(d.packets, append([]byte(nil), buffer[offset:]...))
	}
	return len(bufs), nil
}

func (d *descriptorSink) MTU() (int, error)        { return seamMTU, nil }
func (d *descriptorSink) Name() (string, error)    { return "tun0", nil }
func (d *descriptorSink) Events() <-chan tun.Event { return nil }
func (d *descriptorSink) BatchSize() int           { return 1 }
func (d *descriptorSink) File() *os.File           { return nil }
func (d *descriptorSink) Close() error             { return nil }

type discardSink struct{}

func (discardSink) Inject([]byte) {}

type silentDecider struct{}

func (silentDecider) Decide(router.Flow, []byte) (router.Direction, router.Verdict) {
	return router.DirectionTunnel, router.VerdictForward
}

func (silentDecider) StaysLocal(router.Flow, []byte) bool              { return false }
func (silentDecider) ForName(string, netip.AddrPort) router.Direction  { return router.DirectionTunnel }
func (silentDecider) Forget(router.Flow)                               {}
func (silentDecider) ObserveDNS([]byte)                                {}
func (silentDecider) Default() router.Direction                        { return router.DirectionTunnel }
func (silentDecider) Undecided(netip.AddrPort, uint8) router.Direction { return router.DirectionTunnel }
