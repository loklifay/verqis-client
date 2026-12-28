package ephemeral

import (
	"errors"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"verqis.local/pqpsk"
)

// fakeDevice keeps peers the way amneziawg-go does as far as this peer cares:
// an address belongs to one peer at a time, and adding it to another moves it.
type fakeDevice struct {
	mutex    sync.Mutex
	peers    []pqpsk.Peer
	commands [][]string
	refuses  bool
}

func (d *fakeDevice) Peers() ([]pqpsk.Peer, error) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	out := make([]pqpsk.Peer, len(d.peers))
	for index, peer := range d.peers {
		peer.AllowedIPs = slices.Clone(peer.AllowedIPs)
		out[index] = peer
	}
	return out, nil
}

func (d *fakeDevice) Set(lines []string) error {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	if d.refuses {
		return errors.New("uapi: timeout")
	}
	d.commands = append(d.commands, lines)
	current := -1
	updateOnly := false
	for index := 0; index < len(lines); index++ {
		key, value, _ := strings.Cut(lines[index], "=")
		switch key {
		case "public_key":
			public, _ := pqpsk.ParseHexKey(value)
			current = d.find(public)
			updateOnly = index+1 < len(lines) && lines[index+1] == "update_only=true"
			if current < 0 && !updateOnly {
				d.peers = append(d.peers, pqpsk.Peer{PublicKey: public})
				current = len(d.peers) - 1
			}
		case "preshared_key":
			if current >= 0 {
				d.peers[current].PresharedKey, _ = pqpsk.ParseHexKey(value)
			}
		case "endpoint":
			if current >= 0 {
				d.peers[current].Endpoint = netip.MustParseAddrPort(value)
			}
		case "replace_allowed_ips":
			if current >= 0 {
				d.peers[current].AllowedIPs = nil
			}
		case "allowed_ip":
			if current >= 0 {
				prefix := netip.MustParsePrefix(value)
				for other := range d.peers {
					d.peers[other].AllowedIPs = slices.DeleteFunc(d.peers[other].AllowedIPs, func(held netip.Prefix) bool { return held == prefix })
				}
				d.peers[current].AllowedIPs = append(d.peers[current].AllowedIPs, prefix)
			}
		case "remove":
			if current >= 0 {
				d.peers = slices.Delete(d.peers, current, current+1)
				current = -1
			}
		}
	}
	return nil
}

func (d *fakeDevice) find(public pqpsk.Key) int {
	return slices.IndexFunc(d.peers, func(peer pqpsk.Peer) bool { return peer.PublicKey == public })
}

func (d *fakeDevice) peer(public pqpsk.Key) (pqpsk.Peer, bool) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	index := d.find(public)
	if index < 0 {
		return pqpsk.Peer{}, false
	}
	return d.peers[index], true
}

func (d *fakeDevice) update(public pqpsk.Key, change func(*pqpsk.Peer)) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	if index := d.find(public); index >= 0 {
		change(&d.peers[index])
	}
}

type clock struct {
	mutex sync.Mutex
	at    time.Time
}

func (c *clock) now() time.Time {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	return c.at
}

func (c *clock) advance(by time.Duration) {
	c.mutex.Lock()
	c.at = c.at.Add(by)
	c.mutex.Unlock()
}

var (
	ownerKey      = pqpsk.Key{1}
	neighbourKey  = pqpsk.Key{2}
	ephemeralKey  = pqpsk.Key{9}
	installation  = pqpsk.Key{5}
	ownerAddress  = netip.MustParsePrefix("10.8.1.2/32")
	ownerAddress6 = netip.MustParsePrefix("fd00::2/128")
	start         = time.Unix(1_800_000_000, 0)
)

func setup(t *testing.T) (*fakeDevice, *clock, *Registry, string) {
	t.Helper()
	device := &fakeDevice{peers: []pqpsk.Peer{
		{PublicKey: ownerKey, PresharedKey: installation, AllowedIPs: []netip.Prefix{ownerAddress, ownerAddress6}, LastHandshake: start.Add(-time.Minute)},
		{PublicKey: neighbourKey, AllowedIPs: []netip.Prefix{netip.MustParsePrefix("10.8.1.3/32")}},
	}}
	clock := &clock{at: start}
	ledger := filepath.Join(t.TempDir(), "ledger")
	return device, clock, NewRegistry(device, ledger, clock.now), ledger
}

