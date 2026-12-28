package proxyport

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"testing"
	"time"

	"verqis.local/netkit/proxyport/porttest"
	"verqis.local/netkit/socks5"
)

func invite(t *testing.T, port *Port, name string, until time.Time) {
	t.Helper()
	if err := port.Admit(Guest{ID: name, User: name, Password: "guest", Until: until}); err != nil {
		t.Fatalf("%s was not let in: %v", name, err)
	}
}

// echoes answers whether a flow still carries what it is sent.
func echoes(connection net.Conn) bool {
	if _, err := connection.Write([]byte("x")); err != nil {
		return false
	}
	_, err := io.ReadFull(connection, make([]byte, 1))
	return err == nil
}

// ended fails unless the port closed [connection]: a read that runs into the
// deadline of the test is a flow left open.
func ended(t *testing.T, connection net.Conn) {
	t.Helper()
	_, err := connection.Read(make([]byte, 1))
	var timeout net.Error
	if err == nil || errors.As(err, &timeout) && timeout.Timeout() {
		t.Errorf("the flow was left open: %v", err)
	}
}

func TestRevokingAGuestEndsItsFlowsAlone(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	port := portOn(t, dial.dial)
	invite(t, port, "anna", time.Time{})
	invite(t, port, "boris", time.Time{})
	where := socks5.Target{Name: "example.com", Port: 443}
	flows := map[string]net.Conn{}
	for user, password := range map[string]string{"user": "secret", "anna": "guest", "boris": "guest"} {
		connection, code := porttest.Speak(t, port.Address(), user, password, where)
		if code != socks5.ReplySucceeded || !echoes(connection) {
			t.Fatalf("the flow of %s was answered %d", user, code)
		}
		flows[user] = connection
	}
	if clients := port.Clients(); clients != 1 {
		t.Errorf("three flows from one address count as %d clients", clients)
	}

	if !port.Revoke("anna") {
		t.Fatal("the invitation was not found")
	}

	ended(t, flows["anna"])
	for _, user := range []string{"user", "boris"} {
		if !echoes(flows[user]) {
			t.Errorf("the flow of %s went with another's invitation", user)
		}
	}
	if _, code := porttest.Speak(t, port.Address(), "anna", "guest", where); code != socks5.ReplyNotAllowed {
		t.Errorf("a revoked guest was answered %d", code)
	}
	if port.Revoke("anna") {
		t.Error("the invitation was revoked twice")
	}
}

func TestRevokingAGuestEndsItsTunnelsOverHTTP(t *testing.T) {
	port := portOn(t, (&recordingDial{to: porttest.EchoServer(t)}).dial)
	invite(t, port, "anna", time.Time{})
	request := "CONNECT example.com:443 HTTP/1.1\r\nProxy-Authorization: " + porttest.Basic("anna", "guest") + "\r\n\r\n"
	response, connection, _ := porttest.HTTP(t, port.Address(), request)
	if response.StatusCode != 200 || !echoes(connection) {
		t.Fatalf("the guest was answered %d", response.StatusCode)
	}

	port.Revoke("anna")

	ended(t, connection)
	if refused, _, _ := porttest.HTTP(t, port.Address(), request); refused.StatusCode != 407 {
		t.Errorf("a revoked guest was answered %d, want a challenge", refused.StatusCode)
	}
}

func TestRevokingAGuestEndsItsDialInFlightAndItsAssociation(t *testing.T) {
	dialling := make(chan context.Context, 1)
	associated := make(chan context.Context, 1)
	port := &Port{
		Listen:   netip.MustParseAddrPort("127.0.0.1:0"),
		User:     "user",
		Password: "secret",
		Dial: func(ctx context.Context, _ socks5.Target) (net.Conn, error) {
			dialling <- ctx
			<-ctx.Done()
			return nil, ctx.Err()
		},
		Associate: func(ctx context.Context, control net.Conn, _ socks5.Target) {
			associated <- ctx
			_, _ = io.Copy(io.Discard, control)
		},
	}
	if err := port.Start(); err != nil {
		t.Fatalf("the port would not open: %v", err)
	}
	t.Cleanup(port.Close)
	invite(t, port, "anna", time.Time{})
	for _, command := range []byte{socks5.CommandConnect, socks5.CommandAssociate} {
		connection, code := porttest.Knock(t, port.Address(), "anna", "guest")
		if code != socks5.ReplySucceeded {
			t.Fatalf("the guest was refused: %d", code)
		}
		if _, err := connection.Write(porttest.Request(command, socks5.Target{Address: netip.IPv4Unspecified(), Port: 80})); err != nil {
			t.Fatalf("the request was not sent: %v", err)
		}
	}
	lifetimes := []context.Context{<-dialling, <-associated}

	port.Revoke("anna")

	for _, lifetime := range lifetimes {
		<-lifetime.Done()
	}
	waitFor(t, func() bool { return port.flows.used.Load() == 0 })
}

func TestAnInvitationEndsByItselfWithItsFlows(t *testing.T) {
	port := portOn(t, (&recordingDial{to: porttest.EchoServer(t)}).dial)
	invite(t, port, "anna", time.Now().Add(time.Second))
	connection, code := porttest.Speak(t, port.Address(), "anna", "guest", socks5.Target{Name: "example.com", Port: 443})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the guest was answered %d", code)
	}

	ended(t, connection)

	if held := port.Guests(); len(held) != 0 {
		t.Errorf("an invitation past its time is still held: %v", held)
	}
}

