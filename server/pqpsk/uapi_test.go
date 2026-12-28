package pqpsk

import (
	"bufio"
	"net/netip"
	"strings"
	"testing"
	"time"
)

func hexKey(fill byte) string {
	return Key{fill, fill, fill}.Hex()
}

const answerTail = "errno=0\n\nprivate_key=next\n"

func TestPeersAreReadUpToTheEndOfTheAnswer(t *testing.T) {
	answer := "private_key=" + hexKey(9) + "\n" +
		"listen_port=51820\n" +
		"public_key=" + hexKey(1) + "\n" +
		"preshared_key=" + hexKey(2) + "\n" +
		"allowed_ip=10.8.1.2/32\n" +
		"allowed_ip=fd00::2/128\n" +
		"last_handshake_time_sec=1700000000\n" +
		"last_handshake_time_nsec=500\n" +
		"public_key=" + hexKey(3) + "\n" +
		"allowed_ip=10.8.1.3/32\n" +
		"last_handshake_time_sec=0\n" +
		answerTail
	reader := bufio.NewReader(strings.NewReader(answer))

	peers, err := ParsePeers(reader)
	if err != nil {
		t.Fatal(err)
	}
	if len(peers) != 2 {
		t.Fatalf("%d peers", len(peers))
	}
	first := peers[0]
	if first.PublicKey != (Key{1, 1, 1}) || first.PresharedKey != (Key{2, 2, 2}) {
		t.Fatalf("first peer keys = %s, %s", first.PublicKey, first.PresharedKey)
	}
	if len(first.AllowedIPs) != 2 || !first.LastHandshake.Equal(time.Unix(1700000000, 500)) {
		t.Fatalf("first peer = %+v", first)
	}
	if !peers[1].PresharedKey.IsZero() || !peers[1].LastHandshake.IsZero() {
		t.Fatalf("second peer = %+v", peers[1])
	}
	if rest, _ := reader.ReadString('\n'); rest != "private_key=next\n" {
		t.Fatalf("the next answer starts with %q", rest)
	}
}

func TestARefusalIsAnErrorAndStillConsumesTheAnswer(t *testing.T) {
	reader := bufio.NewReader(strings.NewReader("errno=-22\n\nerrno=0\n\n"))
	if _, err := ParsePeers(reader); err == nil {
		t.Fatal("errno=-22 read as success")
	}
	if peers, err := ParsePeers(reader); err != nil || len(peers) != 0 {
		t.Fatalf("the next answer = %v, %v", peers, err)
	}
}

func TestATruncatedAnswerIsAnError(t *testing.T) {
	reader := bufio.NewReader(strings.NewReader("public_key=" + hexKey(1) + "\n"))
	if _, err := ParsePeers(reader); err == nil {
		t.Fatal("a truncated answer read as success")
	}
}

func TestTheSourceAddressNamesThePeerByItsLongestPrefix(t *testing.T) {
	peers := []Peer{
		{PublicKey: Key{1}, AllowedIPs: []netip.Prefix{netip.MustParsePrefix("10.8.1.0/24")}},
		{PublicKey: Key{2}, AllowedIPs: []netip.Prefix{netip.MustParsePrefix("10.8.1.2/32")}},
		{PublicKey: Key{3}, AllowedIPs: []netip.Prefix{netip.MustParsePrefix("fd00::3/128")}},
	}
	for _, test := range []struct {
		address string
		want    Key
		found   bool
	}{
		{"10.8.1.2", Key{2}, true},
		{"10.8.1.9", Key{1}, true},
		{"::ffff:10.8.1.2", Key{2}, true},
		{"fd00::3", Key{3}, true},
		{"10.9.0.1", Key{}, false},
	} {
		peer, found := PeerOf(peers, netip.MustParseAddr(test.address))
		if found != test.found || peer.PublicKey != test.want {
			t.Errorf("PeerOf(%s) = %s, %v", test.address, peer.PublicKey, found)
		}
	}
}
