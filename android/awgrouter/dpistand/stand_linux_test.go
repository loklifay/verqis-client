//go:build linux

package dpistand

import (
	"bufio"
	"cmp"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"golang.org/x/sys/unix"
	"verqis-awg-router/classify"
	"verqis.local/dpi"
	"verqis.local/dpi/packetring"
	"verqis.local/dpiprobe"
)

// TestStand runs one role of the stand, named in VERQIS_DPI: server, box or
// client, each in its own namespace with a router on either side of the box.
// The box uses the router's own classifier.
func TestStand(t *testing.T) {
	switch os.Getenv("VERQIS_DPI") {
	case "":
		t.Skip("staged by `bun tools/stand.ts dpi`")
	case "server":
		standServer(t)
	case "box":
		standBox(t)
	case "client":
		standClient(t)
	default:
		t.Fatalf("no stand role %q", os.Getenv("VERQIS_DPI"))
	}
}

const (
	blockedName = "blocked.example"
	allowedName = "allowed.example"

	// freezeAfter is the size a flow is reported to freeze at in the threshold mode.
	freezeAfter = 16 * 1024

	// streamLimit bounds what the box reassembles of a client's start.
	streamLimit = 16 * 1024

	// modeFile holds the box's mode, read at every new flow. The namespaces share the file system.
	modeFile = "/tmp/dpi-mode"
)

// The box's modes: the first data segment alone, the client's start
// reassembled with the first bytes seen at an offset winning, and the first
// segment with what the server sends cut past [freezeAfter].
const (
	modeFirst     = "first"
	modeStream    = "stream"
	modeThreshold = "threshold"
	// modeVersionOne reads the first segment and QUIC version 1 alone.
	modeVersionOne = "v1"
	// modeEvery reads every hello, including the retried one and the one after STARTTLS.
	modeEvery = "every"
)

const (
	// retryPort knows P-256 alone, so an X25519 hello gets a HelloRetryRequest.
	retryPort = 8443
	// upgradePort is a mail server that turns TLS on after STARTTLS.
	upgradePort = 2525
)

func standServer(t *testing.T) {
	certificate := selfSigned(t)
	handler := http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		size, _ := strconv.Atoi(request.URL.Query().Get("n"))
		writer.Header().Set("Content-Length", strconv.Itoa(size))
		_, _ = writer.Write(make([]byte, size))
	})
	listener, err := tls.Listen("tcp", ":443", &tls.Config{Certificates: []tls.Certificate{certificate}})
	if err != nil {
		t.Fatal(err)
	}
	go func() { _ = http.Serve(listener, handler) }()
	retrying, err := tls.Listen("tcp", fmt.Sprintf(":%d", retryPort), &tls.Config{
		Certificates:     []tls.Certificate{certificate},
		CurvePreferences: []tls.CurveID{tls.CurveP256},
	})
	if err != nil {
		t.Fatal(err)
	}
	go func() { _ = http.Serve(retrying, handler) }()
	go serveUpgrades(t, certificate)
	go answerQUIC(t)
	t.Fatal(http.ListenAndServe(":80", handler))
}

// serveUpgrades speaks enough SMTP to be asked for STARTTLS, and then answers
// one request over the TLS it turns on.
func serveUpgrades(t *testing.T, certificate tls.Certificate) {
	listener, err := net.Listen("tcp", fmt.Sprintf(":%d", upgradePort))
	if err != nil {
		t.Error(err)
		return
	}
	for {
		connection, err := listener.Accept()
		if err != nil {
			return
		}
		go func() {
			defer connection.Close()
			_ = connection.SetDeadline(time.Now().Add(20 * time.Second))
			plain := bufio.NewReader(connection)
			_, _ = io.WriteString(connection, "220 stand\r\n")
			for {
				line, err := plain.ReadString('\n')
				if err != nil {
					return
				}
				if strings.HasPrefix(line, "EHLO") {
					_, _ = io.WriteString(connection, "250-stand\r\n250 STARTTLS\r\n")
					continue
				}
				if strings.HasPrefix(line, "STARTTLS") {
					_, _ = io.WriteString(connection, "220 go ahead\r\n")
					break
				}
			}
			secured := tls.Server(connection, &tls.Config{Certificates: []tls.Certificate{certificate}})
			request, err := http.ReadRequest(bufio.NewReader(secured))
			if err != nil {
				return
			}
			size, _ := strconv.Atoi(request.URL.Query().Get("n"))
			_, _ = fmt.Fprintf(secured, "HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n", size)
			_, _ = secured.Write(make([]byte, size))
		}()
	}
}

