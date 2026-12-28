package awgrouter

import (
	"bufio"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"

	"verqis.local/netkit/loopbind"
	"verqis.local/netkit/proxyport/porttest"
	"verqis.local/netkit/socks5"
	"verqis.local/netkit/wghop"
	"verqis.local/pqpsk"
	"verqis.local/pqpsk/ephemeral"
	"verqis.local/wgextras"
)

const (
	boundaryWait = 15 * time.Second
	farPort      = 80

	tunnelEverything = `{"default":"tunnel"}`
)

// far is a real engine on loopback with a site behind it, and what the app
// hands the router to reach it.
type far struct {
	engine        *device.Device
	stack         *netstack.Net
	address       netip.Addr
	client        netip.Addr
	configuration string
	mtu           int32
}

func boundaryKeys(t *testing.T) (private, public string) {
	t.Helper()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return hex.EncodeToString(key.Bytes()), hex.EncodeToString(key.PublicKey().Bytes())
}

// farServers are [count] engines, each reached only through the one before it.
// A connection to one is told its place and then hears its own words.
func farServers(t *testing.T, count int) []far {
	t.Helper()
	var servers []far
	var bind conn.Bind = loopbind.New()
	outer := netip.MustParseAddr("127.0.0.1")
	mtu := 1420
	for place := range count {
		serverPrivate, serverPublic := boundaryKeys(t)
		clientPrivate, clientPublic := boundaryKeys(t)
		psk, _ := boundaryKeys(t)
		server := far{
			address: netip.AddrFrom4([4]byte{10, 9, byte(place), 1}),
			client:  netip.AddrFrom4([4]byte{10, 9, byte(place), 2}),
			mtu:     int32(mtu),
		}
		descriptor, stack, err := netstack.CreateNetTUN([]netip.Addr{server.address}, nil, mtu)
		if err != nil {
			t.Fatal(err)
		}
		server.stack = stack
		server.engine = device.NewDevice(descriptor, bind, device.NewLogger(device.LogLevelSilent, ""))
		if err := server.engine.IpcSet(fmt.Sprintf(
			"private_key=%s\nlisten_port=0\npublic_key=%s\npreshared_key=%s\nallowed_ip=%s/32\n",
			serverPrivate, clientPublic, psk, server.client,
		)); err != nil {
			t.Fatal(err)
		}
		if err := server.engine.Up(); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(server.engine.Close)
		server.configuration = fmt.Sprintf(
			"private_key=%s\nreplace_peers=true\npublic_key=%s\npreshared_key=%s\nallowed_ip=0.0.0.0/0\nendpoint=%s:%s\n",
			clientPrivate, serverPublic, psk, outer, listenPort(t, server.engine),
		)
		server.serve(t, fmt.Sprint(place))
		servers = append(servers, server)
		outer = server.address
		bind = wghop.NewNetstackBind(stack, []netip.Addr{server.address})
		mtu -= 80
	}
	return servers
}

func listenPort(t *testing.T, engine *device.Device) string {
	t.Helper()
	state, err := engine.IpcGet()
	if err != nil {
		t.Fatal(err)
	}
	for line := range strings.SplitSeq(state, "\n") {
		if port, found := strings.CutPrefix(line, "listen_port="); found {
			return port
		}
	}
	t.Fatal("the server listens nowhere")
	return ""
}

func (f far) site() netip.AddrPort { return netip.AddrPortFrom(f.address, farPort) }

func (f far) serve(t *testing.T, name string) {
	t.Helper()
	listener, err := f.stack.ListenTCPAddrPort(f.site())
	if err != nil {
		t.Fatal(err)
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
				_, _ = io.WriteString(connection, name)
				_, _ = io.Copy(connection, connection)
			}()
		}
	}()
}

// engineDevice is the far engine as the server's peer of the exchange sees it.
type engineDevice struct{ engine *device.Device }

func (d engineDevice) Peers() ([]pqpsk.Peer, error) {
	state, err := d.engine.IpcGet()
	if err != nil {
		return nil, err
	}
	return pqpsk.ParsePeers(bufio.NewReader(strings.NewReader(state + "\n")))
}

func (d engineDevice) Set(lines []string) error {
	return d.engine.IpcSet(strings.Join(lines, "\n") + "\n")
}

