package awg

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
	"verqis-awg-router/router"
	"verqis.local/pqpsk"
	"verqis.local/pqpsk/ephemeral"
)

// engineDevice is the far engine as the server peer sees it.
type engineDevice struct{ engine *device.Device }

func (d engineDevice) Peers() ([]pqpsk.Peer, error) {
	configuration, err := d.engine.IpcGet()
	if err != nil {
		return nil, err
	}
	return pqpsk.ParsePeers(bufio.NewReader(strings.NewReader(configuration + "\n")))
}

func (d engineDevice) Set(lines []string) error {
	return d.engine.IpcSet(strings.Join(lines, "\n") + "\n")
}

type quantumStand struct {
	tunnel       *Tunnel
	slow         *Netstack
	far          *device.Device
	farAddress   netip.Addr
	near         netip.Addr
	nearPublic   pqpsk.Key
	installation pqpsk.Installation
	registry     *ephemeral.Registry
}

// raiseQuantumStand is two stock engines on loopback with an installation
// preshared key, and the server peer listening inside the far one when serve
// is set.
func raiseQuantumStand(t *testing.T, serve bool) *quantumStand {
	t.Helper()

	nearPrivate, nearPublic := keyPair(t)
	farPrivate, farPublic := keyPair(t)
	psk, _, err := pqpsk.NewWireGuardKey()
	if err != nil {
		t.Fatal(err)
	}
	near := netip.MustParseAddr(nearAddress)
	far := netip.MustParseAddr(farAddress)

	farDescriptor, farNet, err := netstack.CreateNetTUN([]netip.Addr{far}, nil, seamMTU)
	if err != nil {
		t.Fatal(err)
	}
	farDevice := device.NewDevice(farDescriptor, DefaultBind(), silentLogger())
	if err := farDevice.IpcSet(fmt.Sprintf(
		"private_key=%s\nlisten_port=0\nreplace_peers=true\npublic_key=%s\npreshared_key=%s\nallowed_ip=%s/32\n",
		farPrivate, nearPublic, psk.Hex(), near,
	)); err != nil {
		t.Fatal(err)
	}
	if err := farDevice.Up(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(farDevice.Close)
	serveEcho(t, farNet, netip.AddrPortFrom(far, echoPort))

	var served *ephemeral.Registry
	if serve {
		listener, err := farNet.ListenTCPAddrPort(netip.AddrPortFrom(far, pqpsk.Port))
		if err != nil {
			t.Fatal(err)
		}
		served = ephemeral.NewRegistry(engineDevice{farDevice}, "", time.Now)
		stop := make(chan struct{})
		go served.Keep(stop)
		go func() { _ = ephemeral.Serve(listener, served) }()
		t.Cleanup(func() {
			close(stop)
			_ = listener.Close()
		})
	}

	inner := router.NewDevice("awg0", seamMTU)
	registry := &slowRegistry{live: make(map[router.Flow]struct{})}
	slow, err := NewNetstack([]netip.Addr{near}, seamMTU, registry, inner)
	if err != nil {
		t.Fatal(err)
	}
	demux := router.NewDemux(
		&descriptorSink{}, inner, &discardSink{}, slow,
		router.NewConntrack(64, time.Minute, 30*time.Minute),
		silentDecider{}, nil, nil, nil,
	)
	registry.attach(demux)
	inner.SetDeliver(demux.Deliver)

	configuration := fmt.Sprintf(
		"private_key=%s\nlisten_port=0\nreplace_peers=true\npublic_key=%s\npreshared_key=%s\n"+
			"allowed_ip=%s/32\nendpoint=127.0.0.1:%d\n",
		nearPrivate, farPublic, psk.Hex(), far, portOf(t, farDevice),
	)
	tunnel, err := Start(Options{Device: inner, Binder: &acceptingBinder{}, Configuration: configuration})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		tunnel.Close()
		inner.Close()
		slow.Close()
		demux.Close()
	})

	installation, err := pqpsk.InstallationOf(configuration)
	if err != nil {
		t.Fatal(err)
	}
	nearKey, _ := pqpsk.ParseHexKey(nearPublic)
	return &quantumStand{
		tunnel: tunnel, slow: slow, far: farDevice, farAddress: far,
		near: near, nearPublic: nearKey, installation: installation, registry: served,
	}
}

func (s *quantumStand) negotiate(t *testing.T) (pqpsk.State, error) {
	t.Helper()
	s.echo(t)
	dial := func(ctx context.Context) (net.Conn, error) {
		return s.slow.DialTunnel(ctx, netip.AddrPortFrom(s.farAddress, pqpsk.Port))
	}
	return pqpsk.Negotiate(context.Background(), dial, s.tunnel, s.installation)
}

func (s *quantumStand) echo(t *testing.T) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
	defer cancel()
	connection, err := s.slow.DialTunnel(ctx, netip.AddrPortFrom(s.farAddress, echoPort))
	if err != nil {
		t.Fatalf("the tunnel carries nothing: %v", err)
	}
	defer connection.Close()
	_ = connection.SetDeadline(time.Now().Add(seamDeadline))
	if _, err := connection.Write([]byte("after the exchange")); err != nil {
		t.Fatal(err)
	}
	answer := make([]byte, len("after the exchange"))
	if _, err := io.ReadFull(connection, answer); err != nil {
		t.Fatalf("no answer through the tunnel: %v", err)
	}
}

func (s *quantumStand) farPeers(t *testing.T) []pqpsk.Peer {
	t.Helper()
	peers, err := engineDevice{s.far}.Peers()
	if err != nil {
		t.Fatal(err)
	}
	return peers
}

