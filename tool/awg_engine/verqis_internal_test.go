// Copied into device/ by tool/awg_engine_patch.dart.
package device

import (
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn/bindtest"
	"github.com/amnezia-vpn/amneziawg-go/v3/tai64n"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/tuntest"
)

func TestVerqisUnderLoadLimitsASourceWithoutCookies(t *testing.T) {
	var consumed atomic.Int32
	logger := &Logger{
		Verbosef: func(format string, _ ...any) {
			if strings.HasPrefix(format, "Received invalid initiation message") {
				consumed.Add(1)
			}
		},
		Errorf: DiscardLogf,
	}
	binds := bindtest.NewChannelBinds()
	responder := NewDevice(tuntest.NewChannelTUN().TUN(), binds[1], logger)
	t.Cleanup(responder.Close)
	key, err := newPrivateKey()
	if err != nil {
		t.Fatal(err)
	}
	configuration := fmt.Sprintf("private_key=%s\nlisten_port=0\ndisable_cookies=true\n", hex.EncodeToString(key[:]))
	if err := responder.IpcSet(configuration); err != nil {
		t.Fatal(err)
	}
	if err := responder.Up(); err != nil {
		t.Fatal(err)
	}
	responder.rate.underLoadUntil.Store(time.Now().Add(time.Hour).UnixNano())

	// Valid mac1 and garbage after it: each one costs the responder an X25519.
	var macs CookieGenerator
	macs.Init(key.publicKey())
	const sent = 40
	for range sent {
		message := make([]byte, MessageInitiationSize)
		if _, err := rand.Read(message[4:]); err != nil {
			t.Fatal(err)
		}
		binary.LittleEndian.PutUint32(message, MessageInitiationType)
		macs.AddMacs(message)
		if err := binds[0].Send([][]byte{message}, bindtest.ChannelEndpoint(1)); err != nil {
			t.Fatal(err)
		}
	}

	settled := int32(-1)
	for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); {
		time.Sleep(200 * time.Millisecond)
		now := consumed.Load()
		if now == settled {
			break
		}
		settled = now
	}
	if settled == 0 {
		t.Fatal("no initiation reached the handshake at all")
	}
	if settled >= sent/2 {
		t.Fatalf("%d of %d initiations from one source reached the X25519 under load", settled, sent)
	}
}

// The copies a second channel carries arrive together, and an answer to each
// would leave the two ends on different keys.
func TestVerqisOneOfTwoCopiesOfAnInitiationIsConsumed(t *testing.T) {
	engines := make([]*Device, 2)
	keys := make([]NoisePrivateKey, 2)
	for index, bind := range bindtest.NewChannelBinds() {
		key, err := newPrivateKey()
		if err != nil {
			t.Fatal(err)
		}
		keys[index] = key
		engines[index] = NewDevice(tuntest.NewChannelTUN().TUN(), bind, &Logger{Verbosef: DiscardLogf, Errorf: DiscardLogf})
		t.Cleanup(engines[index].Close)
		if err := engines[index].SetPrivateKey(key); err != nil {
			t.Fatal(err)
		}
	}
	near, err := engines[0].NewPeer(keys[1].publicKey())
	if err != nil {
		t.Fatal(err)
	}
	far, err := engines[1].NewPeer(keys[0].publicKey())
	if err != nil {
		t.Fatal(err)
	}
	near.Start()
	far.Start()

	for round := range 300 {
		message, err := engines[0].CreateMessageInitiation(near)
		if err != nil {
			t.Fatal(err)
		}
		far.handshake.mutex.Lock()
		far.handshake.lastTimestamp = tai64n.Timestamp{}
		far.handshake.lastInitiationConsumption = time.Time{}
		far.handshake.mutex.Unlock()

		var consumed atomic.Int32
		var copies sync.WaitGroup
		together := make(chan struct{})
		for range 4 {
			copies.Go(func() {
				<-together
				if engines[1].ConsumeMessageInitiation(message) != nil {
					consumed.Add(1)
				}
			})
		}
		close(together)
		copies.Wait()
		if consumed.Load() != 1 {
			t.Fatalf("round %d: %d copies of one initiation were consumed", round, consumed.Load())
		}
	}
}
