package portmap

import (
	"errors"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestTheLimitCountsDistinctPortNumbers(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 2\n")
	table := f.open()
	for _, step := range []struct {
		protocols []Protocol
		port      uint16
		err       error
		used      int
	}{
		{both, 20000, nil, 1},
		{tcpOnly, 20001, nil, 2},
		{udpOnly, 20001, nil, 2},
		{tcpOnly, 20002, ErrLimit, 2},
		{udpOnly, 0, ErrLimit, 2},
		{tcpOnly, 20000, nil, 2},
	} {
		_, _, err := table.Request(phone, request(step.protocols, step.port))
		if !errors.Is(err, step.err) {
			t.Fatalf("%v %d: err = %v, want %v", step.protocols, step.port, err, step.err)
		}
		if used := table.Status(phone).Used; used != step.used {
			t.Fatalf("%v %d: used = %d, want %d", step.protocols, step.port, used, step.used)
		}
	}
	if f.runner.ruleCount() != 8 {
		t.Fatalf("%d rules for four leases", f.runner.ruleCount())
	}
}

func TestARequestIsRefusedForEachReason(t *testing.T) {
	f := newFixture(t, "20000-20001", "10.8.1.5 0\n10.8.1.6 0\n")
	table := f.open()
	if _, _, err := table.Request(laptop, request(tcpOnly, 20000)); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name      string
		address   netip.Addr
		protocols []Protocol
		port      uint16
		want      error
	}{
		{"not in the policy", tablet, tcpOnly, 20001, ErrForbidden},
		{"outside the pool", phone, tcpOnly, 30000, ErrOutsidePool},
		{"held by another device", phone, tcpOnly, 20000, ErrTaken},
		{"held by another device on one protocol", phone, both, 20000, ErrTaken},
	} {
		if _, _, err := table.Request(tc.address, request(tc.protocols, tc.port)); !errors.Is(err, tc.want) {
			t.Errorf("%s: err = %v, want %v", tc.name, err, tc.want)
		}
	}
	leases, created, err := table.Request(phone, request(both, 0))
	if err != nil || !created || !slices.Equal(ports(leases), []string{"10.8.1.5 tcp 20001>20001", "10.8.1.5 udp 20001>20001"}) {
		t.Fatalf("any port gave %v, %v, %v", ports(leases), created, err)
	}
	if _, _, err := table.Request(phone, request(tcpOnly, 0)); !errors.Is(err, ErrExhausted) {
		t.Fatalf("a full pool gave %v", err)
	}
}

func TestAnyPortForBothProtocolsIsFreeInBoth(t *testing.T) {
	f := newFixture(t, "20000-20002", "10.8.1.5 0\n10.8.1.6 0\n")
	table := f.open()
	if _, _, err := table.Request(laptop, request(udpOnly, 20000)); err != nil {
		t.Fatal(err)
	}
	leases, _, err := table.Request(phone, request(both, 0))
	if err != nil || leases[0].External != 20001 {
		t.Fatalf("both took %v, %v", ports(leases), err)
	}
}

func TestARepeatedRequestRenewsTheSameLease(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 1\n")
	table := f.open()
	if _, created, err := table.Request(phone, Request{Protocols: tcpOnly, Port: 20003, Lifetime: time.Minute}); err != nil || !created {
		t.Fatalf("created = %v, %v", created, err)
	}
	f.advance(30 * time.Second)
	leases, created, err := table.Request(phone, Request{Protocols: both, Port: 20003, Name: "game"})
	if err != nil || !created {
		t.Fatalf("adding udp to a held number: created = %v, %v", created, err)
	}
	for _, lease := range leases {
		if lease.Name != "game" || lease.Expires != nil {
			t.Fatalf("not renewed: %+v", lease)
		}
	}
	commands := len(f.runner.commands)
	leases, created, err = table.Request(phone, Request{Protocols: both, Port: 20003, Name: "game", Lifetime: time.Hour})
	if err != nil || created || len(leases) != 2 || *leases[0].Expires != f.now.Add(time.Hour) {
		t.Fatalf("renew = %v, %v, %v", ports(leases), created, err)
	}
	if len(f.runner.commands) != commands {
		t.Fatalf("a renewal touched the firewall: %q", f.runner.commands[commands:])
	}
}