func selfSigned(t *testing.T) tls.Certificate {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: "stand"},
		DNSNames:     []string{blockedName, allowedName},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(24 * time.Hour),
	}
	der, err := x509.CreateCertificate(rand.Reader, &template, &template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}
}

// answerQUIC answers every client Initial with a version negotiation, which is
// all a probe of the Initial asks for.
func answerQUIC(t *testing.T) {
	connection, err := net.ListenPacket("udp", ":443")
	if err != nil {
		t.Error(err)
		return
	}
	buffer := make([]byte, 2048)
	for {
		length, from, err := connection.ReadFrom(buffer)
		if err != nil {
			return
		}
		if negotiation, ok := versionNegotiation(buffer[:length]); ok {
			_, _ = connection.WriteTo(negotiation, from)
		}
	}
}

func versionNegotiation(initial []byte) ([]byte, bool) {
	if len(initial) < 7 || initial[0]&0x80 == 0 {
		return nil, false
	}
	cursor := 5
	destination := initial[cursor+1 : min(len(initial), cursor+1+int(initial[cursor]))]
	cursor += 1 + len(destination)
	if cursor >= len(initial) {
		return nil, false
	}
	source := initial[cursor+1 : min(len(initial), cursor+1+int(initial[cursor]))]
	answer := []byte{0x80, 0, 0, 0, 0, byte(len(source))}
	answer = append(answer, source...)
	answer = append(answer, byte(len(destination)))
	answer = append(answer, destination...)
	return binary.BigEndian.AppendUint32(answer, 1), true
}

// flow is the box's memory of one connection, keyed by its client side.
type flow struct {
	mode      string
	judged    bool
	blocked   bool
	stream    map[uint32][]byte
	base      uint32
	based     bool
	received  int
	handshake *classify.Handshake
}

type box struct {
	mutex sync.Mutex
	flows map[string]*flow
}

// standBox bridges two links in user space and reads what every client starts
// with the way the mode says. A flow it judges blocked goes silent both ways.
func standBox(t *testing.T) {
	inside, outside := os.Getenv("VERQIS_DPI_INSIDE"), os.Getenv("VERQIS_DPI_OUTSIDE")
	box := &box{flows: map[string]*flow{}}
	var group sync.WaitGroup
	for _, way := range [][2]string{{inside, outside}, {outside, inside}} {
		group.Add(1)
		go func() {
			defer group.Done()
			if err := box.bridge(way[0], way[1], way[0] == inside); err != nil {
				t.Error(err)
			}
		}()
	}
	group.Wait()
}

func (b *box) bridge(from, to string, outward bool) error {
	ring, err := packetring.Open(from, false)
	if err != nil {
		return err
	}
	link, err := net.InterfaceByName(to)
	if err != nil {
		return err
	}
	sender, err := unix.Socket(unix.AF_PACKET, unix.SOCK_RAW, 0)
	if err != nil {
		return err
	}
	address := &unix.SockaddrLinklayer{Ifindex: link.Index}
	for {
		frame, err := ring.Next()
		if err != nil {
			return err
		}
		// A frame cut short by the ring cannot be passed on whole, so the stand turns offloads off.
		if !frame.Outgoing && len(frame.Data) == frame.Length && len(frame.Data) > 14 && b.pass(frame.Data[14:], outward) {
			_ = unix.Sendto(sender, frame.Data, 0, address)
		}
		frame.Release()
	}
}

