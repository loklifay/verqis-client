// Copied into conn/ by tool/awg_engine_patch.dart.
package conn

import (
	"bytes"
	"errors"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"syscall"
	"testing"
	"time"

	"golang.org/x/sys/unix"
)

const (
	verqisOwnNetwork = "VERQIS_OWN_NETWORK"
	verqisNarrowPath = 1400
)

// The loopback of a network of its own is narrowed below the batch, which takes a second process.
func TestVerqisABatchWiderThanThePathArrives(t *testing.T) {
	if os.Getenv(verqisOwnNetwork) == "" {
		again := exec.Command(os.Args[0], "-test.run=^"+t.Name()+"$", "-test.v")
		again.Env = append(os.Environ(), verqisOwnNetwork+"=1")
		again.SysProcAttr = &syscall.SysProcAttr{
			Cloneflags:  syscall.CLONE_NEWUSER | syscall.CLONE_NEWNET,
			UidMappings: []syscall.SysProcIDMap{{HostID: os.Getuid(), Size: 1}},
		}
		said, err := again.CombinedOutput()
		if len(said) == 0 && err != nil {
			t.Skip("no network of its own here: ", err)
		}
		if err != nil {
			t.Fatalf("%v\n%s", err, said)
		}
		return
	}
	verqisNarrowLoopback(t)

	receiver, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer receiver.Close()
	bind := NewStdNetBind().(*StdNetBind)
	if _, _, err := bind.Open(0); err != nil {
		t.Fatal(err)
	}
	defer bind.Close()
	if !bind.ipv4TxOffload {
		t.Skip("this kernel sends no UDP in batches")
	}

	batch := make([][]byte, 4)
	for i := range batch {
		batch[i] = append(make([]byte, 0, 1<<16), bytes.Repeat([]byte{byte(i)}, verqisNarrowPath)...)
	}
	to := receiver.LocalAddr().(*net.UDPAddr).AddrPort()
	err = bind.Send(batch, &StdNetEndpoint{AddrPort: netip.AddrPortFrom(to.Addr().Unmap(), to.Port())})
	// An older kernel says EINVAL, on which upstream gives the batches up for good.
	if disabled := (ErrUDPGSODisabled{}); errors.As(err, &disabled) {
		err = disabled.RetryErr
	} else if !bind.ipv4TxOffload {
		t.Error("one narrow path took batches from every peer")
	}
	if err != nil {
		t.Errorf("send = %v", err)
	}

	buffer := make([]byte, 1<<16)
	_ = receiver.SetReadDeadline(time.Now().Add(2 * time.Second))
	for i := range batch {
		size, _, err := receiver.ReadFromUDP(buffer)
		if err != nil {
			t.Fatalf("datagram %d never arrived: %v", i, err)
		}
		if !bytes.Equal(buffer[:size], batch[i]) {
			t.Errorf("datagram %d came back as %d bytes", i, size)
		}
	}
}

func verqisNarrowLoopback(t *testing.T) {
	t.Helper()
	socket, err := unix.Socket(unix.AF_INET, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer unix.Close(socket)
	loopback, err := unix.NewIfreq("lo")
	if err != nil {
		t.Fatal(err)
	}
	loopback.SetUint32(verqisNarrowPath)
	err = unix.IoctlIfreq(socket, unix.SIOCSIFMTU, loopback)
	if errors.Is(err, unix.EPERM) {
		t.Skip("no rights in a network of its own here: ", err)
	}
	if err != nil {
		t.Fatal(err)
	}
	loopback.SetUint16(unix.IFF_UP | unix.IFF_RUNNING)
	if err := unix.IoctlIfreq(socket, unix.SIOCSIFFLAGS, loopback); err != nil {
		t.Fatal(err)
	}
}

// A server with several addresses answers from the one the client called: behind
// a NAT any other never reaches it.
func TestVerqisAnAnswerLeavesFromTheAddressCalled(t *testing.T) {
	bind := NewStdNetBind().(*StdNetBind)
	receivers, port, err := bind.Open(0)
	if err != nil {
		t.Fatal(err)
	}
	defer bind.Close()
	if !bind.ipv4RxOffload {
		t.Skip("this kernel joins no received UDP")
	}

	client, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	called := netip.AddrPortFrom(netip.MustParseAddr("127.0.0.2"), port)
	if _, err := client.WriteToUDPAddrPort([]byte("hello"), called); err != nil {
		t.Fatal(err)
	}

	packets, sizes, endpoints := make([][]byte, bind.BatchSize()), make([]int, bind.BatchSize()), make([]Endpoint, bind.BatchSize())
	for i := range packets {
		packets[i] = make([]byte, 1<<16)
	}
	// The first of the receivers is the IPv4 one.
	if count, err := receivers[0](packets, sizes, endpoints); err != nil || count != 1 {
		t.Fatalf("receive = %d, %v", count, err)
	}
	if err := bind.Send([][]byte{[]byte("answer")}, endpoints[0]); err != nil {
		t.Fatal(err)
	}
	_ = client.SetReadDeadline(time.Now().Add(2 * time.Second))
	_, from, err := client.ReadFromUDPAddrPort(make([]byte, 64))
	if err != nil {
		t.Fatal(err)
	}
	if from != called {
		t.Errorf("the answer came from %v, the client called %v", from, called)
	}
}