func TestAFailedRuleLeavesNoHalfOfARequest(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	f.runner.fail = func(command string) bool {
		return strings.Contains(command, "-p udp") && strings.Contains(command, "-A")
	}
	if _, _, err := table.Request(phone, request(both, 20000)); err == nil {
		t.Fatal("the failure went unnoticed")
	}
	if len(table.List()) != 0 || f.runner.ruleCount() != 0 {
		t.Fatalf("leases %v, rules %v", table.List(), f.runner.chains)
	}
}

func TestALoweredLimitTakesTheNewestNumbersFirst(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	for _, step := range []struct {
		protocols []Protocol
		port      uint16
	}{{both, 20005}, {tcpOnly, 20001}, {tcpOnly, 20009}, {udpOnly, 20005}} {
		if _, _, err := table.Request(phone, request(step.protocols, step.port)); err != nil {
			t.Fatal(err)
		}
		f.advance(time.Minute)
	}
	f.writePolicy("10.8.1.5 1\n")
	got := ports(table.List())
	want := []string{"10.8.1.5 tcp 20005>20005", "10.8.1.5 udp 20005>20005"}
	if !slices.Equal(got, want) {
		t.Fatalf("left %v", got)
	}
	if f.runner.ruleCount() != 4 {
		t.Fatalf("%d rules for two leases", f.runner.ruleCount())
	}
	if !slices.Equal(f.runner.forgotten, []string{"tcp 20009 10.8.1.5", "tcp 20001 10.8.1.5"}) {
		t.Fatalf("forgotten = %v", f.runner.forgotten)
	}
}

func TestAnAddressLeavingThePolicyLosesItsLeases(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n10.8.1.6 0\n")
	table := f.open()
	for _, address := range []netip.Addr{phone, laptop} {
		if _, _, err := table.Request(address, request(tcpOnly, 0)); err != nil {
			t.Fatal(err)
		}
	}
	f.writePolicy("10.8.1.5 0\n")
	if got := ports(table.List()); !slices.Equal(got, []string{"10.8.1.5 tcp 20000>20000"}) {
		t.Fatalf("left %v", got)
	}
	if status := table.Status(laptop); status.Allowed || status.Used != 0 {
		t.Fatalf("laptop = %+v", status)
	}
	if err := os.Remove(f.policy); err != nil {
		t.Fatal(err)
	}
	table.Tick()
	if len(table.List()) != 0 || f.runner.ruleCount() != 0 {
		t.Fatalf("a missing policy left %v", table.List())
	}
}

func TestTheTickRemovesExpiredLeases(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	if _, _, err := table.Request(phone, Request{Protocols: tcpOnly, Port: 20000, Lifetime: time.Minute}); err != nil {
		t.Fatal(err)
	}
	if _, _, err := table.Request(phone, request(tcpOnly, 20001)); err != nil {
		t.Fatal(err)
	}
	f.advance(59 * time.Second)
	table.Tick()
	if len(table.List()) != 2 {
		t.Fatal("a lease expired early")
	}
	f.advance(time.Second)
	table.Tick()
	if got := ports(table.List()); !slices.Equal(got, []string{"10.8.1.5 tcp 20001>20001"}) {
		t.Fatalf("left %v", got)
	}
	saved, err := loadState(f.state)
	if err != nil || len(saved) != 1 {
		t.Fatalf("saved %v, %v", saved, err)
	}
}

