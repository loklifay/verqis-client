package awg

import (
	"net/netip"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"

	"verqis-awg-router/router"

	"verqis.local/wgextras"
)

// obfuscated is the configuration string `WireguardConfig.toWgUserspaceString`
// produces for an AmneziaWG profile with every parameter set, in the same order
// and the same spelling.
const obfuscated = "private_key=e8c1f2a4b5d6079e8f1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f70\n" +
	"jc=4\n" +
	"jmin=40\n" +
	"jmax=70\n" +
	"s1=15\n" +
	"s2=25\n" +
	"s3=35\n" +
	"s4=30\n" +
	"h1=1\n" +
	"h2=2\n" +
	"h3=3\n" +
	"h4=4-8\n" +
	"i1=<b 0xf1e2>\n" +
	"i2=<b 0xf1e3>\n" +
	"i3=<b 0xf1e4>\n" +
	"i4=<b 0xf1e5>\n" +
	"i5=<b 0xf1e6>\n" +
	"header_protection_key=101112131415161718191a1b1c1d1e1f" +
	"202122232425262728292a2b2c2d2e2f\n" +
	"content_padding_addition=8-16\n" +
	"rekey_after_time=100\n" +
	"rekey_timeout=5\n" +
	"reject_after_time=180\n" +
	"keepalive_timeout=10\n" +
	"max_handshake_attempts=18\n" +
	"random_trailers=1\n" +
	"disable_cookies=0\n" +
	"replace_peers=true\n" +
	"public_key=9f8e7d6c5b4a39281706f5e4d3c2b1a0918273645546372819a0b1c2d3e4f506\n" +
	"allowed_ip=0.0.0.0/0\n" +
	"allowed_ip=::/0\n" +
	"endpoint=203.0.113.10:51820\n" +
	"persistent_keepalive_interval=25\n" +
	"preshared_key=00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff\n"

func hopPlan() wgextras.HopPlan {
	return wgextras.HopPlan{
		From:      20000,
		To:        20009,
		MinPeriod: 25 * time.Second,
		MaxPeriod: 70 * time.Second,
		SettleFor: 10 * time.Second,
	}
}

func started(t *testing.T, configuration string) *Tunnel {
	t.Helper()

	tunnel, err := Start(Options{
		Device:        router.NewDevice("awg0", 1280),
		Configuration: configuration,
	})
	if err != nil {
		t.Fatalf("the tunnel did not start: %v", err)
	}
	t.Cleanup(tunnel.Close)
	return tunnel
}

// Reading the configuration back is the only way to know a parameter arrived,
// since a key the device silently ignored is no error.
func TestEveryObfuscationParameterReachesTheDevice(t *testing.T) {
	tunnel := started(t, obfuscated)

	readBack, err := tunnel.device.IpcGet()
	if err != nil {
		t.Fatalf("the configuration could not be read back: %v", err)
	}
	lines := make(map[string]string)
	for line := range strings.SplitSeq(readBack, "\n") {
		if key, value, found := strings.Cut(line, "="); found {
			lines[key] = value
		}
	}

	for key, want := range map[string]string{
		"jc":                       "4",
		"jmin":                     "40",
		"jmax":                     "70",
		"s1":                       "15",
		"s2":                       "25",
		"s3":                       "35",
		"s4":                       "30",
		"h1":                       "1",
		"h2":                       "2",
		"h3":                       "3",
		"h4":                       "4-8",
		"i1":                       "<b 0xf1e2>",
		"i5":                       "<b 0xf1e6>",
		"content_padding_addition": "8-16",
		"rekey_after_time":         "100",
		"rekey_timeout":            "5",
		"reject_after_time":        "180",
		"keepalive_timeout":        "10",
		"max_handshake_attempts":   "18",
		"random_trailers":          "1",
		"disable_cookies":          "0",
		"header_protection_key": "101112131415161718191a1b1c1d1e1f" +
			"202122232425262728292a2b2c2d2e2f",
		"public_key": "9f8e7d6c5b4a39281706f5e4d3c2b1a0918273645546372819a0b1c2d3e4f506",
		"endpoint":   "203.0.113.10:51820",
	} {
		if got := lines[key]; got != want {
			t.Errorf("%s = %q, want %q", key, got, want)
		}
	}
}

// A configuration the device refuses has to be an error and not a tunnel that
// comes up without the parameter it was asked for.
func TestARefusedConfigurationDoesNotStart(t *testing.T) {
	_, err := Start(Options{
		Device:        router.NewDevice("awg0", 1280),
		Configuration: "private_key=not a key\n",
	})
	if err == nil {
		t.Fatal("a tunnel started on a configuration the device could not read")
	}
}

