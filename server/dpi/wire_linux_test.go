//go:build linux

package dpi

import (
	"bufio"
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"os"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"golang.org/x/sys/unix"
	"verqis.local/dpi/packetring"
)

// A fake over a real path: the stand runs this binary as server, router and
// client in separate namespaces, naming the role in VERQIS_WIRE. The router
// writes what it saw at the fake's hop limit to VERQIS_WIRE_SEEN.
func TestWire(t *testing.T) {
	switch os.Getenv("VERQIS_WIRE") {
	case "":
		t.Skip("staged by `bun tools/stand.ts wire`")
	case "server":
		wireServer(t)
	case "router":
		wireRouter(t)
	case "client":
		wireClient(t)
	default:
		t.Fatalf("no wire role %q", os.Getenv("VERQIS_WIRE"))
	}
}

const (
	wireName  = "blocked.example.com"
	wirePort  = 8443
	wireTries = 20
)

// wireHello is a hello whose name a decoy replaces, long enough to span
// several segments of the smallest segment the cases ask for.
func wireHello() []byte {
	body := append([]byte{handshakeClientHello, 0, 0, 0}, []byte("....."+wireName+"....")...)
	body = append(body, bytes.Repeat([]byte{0x2a}, 1200)...)
	body[1] = byte((len(body) - 4) >> 16)
	binary.BigEndian.PutUint16(body[2:], uint16(len(body)-4))
	record := []byte{recordHandshake, 0x03, 0x01, 0x00, 0x00}
	binary.BigEndian.PutUint16(record[3:], uint16(len(body)))
	return append(record, body...)
}

// wireServer answers every connection with the digest of what it read, once
// the client half-closes.
func wireServer(t *testing.T) {
	listener, err := net.Listen("tcp", fmt.Sprintf(":%d", wirePort))
	if err != nil {
		t.Fatal(err)
	}
	for {
		connection, err := listener.Accept()
		if err != nil {
			t.Fatal(err)
		}
		go func() {
			defer connection.Close()
			_ = connection.SetDeadline(time.Now().Add(20 * time.Second))
			stream, _ := io.ReadAll(connection)
			digest := sha256.Sum256(stream)
			_, _ = fmt.Fprintf(connection, "%x %d\n", digest, len(stream))
		}()
	}
}

// wireRouter writes a line for every data segment from the client that came in
// at the hop limit a fake goes out with, saying whether it carried the decoy
// name, the real one or neither: «port decoy|real|other».
func wireRouter(t *testing.T) {
	seen, err := os.Create(os.Getenv("VERQIS_WIRE_SEEN"))
	if err != nil {
		t.Fatal(err)
	}
	defer seen.Close()
	ring, err := packetring.Open(os.Getenv("VERQIS_WIRE_LINK"), true)
	if err != nil {
		t.Fatal(err)
	}
	defer ring.Close()
	for {
		frame, err := ring.Next()
		if err != nil {
			t.Fatal(err)
		}
		port, payload, hops, ok := tcpData(frame.Data)
		kind := "other"
		switch {
		case bytes.Contains(payload, []byte(wireName)):
			kind = "real"
		case len(payload) > 0:
			kind = "decoy"
		}
		frame.Release()
		if !ok || hops > 1 {
			continue
		}
		_, _ = fmt.Fprintf(seen, "%d %s\n", port, kind)
		_ = seen.Sync()
	}
}

// tcpData reads an IPv4 or IPv6 packet carrying TCP to [wirePort], answering
// the source port, the data and the hop limit it arrived with.
func tcpData(packet []byte) (uint16, []byte, int, bool) {
	if len(packet) < 1 {
		return 0, nil, 0, false
	}
	var segment []byte
	var hops int
	switch packet[0] >> 4 {
	case 4:
		if len(packet) < 20 || packet[9] != unix.IPPROTO_TCP {
			return 0, nil, 0, false
		}
		hops = int(packet[8])
		segment = packet[int(packet[0]&0x0f)*4:]
	case 6:
		if len(packet) < 40 || packet[6] != unix.IPPROTO_TCP {
			return 0, nil, 0, false
		}
		hops = int(packet[7])
		segment = packet[40:]
	default:
		return 0, nil, 0, false
	}
	if len(segment) < 20 || binary.BigEndian.Uint16(segment[2:]) != wirePort {
		return 0, nil, 0, false
	}
	return binary.BigEndian.Uint16(segment[0:]), segment[int(segment[12]>>4)*4:], hops, true
}