func (b *box) pass(data []byte, outward bool) bool {
	packet, ok := parse(data)
	if !ok {
		return true
	}
	key := packet.key(outward)
	b.mutex.Lock()
	defer b.mutex.Unlock()
	current := b.flows[key]
	if current == nil || outward && packet.synchronizing {
		if !outward || len(packet.payload) == 0 && !packet.synchronizing {
			return true
		}
		mode, _ := os.ReadFile(modeFile)
		current = &flow{mode: strings.TrimSpace(string(mode)), stream: map[uint32][]byte{}}
		b.flows[key] = current
	}
	if outward && packet.synchronizing {
		// A reassembling box counts the stream from the SYN, as the first data seen may not be the first sent.
		current.base, current.based = packet.sequence+1, true
		return true
	}
	if current.blocked {
		return false
	}
	if !outward {
		current.received += len(packet.payload)
		return current.mode != modeThreshold || current.received <= freezeAfter
	}
	if current.mode == modeEvery && !packet.udp {
		start := packet.payload
		for len(start) >= 6 && start[0] == 0x14 {
			start = start[6:]
		}
		if sniffed, ok := classify.SniffTLS(start); ok && !sniffed.Incomplete && sniffed.Name == blockedName {
			current.blocked = true
		}
		return !current.blocked
	}
	if current.judged || len(packet.payload) == 0 {
		return true
	}
	if packet.udp {
		if current.mode == modeVersionOne && (len(packet.payload) < 5 || binary.BigEndian.Uint32(packet.payload[1:]) != 1) {
			current.judged = true
			return true
		}
		if current.handshake == nil {
			current.handshake = classify.NewHandshake(streamLimit)
		}
		current.judge(current.handshake.Feed(packet.payload))
		return !current.blocked
	}
	if current.mode != modeStream {
		current.judge(sniff(packet.payload))
		// The box decides from the first packet, a partial hello is let go.
		current.judged = true
		return !current.blocked
	}
	if !current.based {
		current.base, current.based = packet.sequence, true
	}
	offset := packet.sequence - current.base
	if _, seen := current.stream[offset]; !seen && offset < streamLimit {
		current.stream[offset] = slices.Clone(packet.payload)
	}
	current.judge(sniff(current.contiguous()))
	return !current.blocked
}

func (f *flow) judge(sniffed classify.Sniffed, known bool) {
	switch {
	case !known:
		f.judged = true
	case sniffed.Incomplete:
	default:
		f.judged = true
		f.blocked = sniffed.Name == blockedName
	}
}

// contiguous is the client's start as far as it has no hole.
func (f *flow) contiguous() []byte {
	var stream []byte
	for {
		piece, ok := f.stream[uint32(len(stream))]
		if !ok {
			return stream
		}
		stream = append(stream, piece...)
	}
}

func sniff(start []byte) (classify.Sniffed, bool) {
	if sniffed, ok := classify.SniffTLS(start); ok {
		return sniffed, true
	}
	return classify.SniffHTTP(start)
}

type packet struct {
	source, destination         string
	sourcePort, destinationPort uint16
	sequence                    uint32
	synchronizing               bool
	udp                         bool
	payload                     []byte
}

// key names a flow by its client side, whichever way [p] went.
func (p packet) key(outward bool) string {
	client, server := net.JoinHostPort(p.source, strconv.Itoa(int(p.sourcePort))), net.JoinHostPort(p.destination, strconv.Itoa(int(p.destinationPort)))
	if !outward {
		client, server = server, client
	}
	return fmt.Sprintf("%v %s %s", p.udp, client, server)
}

