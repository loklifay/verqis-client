package awgrouter

import (
	"errors"
	"net"
	"net/netip"
	"os"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/sys/unix"
)

// systemInterface is a tun the kernel routes [route] into, as the VPN service
// hands one over. The caller owns the descriptor.
func systemInterface(t *testing.T, address netip.Addr, route netip.Prefix, mtu int32) int32 {
	t.Helper()
	descriptor, err := unix.Open("/dev/net/tun", unix.O_RDWR|unix.O_CLOEXEC, 0)
	if errors.Is(err, os.ErrNotExist) || errors.Is(err, os.ErrPermission) {
		t.Skip("this machine gives no tun device")
	}
	if err != nil {
		t.Fatal(err)
	}
	const name = "verqis0"
	request, err := unix.NewIfreq(name)
	if err != nil {
		t.Fatal(err)
	}
	request.SetUint16(unix.IFF_TUN | unix.IFF_NO_PI)
	if err := unix.IoctlIfreq(descriptor, unix.TUNSETIFF, request); err != nil {
		_ = unix.Close(descriptor)
		if errors.Is(err, unix.EPERM) {
			t.Skip("this user may not raise a tun device")
		}
		t.Fatal(err)
	}

	socket, err := unix.Socket(unix.AF_INET, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(socket)
	set := func(what uint, fill func(*unix.Ifreq) error) {
		t.Helper()
		request, err := unix.NewIfreq(name)
		if err != nil {
			t.Fatal(err)
		}
		if err := fill(request); err != nil {
			t.Fatal(err)
		}
		if err := unix.IoctlIfreq(socket, what, request); err != nil {
			t.Fatal(err)
		}
	}
	mask := net.CIDRMask(route.Bits(), 32)
	set(unix.SIOCSIFADDR, func(r *unix.Ifreq) error { return r.SetInet4Addr(address.AsSlice()) })
	set(unix.SIOCSIFNETMASK, func(r *unix.Ifreq) error { return r.SetInet4Addr(mask) })
	set(unix.SIOCSIFMTU, func(r *unix.Ifreq) error { r.SetUint32(uint32(mtu)); return nil })
	set(unix.SIOCSIFFLAGS, func(r *unix.Ifreq) error { r.SetUint16(unix.IFF_UP | unix.IFF_RUNNING); return nil })
	if err := unix.SetNonblock(descriptor, true); err != nil {
		t.Fatal(err)
	}
	return int32(descriptor)
}

func throughInterface(t *testing.T, site netip.AddrPort) string {
	t.Helper()
	connection, err := net.DialTimeout("tcp", site.String(), boundaryWait)
	if err != nil {
		t.Fatalf("%v was not reached through the interface: %v", site, err)
	}
	defer connection.Close()
	return hears(t, connection)
}

func tunnelSession(t *testing.T, subject *Router, server far) {
	t.Helper()
	descriptor := systemInterface(t, server.client, netip.PrefixFrom(server.client, 24), server.mtu)
	if err := subject.Start(descriptor, server.mtu, server.client.String()+"/32", server.configuration,
		tunnelEverything, "", "", 0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(subject.Stop)
}

func TestATunnelSessionCarriesWhatTheSystemRoutesIntoIt(t *testing.T) {
	server := farServers(t, 1)[0]
	subject := NewRouter(acceptingProtector{}, nil, nil)
	tunnelSession(t, subject, server)

	throughInterface(t, server.site())

	if sample := subject.Sample(); sample.TunnelReceivedBytes == 0 || sample.LastHandshakeSeconds == 0 {
		t.Errorf("the sample holds %+v", sample)
	}
	if err := subject.RaiseAgain(); err != nil {
		t.Fatal(err)
	}
	throughInterface(t, server.site())
}

func TestATunnelSessionMeasuresTheWayToItsServer(t *testing.T) {
	server := farServers(t, 1)[0]
	subject := NewRouter(acceptingProtector{}, nil, nil)
	tunnelSession(t, subject, server)
	throughInterface(t, server.site())

	measured, err := subject.MeasureMtuAmong("203.0.113.9," + server.address.String())
	if err != nil || measured != server.mtu {
		t.Errorf("measured %d, %v, want %d", measured, err, server.mtu)
	}
}

func TestAPathThatCutsPacketsUpMeasuresNarrow(t *testing.T) {
	const path = 1400
	server := farServers(t, 1)[0]
	subject := NewRouter(acceptingProtector{}, nil, nil)
	tunnelSession(t, subject, server)
	throughInterface(t, server.site())
	loopback, err := net.InterfaceByName("lo")
	if err != nil {
		t.Fatal(err)
	}
	narrowLoopback(t, path)
	t.Cleanup(func() { narrowLoopback(t, loopback.MTU) })

	measured, err := subject.MeasureMtuAmong(server.address.String())
	// The packet costs 60 bytes on the way, and the search stops within a step of the edge.
	if widest := int32(path - 60); err != nil || measured > widest || measured < widest-probeStep {
		t.Errorf("measured %d, %v, want at most %d", measured, err, widest)
	}

	// Outside a measurement a wide packet still arrives, in pieces.
	throughInterface(t, server.site())
}

func narrowLoopback(t *testing.T, mtu int) {
	t.Helper()
	socket, err := unix.Socket(unix.AF_INET, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(socket)
	request, err := unix.NewIfreq("lo")
	if err != nil {
		t.Fatal(err)
	}
	request.SetUint32(uint32(mtu))
	if err := unix.IoctlIfreq(socket, unix.SIOCSIFMTU, request); err != nil {
		t.Fatal(err)
	}
}

func TestATunnelSessionGoesThroughItsEntries(t *testing.T) {
	servers := farServers(t, 2)
	entry, exit := servers[0], servers[1]
	subject := NewRouter(acceptingProtector{}, nil, nil)
	if err := subject.AddEntry(entry.configuration, entry.client.String()+"/32", entry.mtu, ""); err != nil {
		t.Fatal(err)
	}
	tunnelSession(t, subject, exit)

	if answered := throughInterface(t, exit.site()); answered != "1" {
		t.Errorf("the exit answered as %s", answered)
	}

	subject.Stop()
	subject.ClearEntries()
	time.Sleep(50 * time.Millisecond)
	tunnelSession(t, subject, entry)
	if answered := throughInterface(t, entry.site()); answered != "0" {
		t.Errorf("without entries %s answered", answered)
	}
}

func TestAStoppedSessionClosesTheInterfaceItWasGiven(t *testing.T) {
	server := farServers(t, 1)[0]
	subject := NewRouter(acceptingProtector{}, nil, nil)
	tunnelSession(t, subject, server)
	if _, err := net.InterfaceByName("verqis0"); err != nil {
		t.Fatal(err)
	}

	subject.Stop()

	for deadline := time.Now().Add(boundaryWait); ; time.Sleep(20 * time.Millisecond) {
		if _, err := net.InterfaceByName("verqis0"); err != nil {
			return
		}
		if time.Now().After(deadline) {
			t.Fatal("the interface outlived its session")
		}
	}
}

// networks ties sockets to the links it is told of, as `Network.bindSocket` does.
type networks struct {
	mutex sync.Mutex
	known map[int64]int
}

func (n *networks) Bind(_ int32, channel int64) bool {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	if _, known := n.known[channel]; !known {
		return false
	}
	n.known[channel]++
	return true
}

type budgetCount struct{ spent atomic.Int32 }

func (b *budgetCount) Spent() { b.spent.Add(1) }

const secondNetwork = 101

func twoLinkSession(t *testing.T, server far, binder Binder, budget MeteredBudget) *Router {
	t.Helper()
	subject := NewRouter(acceptingProtector{}, binder, nil)
	subject.SetMeteredBudget(budget)
	descriptor := systemInterface(t, server.client, netip.PrefixFrom(server.client, 24), server.mtu)
	if err := subject.Start(descriptor, server.mtu, server.client.String()+"/32", server.configuration,
		tunnelEverything, "", "", 1); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(subject.Stop)
	// Up before the second link: the stock engine may answer both copies of an initiation.
	throughInterface(t, server.site())
	return subject
}

func TestASecondLinkCarriesTheSessionUntilItIsTakenAway(t *testing.T) {
	server := farServers(t, 1)[0]
	links := &networks{known: map[int64]int{secondNetwork: 0}}
	subject := twoLinkSession(t, server, links, nil)

	if err := subject.UseChannel(404, false, -1); err == nil {
		t.Error("a network the device cannot bind to was taken")
	}
	if err := subject.UseChannel(secondNetwork, false, -1); err != nil {
		t.Fatal(err)
	}
	throughInterface(t, server.site())

	sample := subject.Sample()
	if sample.Channels != 2 || subject.Channels() != 2 || sample.SecondChannel != secondNetwork {
		t.Errorf("%d links carry the session, the second is %d", sample.Channels, sample.SecondChannel)
	}
	if sample.SecondChannelSentBytes == 0 || sample.SecondChannelMeteredBytes != 0 {
		t.Errorf("the second link sent %d, metered %d", sample.SecondChannelSentBytes, sample.SecondChannelMeteredBytes)
	}
	if links.known[secondNetwork] == 0 {
		t.Error("no socket was tied to the second network")
	}

	if err := subject.UseChannel(0, false, -1); err != nil {
		t.Fatal(err)
	}
	throughInterface(t, server.site())
	if subject.Channels() != 1 {
		t.Errorf("%d links carry the session after the second left", subject.Channels())
	}
}

func TestAMeteredLinkStopsAtItsCeilingAndTheSessionGoesOn(t *testing.T) {
	const ceiling = 2_000
	server := farServers(t, 1)[0]
	budget := &budgetCount{}
	subject := twoLinkSession(t, server, &networks{known: map[int64]int{secondNetwork: 0}}, budget)

	if err := subject.UseChannel(secondNetwork, true, ceiling); err != nil {
		t.Fatal(err)
	}
	for range 20 {
		throughInterface(t, server.site())
	}

	awaitSample(t, subject, "the ceiling", func(*Sample) bool { return budget.spent.Load() > 0 })
	stopped := subject.Sample()
	for range 10 {
		throughInterface(t, server.site())
	}
	after := subject.Sample()
	if after.SecondChannelSentBytes != stopped.SecondChannelSentBytes {
		t.Errorf("the metered link went on sending, %d then %d", stopped.SecondChannelSentBytes, after.SecondChannelSentBytes)
	}
	if after.PrimaryChannelSentBytes <= stopped.PrimaryChannelSentBytes {
		t.Error("the first link stopped with the second")
	}
	if told := budget.spent.Load(); told != 1 {
		t.Errorf("the ceiling was told %d times", told)
	}

	if err := subject.UseChannel(secondNetwork, false, ceiling); err != nil {
		t.Fatal(err)
	}
	throughInterface(t, server.site())
	if free := subject.Sample(); free.SecondChannelSentBytes <= after.SecondChannelSentBytes {
		t.Error("a link said to be free again stayed behind its ceiling")
	}
}

// keeper is the owner of every flow: it refuses the ports it is told.
type keeper struct {
	strict  bool
	refused int
	mutex   sync.Mutex
	asked   []string
}

func (k *keeper) Strict() bool { return k.strict }

func (k *keeper) Admit(network, source string, _ int, target string, port int, local bool) int {
	k.mutex.Lock()
	defer k.mutex.Unlock()
	k.asked = append(k.asked, network+" "+source+" "+target)
	if port == k.refused && !local {
		return OwnerRefused
	}
	return OwnerAdmitted
}

func TestAFlowItsOwnerMayNotSendStaysOutOfTheTunnel(t *testing.T) {
	const closedPort = 81
	for name, strict := range map[string]bool{"a strict split": true, "a blocked app": false} {
		t.Run(name, func(t *testing.T) {
			server := farServers(t, 1)[0]
			forbidden := netip.AddrPortFrom(server.address, closedPort)
			reached := make(chan struct{}, 1)
			listener, err := server.stack.ListenTCPAddrPort(forbidden)
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() { _ = listener.Close() })
			go func() {
				if connection, err := listener.Accept(); err == nil {
					_ = connection.Close()
					reached <- struct{}{}
				}
			}()
			owner := &keeper{strict: strict, refused: closedPort}
			subject := NewRouter(acceptingProtector{}, nil, nil)
			subject.SetOwner(owner)
			tunnelSession(t, subject, server)

			throughInterface(t, server.site())
			if connection, err := net.DialTimeout("tcp", forbidden.String(), 2*time.Second); err == nil {
				_ = connection.Close()
				t.Error("a refused flow was opened")
			}

			select {
			case <-reached:
				t.Error("a refused flow reached the server")
			default:
			}
			owner.mutex.Lock()
			defer owner.mutex.Unlock()
			want := "tcp " + server.client.String() + " " + server.address.String()
			if len(owner.asked) < 2 || owner.asked[0] != want {
				t.Errorf("the owner was asked of %v, want %q", owner.asked, want)
			}
		})
	}
}

func TestAForbiddenDatagramIsRefusedAtOnce(t *testing.T) {
	server := farServers(t, 1)[0]
	subject := NewRouter(acceptingProtector{}, nil, nil)
	site := server.site()
	descriptor := systemInterface(t, server.client, netip.PrefixFrom(server.client, 24), server.mtu)
	if err := subject.Start(descriptor, server.mtu, server.client.String()+"/32", server.configuration,
		`{"default":"tunnel","rules":[{"kind":"ip","value":"`+site.Addr().String()+`/32","direction":"block"}]}`,
		"", "", 0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(subject.Stop)

	connection, err := net.Dial("udp", site.String())
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	_ = connection.SetDeadline(time.Now().Add(boundaryWait))
	if _, err := connection.Write(make([]byte, 1200)); err != nil {
		t.Fatal(err)
	}
	if _, err := connection.Read(make([]byte, 1)); !errors.Is(err, unix.ECONNREFUSED) {
		t.Errorf("the program heard %v, want its connection refused", err)
	}
}