func (f far) exchangeKeys(t *testing.T) {
	t.Helper()
	listener, err := f.stack.ListenTCPAddrPort(netip.AddrPortFrom(f.address, pqpsk.Port))
	if err != nil {
		t.Fatal(err)
	}
	registry := ephemeral.NewRegistry(engineDevice{f.engine}, "", time.Now)
	stop := make(chan struct{})
	go registry.Keep(stop)
	go func() { _ = ephemeral.Serve(listener, registry) }()
	t.Cleanup(func() {
		close(stop)
		_ = listener.Close()
	})
}

// hears answers which server spoke on [connection] after it echoed back.
func hears(t *testing.T, connection net.Conn) string {
	t.Helper()
	if err := connection.SetDeadline(time.Now().Add(boundaryWait)); err != nil {
		t.Fatal(err)
	}
	const said = "through the router"
	if _, err := io.WriteString(connection, said); err != nil {
		t.Fatal(err)
	}
	heard := make([]byte, 1+len(said))
	if _, err := io.ReadFull(connection, heard); err != nil {
		t.Fatalf("no answer came back: %v", err)
	}
	if string(heard[1:]) != said {
		t.Fatalf("%q came back", heard[1:])
	}
	return string(heard[:1])
}

// throughPort waits past the five seconds an engine leaves between two handshakes.
func throughPort(t *testing.T, port netip.AddrPort, site netip.AddrPort) string {
	t.Helper()
	connection, code := porttest.Knock(t, port, "user", "password")
	if code != socks5.ReplySucceeded {
		t.Fatalf("the port answered %d", code)
	}
	defer connection.Close()
	if err := connection.SetDeadline(time.Now().Add(boundaryWait)); err != nil {
		t.Fatal(err)
	}
	if code, _ := porttest.Ask(t, connection, socks5.CommandConnect, socks5.Target{Address: site.Addr(), Port: site.Port()}); code != socks5.ReplySucceeded {
		t.Fatalf("the request was answered %d", code)
	}
	return hears(t, connection)
}

func proxySession(t *testing.T, server far) (*Router, netip.AddrPort) {
	t.Helper()
	subject := NewRouter(nil, nil, nil)
	if err := subject.StartProxy("127.0.0.1:0", "user", "password", server.mtu, server.client.String()+"/32",
		server.configuration, tunnelEverything, ""); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(subject.Stop)
	return subject, netip.MustParseAddrPort(subject.ProxyAddress())
}

// chainDoor is a port into [server], as an XRay entry of this process opens one.
func chainDoor(t *testing.T, server far) string {
	t.Helper()
	free, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	door := free.Addr().(*net.TCPAddr).AddrPort()
	_ = free.Close()
	chain := NewChainEntry()
	if err := chain.Add(server.configuration, server.client.String()+"/32", server.mtu, int32(door.Port()), "door", "secret"); err != nil {
		t.Fatal(err)
	}
	if err := chain.Start(acceptingProtector{}); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(chain.Close)
	return door.String()
}

func awaitPostQuantum(t *testing.T, subject *Router, want pqpsk.State) {
	t.Helper()
	for deadline := time.Now().Add(2 * boundaryWait); subject.Sample().PostQuantum != int32(want); time.Sleep(20 * time.Millisecond) {
		if time.Now().After(deadline) {
			t.Fatalf("the exchange ended as %d, want %d", subject.Sample().PostQuantum, want)
		}
	}
}

func TestAProxySessionCarriesAndCountsThroughARealServer(t *testing.T) {
	server := farServers(t, 1)[0]
	subject, port := proxySession(t, server)

	throughPort(t, port, server.site())

	sample := subject.Sample()
	if sample.TunnelReceivedBytes == 0 || sample.TunnelSentBytes == 0 || sample.LastHandshakeSeconds == 0 {
		t.Errorf("the sample holds %+v", sample)
	}
	if subject.LastHandshakeSeconds() != sample.LastHandshakeSeconds {
		t.Error("the handshake is told two ways")
	}
	if subject.ProxySent() == 0 || subject.ProxyReceived() == 0 {
		t.Errorf("the port counted %d sent and %d received", subject.ProxySent(), subject.ProxyReceived())
	}

	subject.Stop()
	if subject.ProxySent() != 0 || subject.LastHandshakeSeconds() != 0 || subject.ProxyAddress() != "" {
		t.Error("a stopped session still answers for itself")
	}
}

func TestASessionCarriesOnAfterAWakeAndANewSocket(t *testing.T) {
	server := farServers(t, 1)[0]
	subject, port := proxySession(t, server)
	throughPort(t, port, server.site())

	for name, again := range map[string]func() error{"a wake": subject.Wake, "a new socket": subject.RaiseAgain} {
		if err := again(); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		throughPort(t, port, server.site())
	}
}

