package main

import (
	"bytes"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"verqis.local/portmap"
)

func TestTheListenersAreBoundToTheTunnelAddressAndNothingElse(t *testing.T) {
	for _, address := range []string{"0.0.0.0", "::"} {
		if listener, err := listenTCP(netip.MustParseAddr(address), 0); err == nil {
			listener.Close()
			t.Fatalf("listenTCP took %s", address)
		}
		if connection, err := listenUDP(netip.MustParseAddr(address), 0); err == nil {
			connection.Close()
			t.Fatalf("listenUDP took %s", address)
		}
	}
	listener, err := listenTCP(netip.MustParseAddr("127.0.0.1"), 0)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	if bound := netip.MustParseAddrPort(listener.Addr().String()); bound.Addr() != netip.MustParseAddr("127.0.0.1") {
		t.Fatalf("bound to %s", bound)
	}
	connection, err := listenUDP(netip.MustParseAddr("127.0.0.1"), 0)
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	if bound := netip.MustParseAddrPort(connection.LocalAddr().String()); bound.Addr() != netip.MustParseAddr("127.0.0.1") {
		t.Fatalf("bound to %s", bound)
	}
}

func TestTheTunnelNetworkIsTheIPv4OneOfTheInterface(t *testing.T) {
	addresses := []net.Addr{
		&net.IPNet{IP: net.ParseIP("fd00::1"), Mask: net.CIDRMask(64, 128)},
		&net.IPNet{IP: net.ParseIP("10.8.1.1").To4(), Mask: net.CIDRMask(24, 32)},
	}
	network, found := tunnelNetwork(addresses)
	if !found || network != netip.MustParsePrefix("10.8.1.1/24") {
		t.Fatalf("tunnelNetwork = %s, %v", network, found)
	}
	sixteenBytes := []net.Addr{&net.IPNet{IP: net.ParseIP("10.8.0.1"), Mask: net.CIDRMask(112, 128)}}
	if network, found := tunnelNetwork(sixteenBytes); !found || network != netip.MustParsePrefix("10.8.0.1/16") {
		t.Fatalf("a 16-byte mask gave %s, %v", network, found)
	}
	if _, found := tunnelNetwork(addresses[:1]); found {
		t.Fatal("an interface without IPv4 gave a network")
	}
}

type emptyRunner struct{}

func (emptyRunner) Iptables(...string) (string, error) { return "", nil }

func (emptyRunner) ForgetConnections(portmap.Protocol, uint16, netip.Addr) error { return nil }

func TestTheSubcommandsExitWithTheAgreedCodes(t *testing.T) {
	directory, err := os.MkdirTemp("", "pm")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(directory)
	policy := filepath.Join(directory, "policy")
	if err := os.WriteFile(policy, []byte("10.8.1.5 0\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	pool, err := portmap.ParsePool("20000-20009")
	if err != nil {
		t.Fatal(err)
	}
	table, err := portmap.Open(portmap.Config{
		Interface: "awg0", Network: netip.MustParsePrefix("10.8.1.1/24"), Pool: pool,
		PolicyPath: policy, StatePath: filepath.Join(directory, "leases.json"),
		Tag: "verqis-portmap:test:", Runner: emptyRunner{}, Logf: t.Logf,
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := table.Request(netip.MustParseAddr("10.8.1.5"), portmap.Request{
		Protocols: []portmap.Protocol{portmap.TCP}, Port: 20003, Lifetime: time.Hour,
	}); err != nil {
		t.Fatal(err)
	}
	socket := filepath.Join(directory, "s")
	listener, err := net.Listen("unix", socket)
	if err != nil {
		t.Skipf("no unix sockets here: %v", err)
	}
	server := &http.Server{Handler: portmap.NewControlHandler(table)}
	go server.Serve(listener)
	defer server.Close()

	var out, stderr bytes.Buffer
	if code := listTo(&out, &stderr, []string{"-socket", socket}); code != 0 || !strings.Contains(out.String(), `"external": 20003`) {
		t.Fatalf("list = %d, %q, %q", code, out.String(), stderr.String())
	}
	for _, tc := range []struct {
		args []string
		code int
	}{
		{[]string{"-socket", socket, "tcp", "20003"}, 0},
		{[]string{"-socket", socket, "tcp", "20003"}, exitNotFound},
		{[]string{"-socket", socket, "sctp", "20003"}, 1},
		{[]string{"-socket", socket, "tcp"}, 1},
		{[]string{"-socket", filepath.Join(directory, "missing"), "tcp", "20003"}, 1},
	} {
		if code := dropTo(&stderr, tc.args); code != tc.code {
			t.Errorf("drop %v = %d, want %d", tc.args, code, tc.code)
		}
	}
	if code := listTo(&out, &stderr, []string{"-socket", filepath.Join(directory, "missing")}); code != 1 {
		t.Fatalf("list without a daemon = %d", code)
	}
}
