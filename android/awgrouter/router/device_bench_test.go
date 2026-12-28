package router

import (
	"crypto/ecdh"
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"os"
	"runtime"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn/bindtest"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
)

// These benchmarks compare handing AmneziaWG every waiting packet against one
// per call, as sub-benchmarks for `benchstat`. Everything runs in memory.

// readReady is the candidate: block for the first packet, then take only what
// is already queued, up to [limit].
func readReady(d *Device, bufs [][]byte, sizes []int, offset int, limit int) (int, error) {
	if len(bufs) == 0 {
		return 0, nil
	}
	limit = min(limit, len(bufs))
	var packet []byte
	select {
	case packet = <-d.outbound:
	case <-d.closed:
		return 0, os.ErrClosed
	}
	count := 0
	for {
		if offset+len(packet) <= len(bufs[count]) {
			sizes[count] = copy(bufs[count][offset:], packet)
			count++
		}
		d.free.Recycle(packet)
		if count == limit {
			return count, nil
		}
		select {
		case packet = <-d.outbound:
		default:
			return count, nil
		}
	}
}

// readCounting is the device the engine sees, with the read under test and a
// tally of how many packets each call carried.
type readCounting struct {
	*Device
	limit   int
	reads   atomic.Uint64
	packets atomic.Uint64
}

func (r *readCounting) Read(bufs [][]byte, sizes []int, offset int) (int, error) {
	var count int
	var err error
	if r.limit <= 1 {
		count, err = r.Device.Read(bufs, sizes, offset)
	} else {
		count, err = readReady(r.Device, bufs, sizes, offset, r.limit)
	}
	r.reads.Add(1)
	r.packets.Add(uint64(count))
	return count, err
}

func (r *readCounting) BatchSize() int { return max(r.limit, 1) }

func (r *readCounting) perRead() float64 {
	reads := r.reads.Load()
	if reads == 0 {
		return 0
	}
	return float64(r.packets.Load()) / float64(reads)
}

var readLimits = []int{1, 8, 32, 128}

// The device alone: a queue of [burst] packets drained by the engine's loop.
func BenchmarkDeviceDrain(b *testing.B) {
	packet := tcp("10.0.0.1", "10.0.0.2", 40000, 443, make([]byte, 1240))
	for _, burst := range []int{1, 8, 64, 256} {
		for _, limit := range readLimits {
			b.Run(fmt.Sprintf("burst=%d/limit=%d", burst, limit), func(b *testing.B) {
				tunnel := NewDevice("awg0", 1280)
				b.Cleanup(func() { tunnel.Close() })
				counting := &readCounting{Device: tunnel, limit: limit}
				buffers := make([][]byte, max(limit, 1))
				for index := range buffers {
					buffers[index] = make([]byte, Offset+1280)
				}
				sizes := make([]int, len(buffers))

				b.SetBytes(int64(burst * len(packet)))
				b.ReportAllocs()
				b.ResetTimer()
				for range b.N {
					for range burst {
						tunnel.Send(packet)
					}
					for drained := 0; drained < burst; {
						count, err := counting.Read(buffers, sizes, Offset)
						if err != nil {
							b.Fatal(err)
						}
						drained += count
					}
				}
				b.ReportMetric(counting.perRead(), "pkts/read")
			})
		}
	}
}

// enginePair is two AmneziaWG engines joined by channels: the sending one runs
// on the router device, the receiving one hands every decrypted packet to
// [onPacket].
type enginePair struct {
	sender   *Device
	counting *readCounting
	received atomic.Uint64
	onPacket atomic.Pointer[func(packet []byte)]

	// target is the count [await] waits for, and reached signals it, as polling would measure the timer.
	target  atomic.Uint64
	reached chan struct{}
}

func newEnginePair(b *testing.B, limit int) *enginePair {
	b.Helper()
	pair := &enginePair{sender: NewDevice("awg0", 1280), reached: make(chan struct{}, 1)}
	pair.counting = &readCounting{Device: pair.sender, limit: limit}
	receiver := NewDevice("awg1", 1280)
	receiver.SetDeliver(func(buffer []byte, offset int) error {
		if hook := pair.onPacket.Load(); hook != nil {
			(*hook)(buffer[offset:])
		}
		if pair.received.Add(1) == pair.target.Load() {
			select {
			case pair.reached <- struct{}{}:
			default:
			}
		}
		return nil
	})

	senderKey, senderPublic := benchKeys(b)
	receiverKey, receiverPublic := benchKeys(b)
	binds := bindtest.NewChannelBinds()
	logger := device.NewLogger(device.LogLevelError, "")
	sending := device.NewDevice(pair.counting, binds[0], logger)
	receiving := device.NewDevice(receiver, binds[1], logger)
	b.Cleanup(func() {
		sending.Close()
		receiving.Close()
	})
	configure(b, sending, senderKey, receiverPublic, "10.0.0.2/32", "127.0.0.1:1")
	configure(b, receiving, receiverKey, senderPublic, "10.0.0.1/32", "127.0.0.1:2")

	// The handshake is not what is measured.
	pair.queue(tcp("10.0.0.1", "10.0.0.2", 40000, 443, nil))
	pair.await(b, 1)
	return pair
}

func benchKeys(b *testing.B) (private, public string) {
	b.Helper()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		b.Fatal(err)
	}
	return hex.EncodeToString(key.Bytes()), hex.EncodeToString(key.PublicKey().Bytes())
}