func parse(data []byte) (packet, bool) {
	var parsed packet
	var protocol byte
	var rest []byte
	switch {
	case len(data) >= 20 && data[0]>>4 == 4:
		protocol = data[9]
		parsed.source, parsed.destination = net.IP(data[12:16]).String(), net.IP(data[16:20]).String()
		header, total := int(data[0]&0x0f)*4, int(binary.BigEndian.Uint16(data[2:]))
		if header > total || total > len(data) {
			return packet{}, false
		}
		rest = data[header:total]
	case len(data) >= 40 && data[0]>>4 == 6:
		protocol = data[6]
		parsed.source, parsed.destination = net.IP(data[8:24]).String(), net.IP(data[24:40]).String()
		rest = data[40:min(len(data), 40+int(binary.BigEndian.Uint16(data[4:])))]
	default:
		return packet{}, false
	}
	switch {
	case protocol == unix.IPPROTO_TCP && len(rest) >= 20 && int(rest[12]>>4)*4 <= len(rest):
		parsed.sequence = binary.BigEndian.Uint32(rest[4:])
		parsed.synchronizing = rest[13]&0x02 != 0
		parsed.payload = rest[int(rest[12]>>4)*4:]
	case protocol == unix.IPPROTO_UDP && len(rest) >= 8:
		parsed.udp = true
		parsed.payload = rest[8:]
	default:
		return packet{}, false
	}
	parsed.sourcePort = binary.BigEndian.Uint16(rest[0:])
	parsed.destinationPort = binary.BigEndian.Uint16(rest[2:])
	return parsed, true
}

// A case is one set against one mode of the box, with the outcome the stand
// insists on. An empty expectation is measured and reported, not judged.
type standCase struct {
	name     string
	strategy string
	mode     string
	host     string
	size     int
	expect   string
	// postQuantum offers ML-KEM, whose key share carries the hello past one segment.
	postQuantum bool
	// port is the server's, zero is 443.
	port int
}

const (
	opens = "opens"
	fails = "fails"
)

const (
	split    = `{"tls":{"split":["midsld"]}}`
	records  = `{"tls":{"records":["midsld"]}}`
	disorder = `{"tls":{"split":["midsld"],"disorder":true,"hops":1}}`
	fake     = `{"tls":{"split":["-1"],"fake":true,"fakeHops":2}}`
	small    = `{"maxSegment":64}`
)

var standCases = []standCase{
	{"plain", `{}`, modeFirst, blockedName, 1, fails, false, 0},
	{"plain ML-KEM", `{}`, modeFirst, blockedName, 1, "", true, 0},
	{"plain ML-KEM", `{}`, modeStream, blockedName, 1, fails, true, 0},
	{"plain", `{}`, modeStream, blockedName, 1, fails, false, 0},
	{"plain", `{}`, modeStream, allowedName, 1, opens, false, 0},
	{"split", split, modeFirst, blockedName, 1, "", false, 0},
	{"split", split, modeStream, blockedName, 1, "", false, 0},
	{"records", records, modeFirst, blockedName, 1, "", false, 0},
	{"records", records, modeStream, blockedName, 1, "", false, 0},
	{"disorder", disorder, modeFirst, blockedName, 1, "", false, 0},
	{"disorder", disorder, modeStream, blockedName, 1, "", false, 0},
	{"fake", fake, modeFirst, blockedName, 1, opens, false, 0},
	{"fake", fake, modeStream, blockedName, 1, opens, false, 0},
	{"fake", fake, modeStream, allowedName, 1, opens, false, 0},
	{"small segment", small, modeFirst, blockedName, 1, "", false, 0},
	{"small segment", small, modeStream, blockedName, 1, "", false, 0},
	{"plain 1 MiB", `{}`, modeFirst, allowedName, 1 << 20, opens, false, 0},
	{"split 1 MiB", split, modeFirst, allowedName, 1 << 20, opens, false, 0},
	{"records 1 MiB", records, modeFirst, allowedName, 1 << 20, opens, false, 0},
	{"fake 1 MiB", fake, modeFirst, allowedName, 1 << 20, opens, false, 0},
	{"small segment 1 MiB", small, modeFirst, allowedName, 1 << 20, opens, false, 0},
	{"plain after a retry", `{}`, modeEvery, blockedName, 1, fails, false, retryPort},
	{"split after a retry", split, modeEvery, blockedName, 1, opens, false, retryPort},
	{"plain after STARTTLS", `{}`, modeEvery, blockedName, 1, fails, false, upgradePort},
	{"split after STARTTLS", split, modeEvery, blockedName, 1, opens, false, upgradePort},
	{"plain 8 KiB", `{}`, modeThreshold, allowedName, 8 * 1024, opens, false, 0},
	{"plain 64 KiB", `{}`, modeThreshold, allowedName, 64 * 1024, fails, false, 0},
	{"fake 64 KiB", fake, modeThreshold, allowedName, 64 * 1024, fails, false, 0},
}

