package telegram

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"slices"
	"strings"
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

// datacenterEndpoint stands in for `kwsN.web.telegram.org` behind one
// WebSocket: it reads the handshake and `req_pq_multi`, then writes [answer] for
// the nonce it was sent, split over two messages as a real one may be.
func datacenterEndpoint(
	t *testing.T, connection net.Conn, answer func(nonce []byte) []byte, asked chan<- int,
) {
	defer connection.Close()
	reader := bufio.NewReader(connection)
	_, header, err := readMaskedFrame(reader)
	if err != nil {
		t.Errorf("the endpoint read no handshake: %v", err)
		return
	}
	dc, tag, decrypt, encrypt := endpointStreams(t, header)
	if tag != tagIntermediate {
		t.Errorf("the check opened with tag %v", tag)
	}
	asked <- dc

	_, request, err := readMaskedFrame(reader)
	if err != nil {
		t.Errorf("the endpoint read no request: %v", err)
		return
	}
	decrypt.XORKeyStream(request, request)
	packet, complete := intermediatePacket(request)
	if !complete || binary.LittleEndian.Uint32(packet[plainHeaderLen:]) != reqPQMulti {
		t.Errorf("the request was not req_pq_multi: % x", request)
		return
	}
	if binary.LittleEndian.Uint64(packet[8:])%4 != 0 {
		t.Errorf("the message id is not a client's")
	}

	reply := answer(packet[plainHeaderLen+4:])
	if reply == nil {
		return
	}
	encrypt.XORKeyStream(reply, reply)
	half := len(reply) / 2
	_, _ = connection.Write(serverFrame(reply[:half]))
	_, _ = connection.Write(serverFrame(reply[half:]))
}

// framedResPQ is a `resPQ` echoing [nonce], framed for the intermediate
// transport. The rest of its body is left empty.
func framedResPQ(nonce []byte) []byte {
	packet := make([]byte, plainHeaderLen+4+nonceLen+16)
	binary.LittleEndian.PutUint32(packet[16:], uint32(len(packet)-plainHeaderLen))
	binary.LittleEndian.PutUint32(packet[plainHeaderLen:], resPQ)
	copy(packet[plainHeaderLen+4:], nonce)
	return append(binary.LittleEndian.AppendUint32(nil, uint32(len(packet))), packet...)
}

func askOver(t *testing.T, dc int, answer func(nonce []byte) []byte) (int, error) {
	t.Helper()
	near, far := net.Pipe()
	asked := make(chan int, 1)
	go datacenterEndpoint(t, far, answer, asked)
	ws := &webSocket{connection: near, reader: bufio.NewReader(near)}
	defer ws.close()
	err := ask(t.Context(), ws, dc, 2*time.Second)
	select {
	case got := <-asked:
		return got, err
	default:
		return 0, err
	}
}

// A datacenter that answers the request with its nonce is reached, and the
// handshake named the datacenter checked.
func TestADatacenterAnsweringResPQIsReached(t *testing.T) {
	dc, err := askOver(t, 4, framedResPQ)
	if err != nil {
		t.Fatalf("a resPQ answer was not taken: %v", err)
	}
	if dc != 4 {
		t.Errorf("the handshake named datacenter %d", dc)
	}
}

// What upgraded and then answered anything but this request's resPQ — another
// nonce, a transport error, nothing at all — has not reached the datacenter.
func TestAnythingButItsResPQIsNoAnswer(t *testing.T) {
	for name, answer := range map[string]func([]byte) []byte{
		"another nonce": func([]byte) []byte { return framedResPQ(make([]byte, nonceLen)) },
		"a transport error": func([]byte) []byte {
			framed := binary.LittleEndian.AppendUint32(nil, 4)
			return binary.LittleEndian.AppendUint32(framed, uint32(0xfffffe6c))
		},
		"a close": func([]byte) []byte { return nil },
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := askOver(t, 2, answer); err == nil {
				t.Error("it was taken for an answer")
			}
		})
	}
}

// A check called off stops waiting on a datacenter that has not answered yet,
// rather than when the answer would be late.
func TestACalledOffAskStopsWaiting(t *testing.T) {
	near, far := net.Pipe()
	ws := &webSocket{connection: near, reader: bufio.NewReader(near)}
	defer ws.close()
	release := make(chan struct{})
	defer close(release)
	ctx, cancel := context.WithCancel(t.Context())
	silent := func([]byte) []byte {
		cancel()
		<-release
		return nil
	}
	go datacenterEndpoint(t, far, silent, make(chan int, 1))

	started := time.Now()
	if err := ask(ctx, ws, 2, answerTimeout); err == nil {
		t.Error("a called-off ask was taken for an answer")
	}
	if waited := time.Since(started); waited >= answerTimeout/2 {
		t.Errorf("a called-off ask waited %v", waited)
	}
}