func configure(b *testing.B, engine *device.Device, private, peer, allowed, endpoint string) {
	b.Helper()
	lines := []string{
		"private_key=" + private,
		"listen_port=0",
		"replace_peers=true",
		"public_key=" + peer,
		"protocol_version=1",
		"replace_allowed_ips=true",
		"allowed_ip=" + allowed,
		"endpoint=" + endpoint,
	}
	if err := engine.IpcSet(strings.Join(lines, "\n") + "\n"); err != nil {
		b.Fatal(err)
	}
	if err := engine.Up(); err != nil {
		b.Fatal(err)
	}
}

func (p *enginePair) queue(packet []byte) bool { return p.sender.Send(packet) }

func (p *enginePair) await(b *testing.B, total uint64) {
	p.target.Store(total)
	timeout := time.NewTimer(5 * time.Second)
	defer timeout.Stop()
	for p.received.Load() < total {
		select {
		case <-p.reached:
		case <-timeout.C:
			b.Fatalf("received %d of %d", p.received.Load(), total)
		}
	}
}

// Bursts through the whole engine: encryption, the bind and decryption on the
// other side, waiting for every burst to arrive before the next one.
func BenchmarkEngineBurst(b *testing.B) {
	packet := tcp("10.0.0.1", "10.0.0.2", 40000, 443, make([]byte, 1240))
	for _, burst := range []int{1, 8, 64, 256} {
		for _, limit := range readLimits {
			b.Run(fmt.Sprintf("burst=%d/limit=%d", burst, limit), func(b *testing.B) {
				pair := newEnginePair(b, limit)
				pair.counting.reads.Store(0)
				pair.counting.packets.Store(0)
				total := pair.received.Load()

				b.SetBytes(int64(burst * len(packet)))
				b.ReportAllocs()
				cpuBefore := processCPU()
				b.ResetTimer()
				for range b.N {
					for range burst {
						if !pair.queue(packet) {
							b.Fatal("the queue dropped a packet")
						}
					}
					total += uint64(burst)
					pair.await(b, total)
				}
				b.StopTimer()
				b.ReportMetric(float64(processCPU()-cpuBefore)/float64(b.N*burst), "cpu-ns/pkt")
				b.ReportMetric(pair.counting.perRead(), "pkts/read")
			})
		}
	}
}

// One marked packet at a time, alone or behind a sender that keeps [window]
// packets in flight, timed from the queue to the far engine's tun.
func BenchmarkEngineProbeLatency(b *testing.B) {
	bulk := tcp("10.0.0.1", "10.0.0.2", 40000, 443, make([]byte, 1240))
	probe := tcp("10.0.0.1", "10.0.0.2", 40001, 443, make([]byte, 64))
	for _, window := range []int{0, 64, 384} {
		for _, limit := range readLimits {
			b.Run(fmt.Sprintf("load=%d/limit=%d", window, limit), func(b *testing.B) {
				pair := newEnginePair(b, limit)
				arrived := make(chan time.Duration, 1)
				var bulkArrived atomic.Int64
				hook := func(packet []byte) {
					if len(packet) < 22 {
						return
					}
					if binary.BigEndian.Uint16(packet[20:22]) == 40001 {
						arrived <- preciseNow()
					} else {
						bulkArrived.Add(1)
					}
				}
				pair.onPacket.Store(&hook)

				halt := make(chan struct{})
				stopped := make(chan struct{})
				stop := sync.OnceFunc(func() {
					close(halt)
					<-stopped
				})
				defer stop()
				filled := make(chan struct{})
				fill := sync.OnceFunc(func() { close(filled) })
				var bulkSent atomic.Int64
				go func() {
					defer close(stopped)
					if window == 0 {
						fill()
						return
					}
					for {
						select {
						case <-halt:
							return
						default:
						}
						if bulkSent.Load()-bulkArrived.Load() >= int64(window) {
							fill()
							runtime.Gosched()
							continue
						}
						if pair.queue(bulk) {
							bulkSent.Add(1)
						}
					}
				}()

				crossing := func() (time.Duration, bool) {
					timeout := time.NewTimer(5 * time.Second)
					defer timeout.Stop()
					sent := preciseNow()
					for !pair.queue(probe) {
						sent = preciseNow()
					}
					select {
					case at := <-arrived:
						return at - sent, true
					case <-timeout.C:
						return 0, false
					}
				}

				select {
				case <-filled:
				case <-time.After(5 * time.Second):
					b.Fatal("the load never filled its window")
				}
				samples := make([]time.Duration, 0, b.N)
				sentBefore := bulkSent.Load()
				started := preciseNow()
				b.ResetTimer()
				for range b.N {
					took, ok := crossing()
					if !ok {
						b.Fatal("the probe did not arrive")
					}
					samples = append(samples, took)
				}
				b.StopTimer()
				elapsed := preciseNow() - started
				sentWithin := bulkSent.Load() - sentBefore
				stop()
				// Packets keep their order, so what a last probe did not find behind it is lost.
				missing := "lost"
				if _, ok := crossing(); !ok {
					missing = "unconfirmed"
				}
				b.ReportMetric(float64(bulkSent.Load()-bulkArrived.Load()), missing)

				slices.Sort(samples)
				b.ReportMetric(float64(samples[len(samples)/2].Nanoseconds())/1000, "p50-µs")
				b.ReportMetric(float64(samples[len(samples)*95/100].Nanoseconds())/1000, "p95-µs")
				b.ReportMetric(float64(sentWithin)/elapsed.Seconds()/1000, "bulk-kpps")
				b.ReportMetric(pair.counting.perRead(), "pkts/read")
			})
		}
	}
}