// The whole exchange against the real engine on both ends: the switch of the
// private key, the handshake of the ephemeral peer, the addresses moving over,
// and traffic afterwards.
func TestTheSessionMovesToTheEphemeralPeerAndKeepsCarrying(t *testing.T) {
	stand := raiseQuantumStand(t, true)

	state, err := stand.negotiate(t)
	if err != nil || state != pqpsk.StateActive {
		t.Fatalf("Negotiate = %v, %v", state, err)
	}

	peers := stand.farPeers(t)
	if len(peers) != 2 {
		t.Fatalf("the far end has %d peers", len(peers))
	}
	carrier, found := pqpsk.PeerOf(peers, stand.near)
	if !found || carrier.PublicKey == stand.nearPublic {
		t.Fatal("the address of the client stayed on the installation peer")
	}
	if carrier.PresharedKey == stand.installation.PSK || carrier.PresharedKey.IsZero() {
		t.Fatal("the ephemeral peer carries the installation preshared key")
	}
	for _, peer := range peers {
		if peer.PublicKey == stand.nearPublic && peer.PresharedKey != stand.installation.PSK {
			t.Fatal("the installation peer was changed")
		}
	}
	stand.echo(t)
}

func TestAServerWithoutThePeerLeavesTheSessionAsItWas(t *testing.T) {
	stand := raiseQuantumStand(t, false)

	state, err := stand.negotiate(t)
	if err == nil || state != pqpsk.StateFallback {
		t.Fatalf("Negotiate = %v, %v", state, err)
	}
	if peers := stand.farPeers(t); len(peers) != 1 {
		t.Fatalf("the far end has %d peers", len(peers))
	}
	stand.echo(t)
}

// The next session comes up on the installation keys, and the server gives the
// installation peer its addresses back on the new handshake.
func TestTheInstallationKeysWorkAgainAfterAnExchange(t *testing.T) {
	stand := raiseQuantumStand(t, true)
	if state, err := stand.negotiate(t); state != pqpsk.StateActive {
		t.Fatalf("Negotiate = %v, %v", state, err)
	}

	installation := stand.installation
	if err := stand.tunnel.Set(pqpsk.SwitchLines(installation.Private, installation.Server, installation.PSK)); err != nil {
		t.Fatal(err)
	}
	stand.echo(t)

	deadline := time.Now().Add(seamDeadline)
	for {
		peers := stand.farPeers(t)
		if carrier, found := pqpsk.PeerOf(peers, stand.near); found && carrier.PublicKey == stand.nearPublic && len(peers) == 1 {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("the ephemeral peer outlived its client coming back: %d peers", len(peers))
		}
		time.Sleep(50 * time.Millisecond)
	}
}

// A container that restarts, or a peer of the exchange that is killed, leaves the
// server with the installation peer alone.
func TestARestartReachesAServerThatForgotTheExchange(t *testing.T) {
	stand := raiseQuantumStand(t, true)
	if state, err := stand.negotiate(t); state != pqpsk.StateActive {
		t.Fatalf("Negotiate = %v, %v", state, err)
	}
	var returned atomic.Bool
	installation := stand.installation
	stand.tunnel.ReturnOnRestart(
		pqpsk.SwitchLines(installation.Private, installation.Server, installation.PSK),
		func(time.Time) { returned.Store(true) },
	)
	if err := stand.tunnel.Restart(); err != nil {
		t.Fatal(err)
	}
	if !returned.Load() {
		t.Fatal("nobody heard that the session went back")
	}
	stand.echo(t)

	// A second restart has nothing to go back from.
	returned.Store(false)
	if err := stand.tunnel.Restart(); err != nil || returned.Load() {
		t.Fatalf("a restart on the installation keys went back again: %v", err)
	}
}

// `syncconf` takes the ephemeral peer and its session. The server starts the
// handshake, where the client alone would wait out its silence timer.
func TestASessionOutlivesSyncconfOnTheServer(t *testing.T) {
	stand := raiseQuantumStand(t, true)
	if state, err := stand.negotiate(t); state != pqpsk.StateActive {
		t.Fatalf("Negotiate = %v, %v", state, err)
	}
	carrier, found := pqpsk.PeerOf(stand.farPeers(t), stand.near)
	if !found {
		t.Fatal("nobody holds the address of the client")
	}
	// The registry revives a carrier from the endpoint a reconciliation recorded for it.
	for deadline := time.Now().Add(5 * time.Second); !carrier.Endpoint.IsValid(); {
		if time.Now().After(deadline) {
			t.Fatal("the far end never learned where the client is")
		}
		time.Sleep(10 * time.Millisecond)
		carrier, _ = pqpsk.PeerOf(stand.farPeers(t), stand.near)
	}
	if err := stand.registry.Reconcile(); err != nil {
		t.Fatalf("the reconciliation: %v", err)
	}
	if err := (engineDevice{stand.far}).Set([]string{
		"public_key=" + carrier.PublicKey.Hex(), "remove=true",
		"public_key=" + stand.nearPublic.Hex(), "update_only=true", "allowed_ip=" + stand.near.String() + "/32",
	}); err != nil {
		t.Fatal(err)
	}

	deadline := time.Now().Add(5 * time.Second)
	for {
		back, found := pqpsk.PeerOf(stand.farPeers(t), stand.near)
		if found && back.PublicKey == carrier.PublicKey && !back.LastHandshake.IsZero() {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the session did not come back by itself")
		}
		time.Sleep(50 * time.Millisecond)
	}
	stand.echo(t)
}