// standTries is how many connections every case makes, one after another.
const standTries = 10

func standClient(t *testing.T) {
	for _, family := range []string{"VERQIS_DPI_SERVER4", "VERQIS_DPI_SERVER6"} {
		host := os.Getenv(family)
		if host == "" {
			continue
		}
		for _, one := range standCases {
			server := net.JoinHostPort(host, strconv.Itoa(cmp.Or(one.port, 443)))
			t.Run(fmt.Sprintf("%s/%s/%s/%s", host, one.mode, one.name, one.host), func(t *testing.T) {
				setMode(t, one.mode)
				strategy, err := dpi.ParseStrategy(json.RawMessage(one.strategy))
				if err != nil {
					t.Fatal(err)
				}
				var times, totals []time.Duration
				var failure error
				received := segmentsIn(t)
				for range standTries {
					took, total, err := fetch(server, strategy, one.host, one.size, one.postQuantum)
					if err != nil {
						failure = err
						continue
					}
					times = append(times, took)
					totals = append(totals, total)
				}
				t.Logf("%d/%d opened; handshake p50 %v, p95 %v; whole p50 %v; %d segments in a connection; last failure: %v",
					len(times), standTries, percentile(times, 50), percentile(times, 95), percentile(totals, 50),
					(segmentsIn(t)-received)/standTries, failure)
				switch {
				case one.expect == opens && len(times) != standTries:
					t.Errorf("opened %d of %d", len(times), standTries)
				case one.expect == fails && len(times) != 0:
					t.Errorf("the box let %d of %d through", len(times), standTries)
				}
			})
		}
		if core := os.Getenv("VERQIS_DPI_XRAY_CORE"); core != "" {
			xrayClient(t, host, core)
		}
		t.Run(host+"/quic", func(t *testing.T) {
			setMode(t, modeFirst)
			address := net.JoinHostPort(host, "443")
			for _, version := range []dpiprobe.QUICVersion{dpiprobe.QUICv1, dpiprobe.QUICv2} {
				if !askQUIC(t, address, allowedName, version) {
					t.Errorf("an allowed name's Initial of %#x was not answered", version.Number())
				}
				if askQUIC(t, address, blockedName, version) {
					t.Errorf("a blocked name's Initial of %#x was answered", version.Number())
				}
			}
			setMode(t, modeVersionOne)
			if askQUIC(t, address, blockedName, dpiprobe.QUICv1) || !askQUIC(t, address, blockedName, dpiprobe.QUICv2) {
				t.Error("a box reading version 1 alone did not silence version 1 and pass version 2")
			}
		})
	}
}

// segmentsIn is the TCP segments this namespace has received, the price a
// small segment puts on what the server sends.
func segmentsIn(t *testing.T) int {
	t.Helper()
	counters, err := os.ReadFile("/proc/net/snmp")
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for line := range strings.Lines(string(counters)) {
		fields := strings.Fields(line)
		if len(fields) == 0 || fields[0] != "Tcp:" {
			continue
		}
		if names == nil {
			names = fields
			continue
		}
		for index, name := range names {
			if name == "InSegs" && index < len(fields) {
				count, _ := strconv.Atoi(fields[index])
				return count
			}
		}
	}
	t.Fatal("no InSegs in /proc/net/snmp")
	return 0
}

func setMode(t *testing.T, mode string) {
	t.Helper()
	if err := os.WriteFile(modeFile, []byte(mode), 0o644); err != nil {
		t.Fatal(err)
	}
}