// The three keys the screen reads come out of the UAPI of the device and
// nowhere else.
func TestStatisticsComeFromTheSameKeys(t *testing.T) {
	reading := engineReadingOf(
		"public_key=9f8e7d6c5b4a39281706f5e4d3c2b1a0918273645546372819a0b1c2d3e4f506\n" +
			"last_handshake_time_sec=1700000000\n" +
			"last_handshake_time_nsec=12345\n" +
			"tx_bytes=2048\n" +
			"rx_bytes=4096\n",
	)
	if reading.Received != 4096 || reading.Sent != 2048 {
		t.Errorf("bytes = %d/%d, want 4096/2048", reading.Received, reading.Sent)
	}
	if reading.Handshake != 1700000000 {
		t.Errorf("handshake = %d", reading.Handshake)
	}

	empty := engineReadingOf("private_key=00\n")
	if empty.Received|empty.Sent != 0 || empty.Handshake != 0 {
		t.Errorf(
			"a device that carried nothing reports %d/%d/%d",
			empty.Received, empty.Sent, empty.Handshake,
		)
	}
}

// Counters sum over both peers and the handshake is the newest of the two,
// whichever the engine listed last.
func TestStatisticsOfASessionOnTwoPeersAddUp(t *testing.T) {
	dump := "public_key=" + strings.Repeat("a", 64) + "\n" +
		"last_handshake_time_sec=1700000500\n" +
		"tx_bytes=1000\n" +
		"rx_bytes=2000\n" +
		"public_key=" + strings.Repeat("b", 64) + "\n" +
		"endpoint=203.0.113.10:20050\n" +
		"last_handshake_time_sec=1700000100\n" +
		"tx_bytes=30\n" +
		"rx_bytes=40\n"

	screen := engineReadingOf(dump)
	if screen.Received != 2040 || screen.Sent != 1030 {
		t.Errorf("bytes = %d/%d, want 2040/1030 across both peers", screen.Received, screen.Sent)
	}
	if screen.Handshake != 1700000500 {
		t.Errorf("handshake = %d, want the newest of the two", screen.Handshake)
	}

	hop := readingOf(screen)
	if hop.Received != screen.Received || hop.Sent != screen.Sent {
		t.Errorf(
			"the hop read %d/%d where the screen reads %d/%d",
			hop.Received, hop.Sent, screen.Received, screen.Sent,
		)
	}
}

// The four things a hop is decided on come from the same dump as the counters,
// and the endpoint stays with the key it was listed under.
func TestAHopReadsTheEntranceOffTheEngine(t *testing.T) {
	reading := readingOf(engineReadingOf(
		"private_key=00\n" +
			"public_key=9f8e7d6c5b4a39281706f5e4d3c2b1a0918273645546372819a0b1c2d3e4f506\n" +
			"endpoint=203.0.113.10:20050\n" +
			"tx_bytes=2048\n" +
			"rx_bytes=4096\n",
	))
	if want := "9f8e7d6c5b4a39281706f5e4d3c2b1a0918273645546372819a0b1c2d3e4f506"; reading.PeerKey != want {
		t.Errorf("peer = %q, want the key the endpoint was listed under", reading.PeerKey)
	}
	if got := reading.Endpoint.String(); got != "203.0.113.10:20050" {
		t.Errorf("endpoint = %q, want the address with its entrance", got)
	}
	if reading.Received != 4096 || reading.Sent != 2048 {
		t.Errorf("bytes = %d/%d, want 4096/2048", reading.Received, reading.Sent)
	}
}

// A tunnel that has resolved nothing yet names no peer, and a hop onto a port
// of no address is the one thing that must never be tried.
func TestAHopReadsNoPeerBeforeThereIsAnEndpoint(t *testing.T) {
	reading := readingOf(engineReadingOf("public_key=9f8e\nrx_bytes=0\ntx_bytes=0\n"))
	if reading.PeerKey != "" {
		t.Errorf("peer = %q, want none until there is an endpoint to go with it", reading.PeerKey)
	}
	if reading.Endpoint.IsValid() {
		t.Errorf("endpoint = %v, want none", reading.Endpoint)
	}
}

// A live tunnel takes the plan and reports where it stands, which is the whole
// of what crosses into Kotlin.
func TestALiveTunnelTakesAHopPlanAndReportsIt(t *testing.T) {
	tunnel := started(t, obfuscated)

	if state := tunnel.HopState(); state.Hops != 0 || state.Port != 0 {
		t.Errorf("state = %+v, want a session that has not moved", state)
	}
	tunnel.SetHopPlan(wgextras.HopPlan{
		From:      20000,
		To:        20099,
		MinPeriod: 25 * time.Second,
		MaxPeriod: 70 * time.Second,
		SettleFor: 10 * time.Second,
	})
	if state := tunnel.HopState(); state.Hops != 0 {
		t.Errorf("hops = %d, want none before a cadence has passed", state.Hops)
	}
}

