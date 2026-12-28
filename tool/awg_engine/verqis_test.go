// Copied into device/ by tool/awg_engine_patch.dart.
package device_test

import (
	"bytes"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"net/netip"
	"runtime"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/conn/bindtest"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/tuntest"
)

var addresses = [2]netip.Addr{
	netip.MustParseAddr("10.8.1.1"),
	netip.MustParseAddr("10.8.1.2"),
}

var addresses6 = [2]netip.Addr{
	netip.MustParseAddr("fd00::1"),
	netip.MustParseAddr("fd00::2"),
}

const ipv6HeaderLen = 40

const protectionKey = "9191919191919191919191919191919191919191919191919191919191919191"

type readingTUN struct {
	tun.Device
	reads chan int
}

func (d *readingTUN) Read(packets [][]byte, sizes []int, offset int) (int, error) {
	d.reads <- offset
	return d.Device.Read(packets, sizes, offset)
}

type pair struct {
	tunnels [2]*tuntest.ChannelTUN
}

// startPair applies obfuscation while each TUN reader already waits in Read.
func startPair(t *testing.T, obfuscation string) pair {
	t.Helper()
	var private, public [2]string
	for i := range private {
		key, err := ecdh.X25519().GenerateKey(rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		private[i] = hex.EncodeToString(key.Bytes())
		public[i] = hex.EncodeToString(key.PublicKey().Bytes())
	}

	var created pair
	var devices [2]*device.Device
	binds := bindtest.NewChannelBinds()
	for i := range devices {
		created.tunnels[i] = tuntest.NewChannelTUN()
		reading := &readingTUN{Device: created.tunnels[i].TUN(), reads: make(chan int, 1024)}
		devices[i] = device.NewDevice(reading, binds[i], device.NewLogger(device.LogLevelError, ""))
		t.Cleanup(devices[i].Close)
		select {
		case <-reading.reads:
		case <-time.After(3 * time.Second):
			t.Fatal("the TUN reader never started")
		}
		configuration := fmt.Sprintf(
			"private_key=%s\nlisten_port=0\n%sreplace_peers=true\npublic_key=%s\nallowed_ip=%s/32\nallowed_ip=%s/128\n",
			private[i], obfuscation, public[i^1], addresses[i^1], addresses6[i^1],
		)
		if err := devices[i].IpcSet(configuration); err != nil {
			t.Fatal(err)
		}
		if err := devices[i].Up(); err != nil {
			t.Fatal(err)
		}
	}
	for i := range devices {
		state, err := devices[i^1].IpcGet()
		if err != nil {
			t.Fatal(err)
		}
		var port string
		for line := range strings.SplitSeq(state, "\n") {
			if value, found := strings.CutPrefix(line, "listen_port="); found {
				port = value
			}
		}
		if err := devices[i].IpcSet(fmt.Sprintf("public_key=%s\nendpoint=127.0.0.1:%s\n", public[i^1], port)); err != nil {
			t.Fatal(err)
		}
	}
	return created
}

func (p pair) settle() {
	for _, tunnel := range p.tunnels {
		tunnel.Outbound <- nil
	}
}

func (p pair) deliver(t *testing.T, from int, message []byte) {
	t.Helper()
	select {
	case p.tunnels[from].Outbound <- message:
	case <-time.After(3 * time.Second):
		t.Fatal("the TUN reader stalled")
	}
	select {
	case received := <-p.tunnels[from^1].Inbound:
		if !bytes.Equal(received, message) {
			t.Fatal("the decrypted packet differs")
		}
	case <-time.After(3 * time.Second):
		t.Fatalf("a packet from side %d never arrived", from)
	}
}

func udpPacket(t *testing.T, dst, src netip.Addr, length int) []byte {
	t.Helper()
	packet := make([]byte, length)
	if _, err := rand.Read(packet); err != nil {
		t.Fatal(err)
	}
	packet[0] = 0x45
	binary.BigEndian.PutUint16(packet[2:4], uint16(length))
	packet[8] = 64
	packet[9] = 17
	copy(packet[12:16], src.AsSlice())
	copy(packet[16:20], dst.AsSlice())
	return packet
}

func TestVerqisFirstTransportCarriesConfiguredS4(t *testing.T) {
	for _, protected := range []bool{false, true} {
		t.Run(fmt.Sprintf("protected=%t", protected), func(t *testing.T) {
			obfuscation := "s1=40\ns2=48\ns3=56\ns4=24\nh1=101\nh2=102\nh3=103\nh4=104\n"
			if protected {
				obfuscation += "header_protection_key=" + protectionKey + "\n"
			}
			started := startPair(t, obfuscation)
			for from := range started.tunnels {
				started.deliver(t, from, tuntest.Ping(addresses[from^1], addresses[from]))
			}
		})
	}
}

func TestVerqisTransportIsNotTakenForHandshake(t *testing.T) {
	// Transport bytes at S1–S3 are ciphertext and land in H1–H3 a third of the time.
	const obfuscation = "s1=40\ns2=48\ns3=56\ns4=24\n" +
		"h1=16777216-1073741823\nh2=1073741824-1342177279\n" +
		"h3=1342177280-1610612735\nh4=1610612736-4294967295\n" +
		"random_trailers=1\ncontent_padding_addition=8-16\ndisable_cookies=1\n"
	for _, protected := range []bool{false, true} {
		t.Run(fmt.Sprintf("protected=%t", protected), func(t *testing.T) {
			configuration := obfuscation
			if protected {
				configuration += "header_protection_key=" + protectionKey + "\n"
			}
			started := startPair(t, configuration)
			started.settle()
			for sequence := range 64 {
				for from := range started.tunnels {
					started.deliver(t, from, udpPacket(t, addresses[from^1], addresses[from], 200+sequence*8))
				}
			}
		})
	}
}

func configure(t *testing.T, configuration string) (*device.Device, error) {
	t.Helper()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	created := device.NewDevice(tuntest.NewChannelTUN().TUN(), bindtest.NewChannelBinds()[0], device.NewLogger(device.LogLevelSilent, ""))
	t.Cleanup(created.Close)
	return created, created.IpcSet(fmt.Sprintf("private_key=%s\n%s", hex.EncodeToString(key.Bytes()), configuration))
}

func TestVerqisSetsTheEngineCrashedOnAreRefused(t *testing.T) {
	for _, configuration := range []string{
		"jc=1\njmin=200\njmax=50\n",
		"i1=<r -5>\n",
		"i2=<rc -1>\n",
		"i3=<rd -1>\n",
		"i4=<dz -1>\n",
		"i5=<r 4000000000>\n",
	} {
		t.Run(configuration, func(t *testing.T) {
			if _, err := configure(t, configuration); err == nil {
				t.Fatal("the set was accepted")
			}
		})
	}
}

func TestVerqisRefusedSetChangesNothing(t *testing.T) {
	for _, refused := range []string{
		"h1=5\ns4=30\njmin=300\n",
		"h1=5\ns4=30\nheader_protection_key=" + protectionKey + "\ns1=4\n",
	} {
		t.Run(refused, func(t *testing.T) {
			created, err := configure(t, "jc=3\njmin=50\njmax=200\ns1=40\ns2=48\ns3=56\ns4=24\nh1=101\nh2=102\nh3=103\nh4=104\n")
			if err != nil {
				t.Fatal(err)
			}
			// Raised here so the test TUN's own up event finds nothing to do.
			if err := created.Up(); err != nil {
				t.Fatal(err)
			}
			before, err := created.IpcGet()
			if err != nil {
				t.Fatal(err)
			}
			if err := created.IpcSet(refused); err == nil {
				t.Fatal("the set was accepted")
			}
			after, err := created.IpcGet()
			if err != nil {
				t.Fatal(err)
			}
			if after != before {
				t.Fatalf("the refused set changed the device:\n%s\nwas:\n%s", after, before)
			}
		})
	}
}

// batchBind refuses what StdNetBind panics on.
type batchBind struct {
	conn.Bind
	sent atomic.Int32
}

func (b *batchBind) Send(buffers [][]byte, _ conn.Endpoint) error {
	if len(buffers) > conn.IdealBatchSize {
		return fmt.Errorf("%d datagrams in one batch", len(buffers))
	}
	b.sent.Add(int32(len(buffers)))
	return nil
}

func TestVerqisJunkGoesOutInBatches(t *testing.T) {
	private, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	remote, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	bind := &batchBind{Bind: bindtest.NewChannelBinds()[0]}
	created := device.NewDevice(tuntest.NewChannelTUN().TUN(), bind, device.NewLogger(device.LogLevelError, ""))
	t.Cleanup(created.Close)
	if err := created.IpcSet(fmt.Sprintf(
		"private_key=%x\njc=300\njmin=10\njmax=50\npublic_key=%x\nendpoint=127.0.0.1:1\n",
		private.Bytes(), remote.PublicKey().Bytes(),
	)); err != nil {
		t.Fatal(err)
	}
	peer := created.LookupPeer(device.NoisePublicKey(remote.PublicKey().Bytes()))
	if err := peer.SendHandshakeInitiation(false); err != nil {
		t.Fatal(err)
	}
	if sent := bind.sent.Load(); sent != 301 {
		t.Fatalf("sent %d datagrams, want 300 of junk and the initiation", sent)
	}
}

func TestVerqisProtectionNamesTheShortPadding(t *testing.T) {
	_, err := configure(t, "header_protection_key="+protectionKey+"\ns1=12\ns2=12\n")
	if err == nil || !strings.Contains(err.Error(), "S3 must") {
		t.Fatalf("got %v, want S3 named", err)
	}
}

func TestVerqisIPv6LengthDoesNotWrap(t *testing.T) {
	started := startPair(t, "")
	started.settle()
	// A payload length of 65535 plus the header wraps to 39.
	overlong := make([]byte, ipv6HeaderLen+60)
	overlong[0] = 0x60
	binary.BigEndian.PutUint16(overlong[4:6], 0xFFFF)
	overlong[6] = 17
	overlong[7] = 64
	copy(overlong[8:24], addresses6[0].AsSlice())
	copy(overlong[24:40], addresses6[1].AsSlice())
	started.tunnels[0].Outbound <- overlong
	started.deliver(t, 0, tuntest.Ping(addresses[1], addresses[0]))
}

func TestVerqisCountersAreWhatTheGetOperationReports(t *testing.T) {
	created, err := configure(t, "public_key="+strings.Repeat("2", 64)+"\nendpoint=203.0.113.10:55424\nallowed_ip=10.0.0.0/24\n")
	if err != nil {
		t.Fatal(err)
	}
	state, err := created.IpcGet()
	if err != nil {
		t.Fatal(err)
	}
	reported := map[string]string{}
	for line := range strings.SplitSeq(state, "\n") {
		if key, value, found := strings.Cut(line, "="); found {
			reported[key] = value
		}
	}

	counters := created.Counters()
	if len(counters) != 1 {
		t.Fatalf("%d peers counted, want one", len(counters))
	}
	peer := counters[0]
	for key, value := range map[string]string{
		"public_key":               hex.EncodeToString(peer.PublicKey[:]),
		"endpoint":                 peer.Endpoint,
		"last_handshake_time_sec":  fmt.Sprint(peer.LastHandshakeNano / int64(time.Second)),
		"last_handshake_time_nsec": fmt.Sprint(peer.LastHandshakeNano % int64(time.Second)),
		"tx_bytes":                 fmt.Sprint(peer.Sent),
		"rx_bytes":                 fmt.Sprint(peer.Received),
	} {
		if reported[key] != value {
			t.Errorf("%s is %q in the counters, %q in the get", key, value, reported[key])
		}
	}
}

func TestVerqisTimerKeepsAModDuringExpiry(t *testing.T) {
	var peer device.Peer
	timer := peer.NewTimer(func(*device.Peer, time.Duration) {})
	defer timer.DelSync()

	for range 100 {
		timer.Mod(time.Microsecond)
		// Each Mod has its own: a loaded Windows machine ticks slowly, a lost one never.
		deadline := time.Now().Add(5 * time.Second)
		for timer.IsPending() {
			if time.Now().After(deadline) {
				t.Fatal("the timer never expired")
			}
			runtime.Gosched()
		}
	}
}