func TestASessionMovesToAPostQuantumKeyAndDoesSoAgainOnANewSocket(t *testing.T) {
	server := farServers(t, 1)[0]
	server.exchangeKeys(t)
	subject, port := proxySession(t, server)

	subject.SetPostQuantum(server.address.String(), pqpsk.Port)
	throughPort(t, port, server.site())
	awaitPostQuantum(t, subject, pqpsk.StateActive)
	throughPort(t, port, server.site())

	if err := subject.RaiseAgain(); err != nil {
		t.Fatal(err)
	}
	throughPort(t, port, server.site())
	awaitPostQuantum(t, subject, pqpsk.StateActive)
	throughPort(t, port, server.site())
}

func TestAServerWithoutTheExchangeKeepsTheSession(t *testing.T) {
	server := farServers(t, 1)[0]
	subject, port := proxySession(t, server)

	subject.SetPostQuantum(server.address.String(), pqpsk.Port)
	throughPort(t, port, server.site())

	awaitPostQuantum(t, subject, pqpsk.StateFallback)
	throughPort(t, port, server.site())
}

// The exit listens only inside the entry, so a session that skips the entry
// reaches nothing.
func TestAProxySessionGoesThroughItsEntries(t *testing.T) {
	for name, enter := range map[string]func(t *testing.T, subject *Router, entry far){
		"a server": func(t *testing.T, subject *Router, entry far) {
			if err := subject.AddEntry(entry.configuration, entry.client.String()+"/32", entry.mtu, ""); err != nil {
				t.Fatal(err)
			}
		},
		"a door": func(t *testing.T, subject *Router, entry far) {
			if err := subject.SetEntryDoor(chainDoor(t, entry), "door", "secret"); err != nil {
				t.Fatal(err)
			}
		},
	} {
		t.Run(name, func(t *testing.T) {
			servers := farServers(t, 2)
			entry, exit := servers[0], servers[1]
			subject := NewRouter(acceptingProtector{}, nil, nil)
			enter(t, subject, entry)
			if err := subject.StartProxy("127.0.0.1:0", "user", "password", exit.mtu, exit.client.String()+"/32",
				exit.configuration, tunnelEverything, ""); err != nil {
				t.Fatal(err)
			}
			t.Cleanup(subject.Stop)

			if answered := throughPort(t, netip.MustParseAddrPort(subject.ProxyAddress()), exit.site()); answered != "1" {
				t.Errorf("the exit answered as %s", answered)
			}
		})
	}
}

func TestTheCoverOfAProxySessionHearsItsAnswers(t *testing.T) {
	server := farServers(t, 1)[0]
	subject, port := proxySession(t, server)
	throughPort(t, port, server.site())

	subject.SetTrafficCover("steady", 128, 256, 100, 200, 0, server.address.String())

	for deadline := time.Now().Add(boundaryWait); ; time.Sleep(20 * time.Millisecond) {
		if sample := subject.Sample(); sample.CoverAnswering == int32(wgextras.CoverReachYes) && sample.CoverBytes > 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("the cover heard nobody: %+v", subject.Sample())
		}
	}
	if subject.carried.Load() == 0 {
		t.Error("the cover cannot tell a busy session from a quiet one")
	}
}

type acceptingProtector struct{}

func (acceptingProtector) Protect(int32) bool { return true }

func TestTheDoorsOfAChainOpenInsideTheirServers(t *testing.T) {
	servers := farServers(t, 2)
	subject := NewChainEntry()
	ports := make([]netip.AddrPort, len(servers))
	for place, server := range servers {
		free, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		ports[place] = free.Addr().(*net.TCPAddr).AddrPort()
		_ = free.Close()
		if err := subject.Add(server.configuration, server.client.String()+"/32", server.mtu,
			int32(ports[place].Port()), "user", "password"); err != nil {
			t.Fatal(err)
		}
	}
	if err := subject.Start(nil); err == nil {
		t.Fatal("a chain was raised on sockets nothing keeps out of the tunnel")
	}
	if err := subject.Start(acceptingProtector{}); err != nil {
		t.Fatal(err)
	}
	defer subject.Close()

	for place, server := range servers {
		if answered := throughPort(t, ports[place], server.site()); answered != fmt.Sprint(place) {
			t.Errorf("the door of %d led to %s", place, answered)
		}
	}

	subject.Close()
	if connection, err := net.DialTimeout("tcp", ports[0].String(), time.Second); err == nil {
		_ = connection.Close()
		t.Error("a door outlived its chain")
	}
	subject.Close()
}