// A live tunnel reports through the same path: reading the counters of a device
// that is up must not answer with zeros because the parse gave up.
func TestALiveTunnelAnswersItsCounters(t *testing.T) {
	tunnel := started(t, obfuscated)

	if _, _, handshake := tunnel.Statistics(); handshake != 0 {
		t.Errorf("a tunnel that never handshook reports %d", handshake)
	}
}

// The socket AmneziaWG sends through is checked, not assumed: an unprotected
// one would send the tunnel through the tunnel.
func TestAnUnprotectedTunnelSocketIsRefused(t *testing.T) {
	_, err := Start(Options{
		Device:        router.NewDevice("awg0", 1280),
		Configuration: obfuscated,
		Protector:     refusingProtector{},
	})
	if err == nil {
		t.Fatal("a tunnel started on a socket that could not be protected")
	}
}

type refusingProtector struct{}

func (refusingProtector) Protect(int) bool { return false }

// What waking the tunnel needs is in the configuration it was raised with: the
// peers with their keepalive, and how long the far end keeps a session.
func TestTheSessionIsReadOutOfTheConfiguration(t *testing.T) {
	peers, lifetime := sessionOf(obfuscated)

	if len(peers) != 1 {
		t.Fatalf("the configuration named %d peers, want 1", len(peers))
	}
	if peers[0].publicKey != "9f8e7d6c5b4a39281706f5e4d3c2b1a0918273645546372819a0b1c2d3e4f506" {
		t.Errorf("public key = %q", peers[0].publicKey)
	}
	if peers[0].keepalive != "25" {
		t.Errorf("keepalive = %q, want 25", peers[0].keepalive)
	}
	if lifetime != 180*time.Second {
		t.Errorf("lifetime = %v, want 180s", lifetime)
	}
}

// A set that spells its parameters as ranges is read at the short end: the
// session is only certainly gone once the shortest life the far end could have
// drawn has passed.
func TestARangedLifetimeIsReadAtItsShortEnd(t *testing.T) {
	if _, lifetime := sessionOf("reject_after_time=3600-7200\n"); lifetime != 3600*time.Second {
		t.Errorf("lifetime = %v, want 3600s", lifetime)
	}
	// A plain WireGuard config has no such parameter, so the engine's own life applies.
	if _, lifetime := sessionOf("private_key=00\n"); lifetime != device.RejectAfterTime {
		t.Errorf("lifetime = %v, want the engine default", lifetime)
	}
}

// The far end may answer as late as the long end of its range: anything
// shorter would call a live session unheard.
func TestTheAnswerIsAwaitedToTheLongEnd(t *testing.T) {
	cases := map[string]time.Duration{
		"keepalive_timeout=25-35\n":  35 * time.Second,
		"keepalive_timeout=20\n":     20 * time.Second,
		"private_key=00\n":           device.KeepaliveTimeout,
		"keepalive_timeout=junk\n":   device.KeepaliveTimeout,
		"keepalive_timeout=5-junk\n": device.KeepaliveTimeout,
	}
	for configuration, want := range cases {
		if got := answerWithinOf(configuration); got != want {
			t.Errorf("answerWithinOf(%q) = %v, want %v", configuration, got, want)
		}
	}
}

// Whether to nudge the session or open a new one is decided on the wall clock,
// which is the one thing a suspend does not distort.
func TestASessionIsHeldUntilItsLifetimeHasPassed(t *testing.T) {
	tunnel := started(t, obfuscated)
	now := time.Unix(1_700_000_000, 0)

	if tunnel.holds(0, now) {
		t.Error("a tunnel that never handshook was called a live session")
	}
	if !tunnel.holds(now.Add(-179*time.Second).Unix(), now) {
		t.Error("a session a second short of its life was given up on")
	}
	if tunnel.holds(now.Add(-181*time.Second).Unix(), now) {
		t.Error("a session the far end has dropped was called live")
	}
}

// A restart replaces the socket and the keys and nothing else: everything the
// tunnel was configured with is still there, and the peer is still one peer.
func TestARestartKeepsTheConfiguration(t *testing.T) {
	tunnel := started(t, obfuscated)

	if err := tunnel.Restart(); err != nil {
		t.Fatalf("the tunnel did not restart: %v", err)
	}

	readBack, err := tunnel.device.IpcGet()
	if err != nil {
		t.Fatalf("the configuration could not be read back: %v", err)
	}
	lines := make(map[string]string)
	peers := 0
	for line := range strings.SplitSeq(readBack, "\n") {
		key, value, found := strings.Cut(line, "=")
		if !found {
			continue
		}
		if key == "public_key" {
			peers++
		}
		lines[key] = value
	}

	if peers != 1 {
		t.Errorf("the device holds %d peers after a restart, want 1", peers)
	}
	if got := lines["persistent_keepalive_interval"]; got != "25" {
		t.Errorf("keepalive = %q, want the one it was given back", got)
	}
	if got := lines["jc"]; got != "4" {
		t.Errorf("jc = %q, want the obfuscation to have survived", got)
	}
}

