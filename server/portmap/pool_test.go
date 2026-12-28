package portmap

import (
	"slices"
	"testing"
)

func TestThePoolTakesPortsAndRangesInAnyOrder(t *testing.T) {
	pool, err := ParsePool(" 25565, 20000-20002 ,8443")
	if err != nil {
		t.Fatal(err)
	}
	want := []Range{{8443, 8443}, {20000, 20002}, {25565, 25565}}
	if !slices.Equal(pool.Ranges(), want) {
		t.Fatalf("ranges = %v", pool.Ranges())
	}
	if got := slices.Collect(pool.Ports()); !slices.Equal(got, []uint16{8443, 20000, 20001, 20002, 25565}) {
		t.Fatalf("ports = %v", got)
	}
	for port, inside := range map[uint16]bool{8443: true, 20001: true, 20003: false, 1: false} {
		if pool.Contains(port) != inside {
			t.Errorf("Contains(%d) = %v", port, !inside)
		}
	}
}

func TestThePoolRefusesBadInput(t *testing.T) {
	for _, spec := range []string{
		"", "0", "65536", "20000-", "-5", "20-10", "a", "1,,2", "20000-20010,20005", "100-200,200-300", "1-2-3",
	} {
		if _, err := ParsePool(spec); err == nil {
			t.Errorf("ParsePool(%q) took it", spec)
		}
	}
	if _, err := ParsePool("1-65535"); err != nil {
		t.Fatalf("the whole range was refused: %v", err)
	}
}

func TestThePoolWalksUpToTheLastPort(t *testing.T) {
	pool, err := ParsePool("65534-65535")
	if err != nil {
		t.Fatal(err)
	}
	if got := slices.Collect(pool.Ports()); !slices.Equal(got, []uint16{65534, 65535}) {
		t.Fatalf("ports = %v", got)
	}
}