// wireClient writes the hello with a fake over each family the stand names, in
// several shapes of segment and repeat, and checks both halves per connection.
func wireClient(t *testing.T) {
	hello := wireHello()
	want := fmt.Sprintf("%x %d", sha256.Sum256(hello), len(hello))
	for _, family := range []string{"VERQIS_WIRE_SERVER4", "VERQIS_WIRE_SERVER6"} {
		server := os.Getenv(family)
		if server == "" {
			continue
		}
		for _, segment := range []int{0, 300} {
			for _, together := range []int{1, 8} {
				for _, repeats := range []int{0, 1} {
					name := fmt.Sprintf("%s/segment %d/%d at once/%d repeats", server, segment, together, repeats)
					t.Run(name, func(t *testing.T) {
						fake := Stream{Split: markers(t, "-1"), Fake: true, FakeHops: 1, FakeRepeats: repeats}
						strategy := Strategy{TLS: fake, MaxSegment: segment}
						ports := wireRound(t, server, strategy, hello, want, together)
						if seen := wireSeen(t, ports); seen.missing > 0 || seen.real > 0 {
							t.Errorf("the router saw at the fake's hop limit: %+v of %d", seen, len(ports))
						}
					})
				}
			}
		}
	}
}

func wireRound(t *testing.T, server string, strategy Strategy, hello []byte, want string, together int) []uint16 {
	t.Helper()
	var mutex sync.Mutex
	var ports []uint16
	var group sync.WaitGroup
	for try := 0; try < wireTries; try += together {
		for range together {
			group.Add(1)
			go func() {
				defer group.Done()
				port, err := wireOnce(server, strategy, hello, want)
				if err != nil {
					t.Error(err)
					return
				}
				mutex.Lock()
				ports = append(ports, port)
				mutex.Unlock()
			}()
		}
		group.Wait()
	}
	return ports
}

func wireOnce(server string, strategy Strategy, hello []byte, want string) (uint16, error) {
	dialer := net.Dialer{Timeout: 5 * time.Second}
	if strategy.MaxSegment > 0 {
		dialer.Control = func(_, _ string, raw syscall.RawConn) error {
			return raw.Control(func(descriptor uintptr) { _ = SetMaxSegment(descriptor, strategy.MaxSegment) })
		}
	}
	raw, err := dialer.Dial("tcp", server)
	if err != nil {
		return 0, err
	}
	defer raw.Close()
	port := uint16(raw.LocalAddr().(*net.TCPAddr).Port)
	var counts Counts
	connection := NewConn(raw, strategy, wireName, nil, &counts)
	if _, err := connection.Write(hello); err != nil {
		return port, fmt.Errorf("port %d: writing: %v", port, err)
	}
	if tally := counts.Read(); tally.Short > 0 {
		return port, fmt.Errorf("port %d: the fake was not applied: %s", port, tally.LastShort)
	}
	_ = raw.(*net.TCPConn).CloseWrite()
	_ = raw.SetReadDeadline(time.Now().Add(10 * time.Second))
	answer, err := bufio.NewReader(raw).ReadString('\n')
	if err != nil {
		return port, fmt.Errorf("port %d: no answer: %v", port, err)
	}
	if got := strings.TrimSpace(answer); got != want {
		return port, fmt.Errorf("port %d: the server read %s, not the handshake written (%s)", port, got, want)
	}
	return port, nil
}

// seenCounts is what the router saw at the fake's hop limit, by connection:
// how many sent no decoy, and how many sent the real name there — a fake whose
// pages were rewritten before it left.
type seenCounts struct{ missing, real int }

func wireSeen(t *testing.T, ports []uint16) seenCounts {
	t.Helper()
	time.Sleep(300 * time.Millisecond)
	content, err := os.ReadFile(os.Getenv("VERQIS_WIRE_SEEN"))
	if err != nil {
		t.Fatal(err)
	}
	decoys, reals := map[uint16]int{}, map[uint16]int{}
	for line := range strings.Lines(string(content)) {
		fields := strings.Fields(line)
		if len(fields) != 2 {
			continue
		}
		port, err := strconv.Atoi(fields[0])
		if err != nil {
			continue
		}
		switch fields[1] {
		case "decoy":
			decoys[uint16(port)]++
		case "real":
			reals[uint16(port)]++
		}
	}
	var counts seenCounts
	for _, port := range ports {
		if decoys[port] == 0 {
			counts.missing++
		}
		if reals[port] > 0 {
			counts.real++
		}
	}
	return counts
}