// A box that recognised the session remembers it by its five-tuple, so the
// socket a restart opens must not be on the port the old one had.
func TestARestartTakesAnotherPort(t *testing.T) {
	tunnel := started(t, obfuscated)
	before := listenPortOf(t, tunnel)

	if err := tunnel.Restart(); err != nil {
		t.Fatalf("the tunnel did not restart: %v", err)
	}

	if after := listenPortOf(t, tunnel); after == before {
		t.Errorf("the session came back on port %s, the one it had", after)
	}
}

func listenPortOf(t *testing.T, tunnel *Tunnel) string {
	t.Helper()
	readBack, err := tunnel.device.IpcGet()
	if err != nil {
		t.Fatalf("the configuration could not be read back: %v", err)
	}
	for line := range strings.SplitSeq(readBack, "\n") {
		if port, found := strings.CutPrefix(line, "listen_port="); found {
			return port
		}
	}
	t.Fatal("the device answers with no listen port")
	return ""
}

// A restart that could not reopen its socket must still restore the peers' keepalive interval.
func TestARestartThatFailedGivesTheKeepaliveBack(t *testing.T) {
	protector := &onceProtector{}
	tunnel, err := Start(Options{
		Device:        router.NewDevice("awg0", 1280),
		Configuration: obfuscated,
		Protector:     protector,
	})
	if err != nil {
		t.Fatalf("the tunnel did not start: %v", err)
	}
	t.Cleanup(tunnel.Close)

	protector.refuse()
	if err := tunnel.Restart(); err == nil {
		t.Fatal("a restart on a socket that could not be protected reported success")
	}

	readBack, err := tunnel.device.IpcGet()
	if err != nil {
		t.Fatalf("the configuration could not be read back: %v", err)
	}
	// The engine omits the key entirely when the interval is zero.
	intervals := 0
	for line := range strings.SplitSeq(readBack, "\n") {
		key, value, found := strings.Cut(line, "=")
		if !found || key != "persistent_keepalive_interval" {
			continue
		}
		intervals++
		if value != "25" {
			t.Errorf("keepalive = %q, want the one the peer was configured with", value)
		}
	}
	if intervals != 1 {
		t.Errorf("the device answers with %d keepalive intervals, want 1", intervals)
	}
}

// onceProtector lets the sockets of the first bind through and refuses every
// one after it, which is the shape of a protect that stops answering under a
// session that is already up.
type onceProtector struct {
	mutex    sync.Mutex
	refusing bool
}

func (p *onceProtector) refuse() {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	p.refusing = true
}

func (p *onceProtector) Protect(int) bool {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	return !p.refusing
}

// A session that is not hopping still reports its entrance from the last engine reading.
func TestTheEntranceIsNamedOnASessionThatIsNotHopping(t *testing.T) {
	tunnel := &Tunnel{hopper: wgextras.NewHopper()}
	tunnel.entrance.Store(20050)

	if port := tunnel.HopState().Port; port != 20050 {
		t.Errorf("entrance = %d, want the one the last reading found", port)
	}
}

// Where a hop has been decided the hopper writes the new port before any reading confirms it.
func TestAHoppingSessionIsNamedByTheHopper(t *testing.T) {
	tunnel := &Tunnel{hopper: wgextras.NewHopper()}
	tunnel.hopper.SetPlan(hopPlan())
	tunnel.entrance.Store(20050)
	tunnel.hopper.Tick(time.Now(), wgextras.HopReading{
		PeerKey:  "peer",
		Endpoint: netip.AddrPortFrom(netip.MustParseAddr("198.51.100.7"), 20003),
	})

	if port := tunnel.HopState().Port; port != 20003 {
		t.Errorf("entrance = %d, want the one the hopper stands on", port)
	}
}

// Without a band to move inside the loop stays asleep, and a plan wakes it by itself.
func TestASessionWithNoBandHasNoCadence(t *testing.T) {
	tunnel := &Tunnel{hopper: wgextras.NewHopper(), hopWake: make(chan struct{}, 1)}

	tunnel.SetHopPlan(wgextras.HopPlan{})
	if !tunnel.hopper.Idle() {
		t.Error("a session with no band to move inside kept a cadence")
	}

	tunnel.SetHopPlan(hopPlan())
	if tunnel.hopper.Idle() {
		t.Error("a session with a band has no cadence")
	}
}
