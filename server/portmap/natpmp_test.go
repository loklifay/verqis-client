package portmap

import (
	"bytes"
	"encoding/binary"
	"net"
	"net/netip"
	"slices"
	"testing"
	"time"
)

func mappingRequest(opcode byte, internal, suggested uint16, lifetime uint32) []byte {
	packet := []byte{0, opcode, 0, 0}
	packet = binary.BigEndian.AppendUint16(packet, internal)
	packet = binary.BigEndian.AppendUint16(packet, suggested)
	return binary.BigEndian.AppendUint32(packet, lifetime)
}

type mappingAnswer struct {
	opcode   byte
	result   uint16
	seconds  uint32
	internal uint16
	external uint16
	lifetime uint32
}

func decodeMapping(t *testing.T, answer []byte) mappingAnswer {
	t.Helper()
	if len(answer) != 16 || answer[0] != 0 {
		t.Fatalf("answer % x", answer)
	}
	return mappingAnswer{
		opcode:   answer[1],
		result:   binary.BigEndian.Uint16(answer[2:4]),
		seconds:  binary.BigEndian.Uint32(answer[4:8]),
		internal: binary.BigEndian.Uint16(answer[8:10]),
		external: binary.BigEndian.Uint16(answer[10:12]),
		lifetime: binary.BigEndian.Uint32(answer[12:16]),
	}
}

func TestNATPMPAnswersTheExternalAddress(t *testing.T) {
	f := newFixture(t, "20000-20009", "")
	table := f.open()
	f.advance(90 * time.Second)
	if got, want := table.AnswerNATPMP([]byte{0, 0}, phone), []byte{0, 128, 0, 0, 0, 0, 0, 90, 203, 0, 113, 7}; !bytes.Equal(got, want) {
		t.Fatalf("answer % x, want % x", got, want)
	}
	f.public = netip.Addr{}
	table = f.open()
	if got, want := table.AnswerNATPMP([]byte{0, 0}, phone), []byte{0, 128, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0}; !bytes.Equal(got, want) {
		t.Fatalf("answer without a public address % x, want % x", got, want)
	}
}

func TestNATPMPRefusesWhatItDoesNotSpeak(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	f.advance(5 * time.Second)
	for _, tc := range []struct {
		name   string
		packet []byte
		want   []byte
	}{
		{"another version", []byte{2, 1, 0, 0}, []byte{0, 0, 0, 1, 0, 0, 0, 5}},
		{"an unknown opcode", []byte{0, 7, 0, 0, 1, 2}, []byte{0, 135, 0, 5, 1, 2}},
		{"a short unknown opcode", []byte{0, 7}, []byte{0, 135, 0, 5}},
		{"a response", []byte{0, 129, 0, 0}, nil},
		{"a short mapping", []byte{0, 1, 0, 0, 1, 2}, nil},
		{"a single byte", []byte{0}, nil},
	} {
		if got := table.AnswerNATPMP(tc.packet, phone); !bytes.Equal(got, tc.want) {
			t.Errorf("%s: answer % x, want % x", tc.name, got, tc.want)
		}
	}
}