func begin(t *testing.T, device *fakeDevice, registry *Registry) *Record {
	t.Helper()
	owner, err := registry.Owner(netip.MustParseAddr("10.8.1.2"))
	if err != nil {
		t.Fatal(err)
	}
	if owner.PublicKey != ownerKey || owner.PresharedKey != installation {
		t.Fatalf("the owner is %s", owner.PublicKey)
	}
	entry, err := registry.Begin(owner, pqpsk.Offered{Public: ephemeralKey, PSK: pqpsk.Key{7}})
	if err != nil {
		t.Fatal(err)
	}
	return entry
}

func shakeHands(device *fakeDevice, public pqpsk.Key, at time.Time) {
	device.update(public, func(peer *pqpsk.Peer) { peer.LastHandshake = at })
}

func reconcileOnce(t *testing.T, registry *Registry) {
	t.Helper()
	if err := registry.Reconcile(); err != nil {
		t.Fatal(err)
	}
}

func addressesOf(device *fakeDevice, public pqpsk.Key) []netip.Prefix {
	peer, _ := device.peer(public)
	return peer.AllowedIPs
}

func TestTheOwnerKeepsItsAddressesUntilTheEphemeralKeyShakesHands(t *testing.T) {
	device, clock, registry, _ := setup(t)
	entry := begin(t, device, registry)

	ephemeral, found := device.peer(ephemeralKey)
	if !found || ephemeral.PresharedKey != (pqpsk.Key{7}) || len(ephemeral.AllowedIPs) != 0 {
		t.Fatalf("the ephemeral peer = %+v, %v", ephemeral, found)
	}
	reconcileOnce(t, registry)
	if len(addressesOf(device, ownerKey)) != 2 {
		t.Fatal("the owner lost its addresses before the switch")
	}

	clock.advance(2 * time.Second)
	shakeHands(device, ephemeralKey, clock.now())
	reconcileOnce(t, registry)
	if !slices.Equal(addressesOf(device, ephemeralKey), []netip.Prefix{ownerAddress, ownerAddress6}) {
		t.Fatalf("the ephemeral peer holds %v", addressesOf(device, ephemeralKey))
	}
	if len(addressesOf(device, ownerKey)) != 0 {
		t.Fatalf("the owner still holds %v", addressesOf(device, ownerKey))
	}
	if !registry.Await(entry, time.Second) {
		t.Fatal("a confirmed peer was not reported confirmed")
	}
	owner, _ := device.peer(ownerKey)
	if owner.PresharedKey != installation {
		t.Fatal("the installation peer was changed")
	}
}

func TestAPeerThatNeverShakesHandsIsTakenAway(t *testing.T) {
	device, clock, registry, _ := setup(t)
	entry := begin(t, device, registry)

	clock.advance(pendingTimeout + time.Second)
	reconcileOnce(t, registry)
	if _, found := device.peer(ephemeralKey); found {
		t.Fatal("the ephemeral peer outlived its wait")
	}
	if len(addressesOf(device, ownerKey)) != 2 {
		t.Fatal("the owner lost its addresses")
	}
	if registry.Await(entry, time.Second) {
		t.Fatal("an expired peer was reported confirmed")
	}
}

func confirmed(t *testing.T) (*fakeDevice, *clock, *Registry, string) {
	t.Helper()
	device, clock, registry, ledger := setup(t)
	begin(t, device, registry)
	clock.advance(time.Second)
	shakeHands(device, ephemeralKey, clock.now())
	reconcileOnce(t, registry)
	return device, clock, registry, ledger
}