// fetch opens one connection with the set, completes the handshake for
// [host], reads [size] bytes and answers how long the handshake and the whole
// took.
func fetch(server string, strategy dpi.Strategy, host string, size int, postQuantum bool) (time.Duration, time.Duration, error) {
	dialer := net.Dialer{Timeout: 3 * time.Second}
	if strategy.MaxSegment > 0 {
		dialer.Control = func(_, _ string, raw syscall.RawConn) error {
			return raw.Control(func(descriptor uintptr) { _ = dpi.SetMaxSegment(descriptor, strategy.MaxSegment) })
		}
	}
	raw, err := dialer.Dial("tcp", server)
	if err != nil {
		return 0, 0, err
	}
	defer raw.Close()
	_ = raw.SetDeadline(time.Now().Add(3 * time.Second))
	started := time.Now()
	config := &tls.Config{ServerName: host, InsecureSkipVerify: true, CurvePreferences: []tls.CurveID{tls.X25519, tls.CurveP256}}
	if postQuantum {
		config.CurvePreferences = []tls.CurveID{tls.X25519MLKEM768, tls.X25519}
	}
	wrapped := dpi.NewConn(raw, strategy, host, nil, nil)
	if strings.HasSuffix(server, fmt.Sprintf(":%d", upgradePort)) {
		if err := startTLS(wrapped); err != nil {
			return 0, 0, err
		}
	}
	connection := tls.Client(wrapped, config)
	if err := connection.Handshake(); err != nil {
		return 0, 0, err
	}
	took := time.Since(started)
	_ = raw.SetDeadline(time.Now().Add(10 * time.Second))
	if _, err := fmt.Fprintf(connection, "GET /?n=%d HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n", size, host); err != nil {
		return 0, 0, err
	}
	response, err := http.ReadResponse(bufio.NewReader(connection), nil)
	if err != nil {
		return 0, 0, err
	}
	defer response.Body.Close()
	read, err := io.Copy(io.Discard, response.Body)
	if err != nil {
		return 0, 0, err
	}
	if read != int64(size) {
		return 0, 0, fmt.Errorf("read %d of %d", read, size)
	}
	return took, time.Since(started), nil
}

// xrayCase is a set of `xray_cases.json`. Its outbound is the one the app
// writes for it, translated on the host by `tool/xray_dpi_outbounds.dart`.
type xrayCase struct {
	Name     string          `json:"name"`
	Strategy json.RawMessage `json:"strategy"`
}

// xrayClient writes each set of `xray_cases.json` through the copy of the core
// the engines are built from, to the same box: what XRay makes of the set,
// measured beside what the router does with it.
func xrayClient(t *testing.T, host, core string) {
	document, err := os.ReadFile(os.Getenv("VERQIS_DPI_XRAY_CASES"))
	if err != nil {
		t.Fatal(err)
	}
	var cases []xrayCase
	if err := json.Unmarshal(document, &cases); err != nil {
		t.Fatal(err)
	}
	translated, err := os.ReadFile(os.Getenv("VERQIS_DPI_XRAY_OUTBOUNDS"))
	if err != nil {
		t.Fatal(err)
	}
	var outbounds map[string]json.RawMessage
	if err := json.Unmarshal(translated, &outbounds); err != nil {
		t.Fatal(err)
	}
	for _, one := range cases {
		for _, mode := range []string{modeFirst, modeStream} {
			t.Run(fmt.Sprintf("%s/xray %s/%s", host, mode, one.Name), func(t *testing.T) {
				setMode(t, mode)
				proxy := runCore(t, core, outbounds[one.Name])
				var times []time.Duration
				var failure error
				for range standTries {
					took, err := fetchThrough(proxy, net.JoinHostPort(host, "443"), blockedName)
					if err != nil {
						failure = err
						continue
					}
					times = append(times, took)
				}
				t.Logf("%d/%d opened; handshake p50 %v; last failure: %v", len(times), standTries, percentile(times, 50), failure)
				if one.Name == "plain" && len(times) != 0 {
					t.Errorf("the box let %d of %d through", len(times), standTries)
				}
			})
		}
	}
}