func TestNATPMPMapsRenewsAndDeletes(t *testing.T) {
	f := newFixture(t, "20000-20002", "10.8.1.5 2\n10.8.1.6 0\n")
	table := f.open()
	if _, _, err := table.Request(laptop, request(tcpOnly, 20001)); err != nil {
		t.Fatal(err)
	}
	for _, step := range []struct {
		name    string
		address netip.Addr
		packet  []byte
		want    mappingAnswer
	}{
		{"not in the policy", tablet, mappingRequest(2, 8080, 20000, 3600), mappingAnswer{130, 2, 0, 8080, 0, 0}},
		{"the suggested port", phone, mappingRequest(2, 8080, 20002, 3600), mappingAnswer{130, 0, 0, 8080, 20002, 3600}},
		{"a suggested port that is taken", phone, mappingRequest(2, 9090, 20001, 99999), mappingAnswer{130, 0, 0, 9090, 20000, 7200}},
		{"a renewal", phone, mappingRequest(2, 8080, 0, 60), mappingAnswer{130, 0, 0, 8080, 20002, 60}},
		{"over the limit", phone, mappingRequest(2, 7070, 0, 60), mappingAnswer{130, 4, 0, 7070, 0, 0}},
		{"a held number on the other protocol", phone, mappingRequest(1, 7070, 20001, 60), mappingAnswer{129, 0, 0, 7070, 20000, 60}},
		{"the pool is used up", laptop, mappingRequest(2, 22, 0, 60), mappingAnswer{130, 4, 0, 22, 0, 0}},
		{"a deletion", phone, mappingRequest(2, 8080, 0, 0), mappingAnswer{130, 0, 0, 8080, 0, 0}},
		{"a deletion of nothing", phone, mappingRequest(2, 8080, 0, 0), mappingAnswer{130, 0, 0, 8080, 0, 0}},
	} {
		if got := decodeMapping(t, table.AnswerNATPMP(step.packet, step.address)); got != step.want {
			t.Fatalf("%s: %+v, want %+v", step.name, got, step.want)
		}
	}
	want := []string{"10.8.1.5 tcp 20000>9090", "10.8.1.5 udp 20000>7070", "10.8.1.6 tcp 20001>20001"}
	if got := ports(table.List()); !slices.Equal(got, want) {
		t.Fatalf("leases %v", got)
	}

	if got := decodeMapping(t, table.AnswerNATPMP(mappingRequest(2, 0, 0, 0), phone)); got.result != 0 {
		t.Fatalf("deleting all: %+v", got)
	}
	want = []string{"10.8.1.5 udp 20000>7070", "10.8.1.6 tcp 20001>20001"}
	if got := ports(table.List()); !slices.Equal(got, want) {
		t.Fatalf("after deleting all tcp: %v", got)
	}
}

func TestNATPMPNeverTouchesTheAppsLeases(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	if _, _, err := table.Request(phone, request(tcpOnly, 20005)); err != nil {
		t.Fatal(err)
	}
	if got := decodeMapping(t, table.AnswerNATPMP(mappingRequest(2, 0, 0, 0), phone)); got.result != 0 {
		t.Fatalf("deleting all: %+v", got)
	}
	leases := table.List()
	if len(leases) != 1 || leases[0].Expires != nil {
		t.Fatalf("leases %v", ports(leases))
	}
	if got := decodeMapping(t, table.AnswerNATPMP(mappingRequest(2, 20005, 20005, 60), phone)); got.external == 20005 {
		t.Fatalf("a mapping took over the app's lease: %+v", got)
	}
}

func TestNATPMPAnswersACallerInsideTheTunnelNetworkOverTheSocket(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	table.config.Network = netip.MustParsePrefix("127.0.0.2/8")
	server, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	served := make(chan error, 1)
	go func() { served <- ServeNATPMP(server, table) }()
	client, err := net.DialUDP("udp", nil, server.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	if _, err := client.Write([]byte{0, 0}); err != nil {
		t.Fatal(err)
	}
	client.SetReadDeadline(time.Now().Add(5 * time.Second))
	answer := make([]byte, 64)
	size, err := client.Read(answer)
	if err != nil {
		t.Errorf("a caller inside the tunnel got no answer: %v", err)
	} else if want := []byte{0, 128, 0, 0}; !bytes.Equal(answer[:4], want) || size != 12 {
		t.Errorf("answer % x, want 12 bytes beginning % x", answer[:size], want)
	}
	server.Close()
	if err := <-served; err != nil {
		t.Fatal(err)
	}
}

func TestNATPMPAnswersOnlyTheTunnelNetwork(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	server, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	served := make(chan error, 1)
	go func() { served <- ServeNATPMP(server, table) }()
	client, err := net.DialUDP("udp", nil, server.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	if _, err := client.Write([]byte{0, 0}); err != nil {
		t.Fatal(err)
	}
	client.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
	if size, err := client.Read(make([]byte, 64)); err == nil {
		t.Fatalf("a caller outside the tunnel got %d bytes", size)
	}
	server.Close()
	if err := <-served; err != nil {
		t.Fatal(err)
	}
}