func TestTheOwnerShakingHandsAgainEndsTheEphemeralPeer(t *testing.T) {
	device, clock, registry, _ := confirmed(t)

	clock.advance(time.Minute)
	shakeHands(device, ownerKey, clock.now())
	reconcileOnce(t, registry)
	if _, found := device.peer(ephemeralKey); found {
		t.Fatal("the ephemeral peer outlived its client coming back")
	}
	if !slices.Equal(addressesOf(device, ownerKey), []netip.Prefix{ownerAddress, ownerAddress6}) {
		t.Fatalf("the owner holds %v", addressesOf(device, ownerKey))
	}
}

func TestSyncconfDoesNotSilentlyDropTheEphemeralPeer(t *testing.T) {
	device, _, registry, ledger := confirmed(t)
	device.update(ephemeralKey, func(peer *pqpsk.Peer) { peer.ReceivedBytes, peer.SentBytes = 100, 50 })
	reconcileOnce(t, registry)

	if err := device.Set([]string{
		"public_key=" + ephemeralKey.Hex(), "remove=true",
		"public_key=" + ownerKey.Hex(), "update_only=true",
		"allowed_ip=" + ownerAddress.String(), "allowed_ip=" + ownerAddress6.String(),
	}); err != nil {
		t.Fatal(err)
	}
	reconcileOnce(t, registry)

	ephemeral, found := device.peer(ephemeralKey)
	if !found || ephemeral.PresharedKey != (pqpsk.Key{7}) || len(ephemeral.AllowedIPs) != 2 {
		t.Fatalf("the ephemeral peer = %+v, %v", ephemeral, found)
	}
	if len(addressesOf(device, ownerKey)) != 0 {
		t.Fatal("the owner kept addresses the session is on")
	}
	text, err := os.ReadFile(ledger)
	if err != nil {
		t.Fatal(err)
	}
	want := "ephemeral " + ephemeralKey.String() + " " + ownerKey.String() + "\n" +
		"retired " + ownerKey.String() + " 100 50\n"
	if string(text) != want {
		t.Fatalf("the ledger reads\n%s\nwant\n%s", text, want)
	}
}

func TestAPeerBroughtBackIsReachedWhereItsClientWas(t *testing.T) {
	device, _, registry, _ := confirmed(t)
	endpoint := netip.MustParseAddrPort("203.0.113.7:40000")
	device.update(ephemeralKey, func(peer *pqpsk.Peer) { peer.Endpoint = endpoint })
	reconcileOnce(t, registry)

	if err := device.Set([]string{"public_key=" + ephemeralKey.Hex(), "remove=true"}); err != nil {
		t.Fatal(err)
	}
	reconcileOnce(t, registry)
	if ephemeral, found := device.peer(ephemeralKey); !found || ephemeral.Endpoint != endpoint {
		t.Fatalf("the ephemeral peer = %+v, %v", ephemeral, found)
	}
}

func TestARefusedDropIsTriedAgain(t *testing.T) {
	device, clock, registry, _ := confirmed(t)
	clock.advance(time.Minute)
	shakeHands(device, ownerKey, clock.now())
	device.refuses = true
	if err := registry.Reconcile(); err == nil {
		t.Fatal("a refused change was reported done")
	}
	device.refuses = false
	reconcileOnce(t, registry)
	if _, found := device.peer(ephemeralKey); found {
		t.Fatal("the ephemeral peer was left behind")
	}
	if len(addressesOf(device, ownerKey)) != 2 {
		t.Fatal("the owner did not get its addresses back")
	}
}

func TestAnOfferedKeyOfAnotherPeerIsRefused(t *testing.T) {
	device, _, registry, _ := setup(t)
	owner, err := registry.Owner(netip.MustParseAddr("10.8.1.2"))
	if err != nil {
		t.Fatal(err)
	}
	for _, taken := range []pqpsk.Key{ownerKey, neighbourKey} {
		if _, err := registry.Begin(owner, pqpsk.Offered{Public: taken, PSK: pqpsk.Key{7}}); err != ErrKeyTaken {
			t.Fatalf("Begin = %v", err)
		}
	}
	neighbour, _ := device.peer(neighbourKey)
	if !neighbour.PresharedKey.IsZero() || len(neighbour.AllowedIPs) != 1 {
		t.Fatalf("the neighbour was changed: %+v", neighbour)
	}
}