func TestStartingOverRemovesTaggedRulesAndLaysTheSavedLeases(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n10.8.1.6 0\n")
	created := start.Add(-time.Hour)
	later := start.Add(time.Hour)
	earlier := start.Add(-time.Minute)
	kept := Lease{Address: phone, Protocol: TCP, External: 20000, Internal: 20000, Origin: OriginApp, Created: created}
	renewing := Lease{Address: laptop, Protocol: UDP, External: 20001, Internal: 4500, Origin: OriginNATPMP,
		Created: created, Expires: &later}
	saved := []Lease{
		kept,
		renewing,
		{Address: phone, Protocol: TCP, External: 20002, Internal: 20002, Created: created, Expires: &earlier},
		{Address: phone, Protocol: TCP, External: 30000, Internal: 30000, Created: created},
		{Address: tablet, Protocol: TCP, External: 20003, Internal: 20003, Created: created},
		{Address: netip.MustParseAddr("10.9.0.5"), Protocol: TCP, External: 20004, Internal: 20004, Created: created},
		{Address: laptop, Protocol: TCP, External: 20000, Internal: 20000, Created: created},
	}
	if err := saveState(f.state, saved); err != nil {
		t.Fatal(err)
	}
	f.runner.chains["nat PREROUTING"] = [][]string{
		{"-p", "tcp", "--dport", "20005", "-m", "comment", "--comment", testTag + "10.8.1.9:tcp:20005", "-j", "DNAT",
			"--to-destination", "10.8.1.9:20005"},
		{"-p", "tcp", "--dport", "443", "-j", "DNAT", "--to-destination", "172.29.172.2:443"},
	}

	table := f.open()
	if got := table.List(); !reflect.DeepEqual(got, []Lease{kept, renewing}) {
		t.Fatalf("leases = %v", ports(got))
	}
	nat := f.runner.laid("nat", "PREROUTING")
	if len(nat) != 3 || !strings.HasPrefix(nat[0], "-p tcp -m tcp --dport 443") {
		t.Fatalf("nat PREROUTING = %q", nat)
	}
	if len(f.runner.laid("filter", "FORWARD")) != 2 {
		t.Fatalf("FORWARD = %q", f.runner.laid("filter", "FORWARD"))
	}
	again, err := loadState(f.state)
	if err != nil || !reflect.DeepEqual(again, []Lease{kept, renewing}) {
		t.Fatalf("saved again %v, %v", ports(again), err)
	}
}

func TestStartingOverTrimsTheSavedLeasesToThePolicy(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 1\n")
	older := Lease{Address: phone, Protocol: TCP, External: 20000, Internal: 20000, Created: start.Add(-time.Hour)}
	newer := Lease{Address: phone, Protocol: TCP, External: 20001, Internal: 20001, Created: start.Add(-time.Minute)}
	if err := saveState(f.state, []Lease{newer, older}); err != nil {
		t.Fatal(err)
	}
	table := f.open()
	if got := table.List(); !reflect.DeepEqual(got, []Lease{older}) {
		t.Fatalf("leases = %v", ports(got))
	}
	if f.runner.ruleCount() != 2 {
		t.Fatalf("%d rules for one lease", f.runner.ruleCount())
	}
}

func TestTheStateSurvivesARoundTrip(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	if _, _, err := table.Request(phone, Request{Protocols: both, Port: 20004, Name: "Сервер «игры»", Lifetime: time.Hour}); err != nil {
		t.Fatal(err)
	}
	if _, err := table.Map(phone, UDP, 51413, 0, time.Hour); err != nil {
		t.Fatal(err)
	}
	saved, err := loadState(f.state)
	if err != nil || !reflect.DeepEqual(saved, table.List()) {
		t.Fatalf("saved %v, %v; listed %v", saved, err, table.List())
	}
	if matches, _ := filepath.Glob(filepath.Join(filepath.Dir(f.state), ".leases-*")); len(matches) != 0 {
		t.Fatalf("temporary files stayed: %v", matches)
	}
}

func TestDropRemovesALeaseWhoeverHoldsIt(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n")
	table := f.open()
	if _, _, err := table.Request(phone, request(both, 20002)); err != nil {
		t.Fatal(err)
	}
	if err := table.Drop(TCP, 20002); err != nil {
		t.Fatal(err)
	}
	if err := table.Drop(TCP, 20002); !errors.Is(err, ErrNotFound) {
		t.Fatalf("dropping twice gave %v", err)
	}
	if got := ports(table.List()); !slices.Equal(got, []string{"10.8.1.5 udp 20002>20002"}) {
		t.Fatalf("left %v", got)
	}
}

func TestReleaseTouchesOnlyTheCallersLeases(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 0\n10.8.1.6 0\n")
	table := f.open()
	if _, _, err := table.Request(laptop, request(tcpOnly, 20002)); err != nil {
		t.Fatal(err)
	}
	if err := table.Release(phone, both, 20002); !errors.Is(err, ErrNotFound) {
		t.Fatalf("releasing another device's port gave %v", err)
	}
	if err := table.Release(laptop, both, 20002); err != nil {
		t.Fatal(err)
	}
	if len(table.List()) != 0 {
		t.Fatalf("left %v", table.List())
	}
}