// runCore starts the core with a SOCKS inbound in front of [outbound], or of a
// plain freedom where the translation left nothing, and answers its address.
func runCore(t *testing.T, core string, outbound json.RawMessage) string {
	t.Helper()
	if len(outbound) == 0 || string(outbound) == "null" {
		outbound = json.RawMessage(`{"protocol":"freedom"}`)
	}
	const address = "127.0.0.1:10800"
	document := fmt.Sprintf(`{"log":{"loglevel":"none"},`+
		`"inbounds":[{"listen":"127.0.0.1","port":10800,"protocol":"socks","settings":{"udp":false}}],`+
		`"outbounds":[%s]}`, outbound)
	process := exec.Command(core)
	process.Stdin = strings.NewReader(document)
	process.Stderr = os.Stderr
	if err := process.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = process.Process.Signal(os.Interrupt)
		_ = process.Wait()
	})
	for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); time.Sleep(50 * time.Millisecond) {
		if probe, err := net.Dial("tcp", address); err == nil {
			_ = probe.Close()
			return address
		}
	}
	t.Fatal("the core did not listen")
	return ""
}

// fetchThrough opens one connection to [server] through the SOCKS inbound at
// [proxy] and completes the handshake for [host].
func fetchThrough(proxy, server, host string) (time.Duration, error) {
	connection, err := net.DialTimeout("tcp", proxy, 3*time.Second)
	if err != nil {
		return 0, err
	}
	defer connection.Close()
	_ = connection.SetDeadline(time.Now().Add(3 * time.Second))
	address, err := netip.ParseAddrPort(server)
	if err != nil {
		return 0, err
	}
	request := []byte{5, 1, 0}
	if _, err := connection.Write(request); err != nil {
		return 0, err
	}
	reply := make([]byte, 2)
	if _, err := io.ReadFull(connection, reply); err != nil || reply[1] != 0 {
		return 0, fmt.Errorf("the proxy refused: %v", err)
	}
	connect := []byte{5, 1, 0, 1}
	if address.Addr().Is6() {
		connect[3] = 4
	}
	connect = append(connect, address.Addr().AsSlice()...)
	connect = binary.BigEndian.AppendUint16(connect, address.Port())
	if _, err := connection.Write(connect); err != nil {
		return 0, err
	}
	head := make([]byte, 4)
	if _, err := io.ReadFull(connection, head); err != nil || head[1] != 0 {
		return 0, fmt.Errorf("the proxy did not connect: %v", err)
	}
	bound := 4 + 2
	if head[3] == 4 {
		bound = 16 + 2
	}
	if _, err := io.ReadFull(connection, make([]byte, bound)); err != nil {
		return 0, err
	}
	started := time.Now()
	secured := tls.Client(connection, &tls.Config{ServerName: host, InsecureSkipVerify: true, CurvePreferences: []tls.CurveID{tls.X25519}})
	if err := secured.Handshake(); err != nil {
		return 0, err
	}
	return time.Since(started), nil
}

// startTLS asks a mail server for TLS the way a client does, so that the hello
// comes after a few plaintext commands.
func startTLS(connection net.Conn) error {
	plain := bufio.NewReader(connection)
	expect := func(code string) error {
		for {
			line, err := plain.ReadString('\n')
			if err != nil {
				return err
			}
			if !strings.HasPrefix(line, code) {
				return fmt.Errorf("the server said %q", line)
			}
			if len(line) > 3 && line[3] == ' ' {
				return nil
			}
		}
	}
	if err := expect("220"); err != nil {
		return err
	}
	if _, err := io.WriteString(connection, "EHLO client.example\r\n"); err != nil {
		return err
	}
	if err := expect("250"); err != nil {
		return err
	}
	if _, err := io.WriteString(connection, "STARTTLS\r\n"); err != nil {
		return err
	}
	return expect("220")
}

func askQUIC(t *testing.T, address string, name string, version dpiprobe.QUICVersion) bool {
	t.Helper()
	connection, err := net.Dial("udp", address)
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	_, err = dpiprobe.TryQUIC(ctx, connection, name, version)
	return err == nil
}

func percentile(times []time.Duration, rank int) time.Duration {
	if len(times) == 0 {
		return 0
	}
	sorted := slices.Clone(times)
	slices.Sort(sorted)
	return sorted[max(0, (len(sorted)*rank+99)/100-1)]
}