func TestARevokedOwnerTakesItsEphemeralPeerWithIt(t *testing.T) {
	device, _, registry, _ := confirmed(t)
	if err := device.Set([]string{"public_key=" + ownerKey.Hex(), "remove=true"}); err != nil {
		t.Fatal(err)
	}
	reconcileOnce(t, registry)
	if _, found := device.peer(ephemeralKey); found {
		t.Fatal("a revoked access keeps its session on the ephemeral key")
	}
	if _, found := device.peer(ownerKey); found {
		t.Fatal("the revoked owner was brought back")
	}
}

func TestASilentEphemeralPeerGivesItsAddressesBack(t *testing.T) {
	device, clock, registry, _ := confirmed(t)
	clock.advance(idleTimeout + time.Minute)
	reconcileOnce(t, registry)
	if _, found := device.peer(ephemeralKey); found {
		t.Fatal("a silent ephemeral peer was kept")
	}
	if len(addressesOf(device, ownerKey)) != 2 {
		t.Fatal("the owner did not get its addresses back")
	}
}

func TestASecondExchangeReplacesTheFirst(t *testing.T) {
	device, _, registry, _ := confirmed(t)

	owner, err := registry.Owner(netip.MustParseAddr("10.8.1.2"))
	if err != nil || owner.PublicKey != ownerKey {
		t.Fatalf("the address on the ephemeral peer answered for %s, %v", owner.PublicKey, err)
	}
	if _, err := registry.Begin(owner, pqpsk.Offered{Public: pqpsk.Key{10}, PSK: pqpsk.Key{11}}); err != nil {
		t.Fatal(err)
	}
	if _, found := device.peer(ephemeralKey); found {
		t.Fatal("the first ephemeral peer stayed")
	}
	if len(addressesOf(device, ownerKey)) != 2 {
		t.Fatal("the owner did not get its addresses back between the two")
	}
}

func TestAnAddressNoPeerHoldsIsRefused(t *testing.T) {
	_, _, registry, _ := setup(t)
	if _, err := registry.Owner(netip.MustParseAddr("10.8.1.77")); err != ErrUnknownPeer {
		t.Fatalf("Owner = %v", err)
	}
}

func TestAClientGoesThroughTheWholeExchange(t *testing.T) {
	device := &fakeDevice{peers: []pqpsk.Peer{
		{PublicKey: ownerKey, PresharedKey: installation, AllowedIPs: []netip.Prefix{netip.MustParsePrefix("127.0.0.1/32")}},
	}}
	registry := NewRegistry(device, "", time.Now)
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() { _ = Serve(listener, registry) }()

	connection, err := net.Dial("tcp", listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	proposal, err := pqpsk.Propose(connection, installation)
	if err != nil {
		t.Fatal(err)
	}
	public, _ := pqpsk.PublicKeyOf(proposal.Private)

	deadline := time.Now().Add(5 * time.Second)
	for {
		if ephemeral, found := device.peer(public); found {
			if ephemeral.PresharedKey != proposal.PSK {
				t.Fatal("the server set another preshared key")
			}
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the ephemeral peer never appeared")
		}
		time.Sleep(10 * time.Millisecond)
	}
	shakeHands(device, public, time.Now())
	go func() {
		for range 20 {
			_ = registry.Reconcile()
			time.Sleep(20 * time.Millisecond)
		}
	}()
	if err := pqpsk.Confirm(connection); err != nil {
		t.Fatal(err)
	}
	if addresses := addressesOf(device, public); len(addresses) != 1 {
		t.Fatalf("the ephemeral peer holds %v", addresses)
	}
}

func TestAStoppingPeerGivesEveryAddressBack(t *testing.T) {
	device, _, registry, _ := confirmed(t)
	if err := registry.DropAll(); err != nil {
		t.Fatal(err)
	}
	if _, found := device.peer(ephemeralKey); found {
		t.Fatal("an ephemeral peer outlived the peer that keeps it")
	}
	if len(addressesOf(device, ownerKey)) != 2 {
		t.Fatal("the owner did not get its addresses back")
	}
}
