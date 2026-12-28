package portmap

import (
	"errors"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

func TestTheControlSocketListsAndDrops(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n10.8.1.6 0\n")
	table := f.open()
	if _, _, err := table.Request(phone, request(both, 20001)); err != nil {
		t.Fatal(err)
	}
	if _, err := table.Map(laptop, UDP, 4500, 20007, time.Hour); err != nil {
		t.Fatal(err)
	}

	directory, err := os.MkdirTemp("", "pm")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(directory)
	socket := filepath.Join(directory, "s")
	listener, err := net.Listen("unix", socket)
	if err != nil {
		t.Skipf("no unix sockets here: %v", err)
	}
	server := &http.Server{Handler: NewControlHandler(table)}
	go server.Serve(listener)
	defer server.Close()

	leases, err := ControlList(socket)
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"10.8.1.5 tcp 20001>20001", "10.8.1.5 udp 20001>20001", "10.8.1.6 udp 20007>4500"}
	if got := ports(leases); !slices.Equal(got, want) {
		t.Fatalf("list = %v", got)
	}
	if err := ControlDrop(socket, UDP, 20007); err != nil {
		t.Fatal(err)
	}
	if err := ControlDrop(socket, UDP, 20007); !errors.Is(err, ErrNotFound) {
		t.Fatalf("dropping twice gave %v", err)
	}
	if err := ControlDrop(socket, Protocol("sctp"), 20001); err == nil || errors.Is(err, ErrNotFound) {
		t.Fatalf("a bad protocol gave %v", err)
	}
	leases, err = ControlList(socket)
	if err != nil || len(leases) != 2 {
		t.Fatalf("list after drop = %v, %v", ports(leases), err)
	}
	if _, err := ControlList(filepath.Join(directory, "missing")); err == nil {
		t.Fatal("a missing daemon answered")
	}
}