// publishedOn relays one more loopback port to [server], as the server's
// forwarding rule publishes a band in front of its own port.
func publishedOn(t *testing.T, server far, port int) {
	t.Helper()
	inside, err := net.ResolveUDPAddr("udp", "127.0.0.1:"+listenPort(t, server.engine))
	if err != nil {
		t.Fatal(err)
	}
	outside, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = outside.Close() })
	go func() {
		ways := map[netip.AddrPort]*net.UDPConn{}
		defer func() {
			for _, way := range ways {
				_ = way.Close()
			}
		}()
		buffer := make([]byte, 2048)
		for {
			count, client, err := outside.ReadFromUDPAddrPort(buffer)
			if err != nil {
				return
			}
			way := ways[client]
			if way == nil {
				if way, err = net.DialUDP("udp", nil, inside); err != nil {
					return
				}
				ways[client] = way
				go func() {
					answer := make([]byte, 2048)
					for {
						count, err := way.Read(answer)
						if err != nil {
							return
						}
						_, _ = outside.WriteToUDPAddrPort(answer[:count], client)
					}
				}()
			}
			_, _ = way.Write(buffer[:count])
		}
	}()
}

// freeBand is two neighbouring loopback ports nobody listens on.
func freeBand(t *testing.T) int {
	t.Helper()
	for range 50 {
		first, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
		if err != nil {
			t.Fatal(err)
		}
		port := first.LocalAddr().(*net.UDPAddr).Port
		second, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port + 1})
		_ = first.Close()
		if err == nil {
			_ = second.Close()
			return port
		}
	}
	t.Fatal("no two neighbouring ports are free")
	return 0
}

func awaitSample(t *testing.T, subject *Router, what string, holds func(*Sample) bool) *Sample {
	t.Helper()
	for deadline := time.Now().Add(boundaryWait); ; time.Sleep(20 * time.Millisecond) {
		sample := subject.Sample()
		if holds(sample) {
			return sample
		}
		if time.Now().After(deadline) {
			t.Fatalf("%s never happened: %+v", what, sample)
		}
	}
}

func TestASessionMovesAlongThePublishedPortsAndKeepsCarrying(t *testing.T) {
	server := farServers(t, 1)[0]
	band := freeBand(t)
	publishedOn(t, server, band)
	publishedOn(t, server, band+1)
	subject, port := proxySession(t, server)
	throughPort(t, port, server.site())

	subject.SetPortHopping(int32(band), int32(band+1), 1, 1, 1)

	moved := awaitSample(t, subject, "a move", func(s *Sample) bool { return s.Hops > 0 })
	if moved.HopPort != int32(band) && moved.HopPort != int32(band+1) {
		t.Errorf("the session moved to %d, outside %d and the port after it", moved.HopPort, band)
	}
	throughPort(t, port, server.site())
	if sample := subject.Sample(); sample.HopReverts != 0 {
		t.Errorf("a published port was taken back: %+v", sample)
	}

	subject.SetPortHopping(0, 0, 0, 0, 0)
	throughPort(t, port, server.site())
}

func TestASessionComesBackFromAPortNobodyPublished(t *testing.T) {
	server := farServers(t, 1)[0]
	band := freeBand(t)
	subject, port := proxySession(t, server)
	throughPort(t, port, server.site())
	home := subject.Sample().HopPort

	connection, code := porttest.Speak(t, port, "user", "password",
		socks5.Target{Address: server.address, Port: farPort})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the port answered %d", code)
	}
	if err := connection.SetDeadline(time.Time{}); err != nil {
		t.Fatal(err)
	}
	go func() {
		for {
			if _, err := connection.Write(make([]byte, 600)); err != nil {
				return
			}
			time.Sleep(50 * time.Millisecond)
		}
	}()
	go func() { _, _ = io.Copy(io.Discard, connection) }()

	subject.SetPortHopping(int32(band), int32(band+1), 1, 1, 1)

	awaitSample(t, subject, "a way back", func(s *Sample) bool { return s.HopReverts > 0 && s.HopRejected > 0 })
	subject.SetPortHopping(0, 0, 0, 0, 0)
	awaitSample(t, subject, "the port of the server", func(s *Sample) bool { return s.HopPort == home })
	_ = connection.Close()
	throughPort(t, port, server.site())
}