// lockedDialer refuses every endpoint and records which were asked. It is
// locked because the check asks the datacenters at once.
type lockedDialer struct {
	mutex sync.Mutex
	asked []string
}

func (d *lockedDialer) Dial(_ context.Context, hostport string) (net.Conn, error) {
	host, _, _ := net.SplitHostPort(hostport)
	d.mutex.Lock()
	defer d.mutex.Unlock()
	d.asked = append(d.asked, host)
	return nil, errors.New("refused")
}

// With nothing reachable every datacenter is said unreached after all its
// endpoints were asked, and the check leaves the flows' order alone.
func TestACheckReachingNothingSaysSoAndMovesNothing(t *testing.T) {
	dialer := &lockedDialer{}
	relay := New(dialer, Endpoints{Fronting: []string{"front.example"}}, nil)

	reaches := relay.Check(context.Background())
	if len(reaches) != len(Datacenters) {
		t.Fatalf("checked %d datacenters", len(reaches))
	}
	for _, reach := range reaches {
		if reach.Failure != FailureUnreached || reach.Endpoint != "" {
			t.Errorf("datacenter %d came out %+v", reach.DC, reach)
		}
	}
	for _, dc := range Datacenters {
		for _, host := range []string{frontedEndpoint(dc, "front.example"), directEndpoint(dc)} {
			if !slices.Contains(dialer.asked, host) {
				t.Errorf("%s was not asked", host)
			}
		}
	}

	want := []string{"kws2.front.example", "kws2.web.telegram.org"}
	if got, _ := relay.candidates(2); !slices.Equal(got, want) {
		t.Errorf("after the check the candidates were %v, wanted %v", got, want)
	}
}

// answeringDialer reaches every datacenter but [silent], whose endpoints take the connection and say nothing.
type answeringDialer struct {
	*frontDialer
	silent string
}

func (d answeringDialer) Dial(ctx context.Context, hostport string) (net.Conn, error) {
	if strings.HasPrefix(hostport, d.silent) {
		near, _ := net.Pipe()
		return near, nil
	}
	return d.frontDialer.Dial(ctx, hostport)
}

func TestASlowDatacenterDoesNotHoldBackTheAnswersOfTheRest(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		front, roots := newFrontDialer(t, "*.front.example")
		front.serve = func(connection net.Conn) {
			datacenterEndpoint(t, connection, framedResPQ, make(chan int, 1))
		}
		fronting := []string{"front.example"}
		for index := range 6 {
			fronting = append(fronting, fmt.Sprintf("front%d.example", index))
		}
		relay := New(answeringDialer{front, "kws5."}, Endpoints{Fronting: fronting}, nil)
		relay.roots = roots

		started := time.Now()
		reaches := relay.Check(t.Context())
		if took := time.Since(started); took != checkTimeout {
			t.Errorf("the check took %v, want %v", took, checkTimeout)
		}
		for _, reach := range reaches {
			want := Reach{DC: reach.DC, Endpoint: frontedEndpoint(reach.DC, "front.example"), Kind: KindFronting}
			if reach.DC == 5 {
				want = Reach{DC: 5, Failure: FailureUnfinished}
			}
			// Closing a piped TLS connection takes its write timeout.
			reach.Millis = 0
			if reach != want {
				t.Errorf("datacenter %d came out %+v, want %+v", reach.DC, reach, want)
			}
		}
	})
}

// The endpoint that answered is named by what it is, which is what the screen
// tells the person.
func TestAnEndpointIsNamedByItsKind(t *testing.T) {
	relay := New(nil, Endpoints{
		Fronting:  []string{"own.example"},
		Workers:   []string{"relay.someone.workers.dev"},
		Community: []string{"shared.example"},
	}, nil)
	for domain, want := range map[string]string{
		"kws2.own.example":          KindFronting,
		"relay.someone.workers.dev": KindWorker,
		"kws2.shared.example":       KindCommunity,
		"kws2.web.telegram.org":     KindDirect,
	} {
		if got := relay.kindOf(domain, 2); got != want {
			t.Errorf("%s was named %q, wanted %q", domain, got, want)
		}
	}
}