// A sleep moves the wall clock alone, and a clock set back the other way.
func TestAnInvitationIsOverByWhicheverClockGetsThereFirst(t *testing.T) {
	given := time.Now()
	hour := expiryOf(given.Add(time.Hour), given)
	if left := hour.left(given.Add(59 * time.Minute)); left != time.Minute {
		t.Errorf("a minute before the end %v is left", left)
	}
	if left := hour.left(given.Round(0).Add(time.Hour)); left > 0 {
		t.Errorf("an hour of the wall clock left %v", left)
	}
	setBack := expiry{until: given.Round(0).Add(2 * time.Hour), given: given, lifetime: time.Hour}
	if left := setBack.left(given.Add(time.Hour)); left > 0 {
		t.Errorf("a clock set back by an hour left %v", left)
	}
	if left := expiryOf(time.Time{}, given).left(given.Add(1000 * time.Hour)); left <= 0 {
		t.Error("an invitation without an end is over")
	}
}

func TestAnInvitationThatCannotStandIsRefused(t *testing.T) {
	port := portOn(t, (&recordingDial{}).dial)
	invite(t, port, "anna", time.Time{})
	for name, invited := range map[string]Guest{
		"no password":      {ID: "x", User: "x"},
		"no id":            {User: "x", Password: "x"},
		"the owner's user": {ID: "x", User: "user", Password: "x"},
		"another's user":   {ID: "x", User: "anna", Password: "x"},
		"another's id":     {ID: "anna", User: "x", Password: "x"},
		"a moment gone by": {ID: "x", User: "x", Password: "x", Until: time.Now().Add(-time.Second)},
		"a user too long":  {ID: "x", User: string(make([]byte, 256)), Password: "x"},
	} {
		if err := port.Admit(invited); !errors.Is(err, ErrGuestInvalid) {
			t.Errorf("%s was answered %v", name, err)
		}
	}
	for index := range guestsMost - 1 {
		invite(t, port, string(rune('A'+index)), time.Time{})
	}
	if err := port.Admit(Guest{ID: "x", User: "x", Password: "x"}); !errors.Is(err, ErrGuestsFull) {
		t.Errorf("one invitation too many was answered %v", err)
	}
	port.Close()
	if err := port.Admit(Guest{ID: "x", User: "x", Password: "x"}); !errors.Is(err, ErrPortClosed) {
		t.Errorf("a closed port answered %v", err)
	}
}

// lifetimeOf is the context a flow of the guest is dialled with.
func lifetimeOf(t *testing.T, port *Port, invited Guest) context.Context {
	t.Helper()
	if err := port.Admit(invited); err != nil {
		t.Fatalf("the guest was not let in: %v", err)
	}
	return port.guestBy(invited.User, invited.Password).ctx
}

func TestWhereAGuestMayGo(t *testing.T) {
	port := portOn(t, (&recordingDial{}).dial)
	port.Own = []netip.Addr{netip.MustParseAddr("10.8.1.3")}
	port.OnLink = func(address netip.Addr) bool { return address == netip.MustParseAddr("2001:db8::7") }
	closed := lifetimeOf(t, port, Guest{ID: "closed", User: "closed", Password: "x"})
	open := lifetimeOf(t, port, Guest{ID: "open", User: "open", Password: "x", Local: true})

	for _, c := range []struct {
		address           string
		closed, open, own bool
	}{
		{"203.0.113.7", true, true, true},
		{"2001:db8::1", true, true, true},
		{"64:ff9b::203.0.113.7", true, true, true},
		{"10.0.0.5", false, true, true},
		{"172.16.0.5", false, true, true},
		{"192.168.254.5", false, true, true},
		{"169.254.1.1", false, true, true},
		{"100.64.0.1", false, true, true},
		{"fd00::1", false, true, true},
		{"fe80::1%1", false, true, true},
		{"fec0::1", false, true, true},
		{"::ffff:10.0.0.5", false, true, true},
		{"64:ff9b::10.0.0.5", false, true, true},
		{"2002:a00:5::1", false, true, true},
		{"2001:db8::7", false, true, true},
		{"127.0.0.1", false, false, true},
		{"127.8.0.1", false, false, true},
		{"::1", false, false, true},
		{"::ffff:127.0.0.1", false, false, true},
		{"64:ff9b::127.0.0.1", false, false, true},
		{"0.0.0.0", false, false, true},
		{"0.1.2.3", false, false, true},
		{"::", false, false, true},
		{"224.0.0.251", false, false, true},
		{"255.255.255.255", false, false, true},
		{"10.8.1.3", false, false, true},
	} {
		address := netip.MustParseAddr(c.address)
		for flow, want := range map[context.Context]bool{closed: c.closed, open: c.open, port.Lifetime(): c.own} {
			if got := Allows(flow, address, false); got != want {
				t.Errorf("%s: allowed %t, want %t (guest: %t, open: %t)", c.address, got, want, FromGuest(flow), flow == open)
			}
		}
		if Allows(open, address, true) != c.closed {
			t.Errorf("%s inside the tunnel is not judged as with the local network closed", c.address)
		}
	}
}

func TestTheAddressesOfThisMachineAreItsOwn(t *testing.T) {
	addresses, err := net.InterfaceAddrs()
	if err != nil {
		t.Fatal(err)
	}
	for _, held := range addresses {
		network, ok := held.(*net.IPNet)
		if !ok || network.IP.IsLinkLocalUnicast() {
			continue
		}
		address, _ := netip.AddrFromSlice(network.IP)
		if address = address.Unmap(); !ownAddress(address) {
			t.Errorf("an address of this machine (IPv4: %t) is not seen as its own", address.Is4())
		}
	}
	if ownAddress(netip.MustParseAddr("203.0.113.7")) {
		t.Error("a documentation address is seen as this machine's")
	}
}
