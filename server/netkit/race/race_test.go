package race

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"os"
	"slices"
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

var (
	dead  = netip.MustParseAddr("198.51.100.7")
	alive = netip.MustParseAddr("198.51.100.8")
)

// dialler connects to [alive] alone. [dead] hangs until cancelled or refuses
// at once.
type dialler struct {
	refuses bool

	mutex  sync.Mutex
	dialed []netip.Addr
}

func (d *dialler) dial(ctx context.Context, address netip.Addr) (net.Conn, error) {
	d.mutex.Lock()
	d.dialed = append(d.dialed, address)
	d.mutex.Unlock()
	if address == alive {
		near, far := net.Pipe()
		_ = far.Close()
		return near, nil
	}
	if d.refuses {
		return nil, errors.New("refused")
	}
	<-ctx.Done()
	return nil, ctx.Err()
}

func (d *dialler) seen() []netip.Addr {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	return slices.Clone(d.dialed)
}

// A bubble ends only with its goroutines, so an attempt left behind fails the test too.
func TestASilentFirstAddressGivesWayAfterTheDelay(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		dialler := &dialler{}
		start := time.Now()

		connection, err := Dial(context.Background(), []netip.Addr{dead, alive}, dialler.dial)

		if err != nil {
			t.Fatalf("the second address was not reached: %v", err)
		}
		_ = connection.Close()
		if waited := time.Since(start); waited != AttemptDelay {
			t.Errorf("connected after %v, want the attempt delay", waited)
		}
		if dialled := dialler.seen(); !slices.Equal(dialled, []netip.Addr{dead, alive}) {
			t.Errorf("dialled %v, want both in order", dialled)
		}
	})
}

func TestARefusingFirstAddressHandsOverAtOnce(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		dialler := &dialler{refuses: true}
		start := time.Now()

		connection, err := Dial(context.Background(), []netip.Addr{dead, alive}, dialler.dial)

		if err != nil {
			t.Fatalf("the second address was not reached: %v", err)
		}
		_ = connection.Close()
		if waited := time.Since(start); waited != 0 {
			t.Errorf("connected after %v, want no wait for a refusal", waited)
		}
		if dialled := dialler.seen(); !slices.Equal(dialled, []netip.Addr{dead, alive}) {
			t.Errorf("dialled %v, want both in order", dialled)
		}
	})
}

func TestNothingConnectingIsEveryFailureTogether(t *testing.T) {
	dialler := &dialler{refuses: true}

	if _, err := Dial(context.Background(), []netip.Addr{dead, dead}, dialler.dial); err == nil {
		t.Fatal("a dial with nothing to connect to connected")
	}
}

func TestTheOtherFamilyIsTriedSecond(t *testing.T) {
	silent := []netip.Addr{
		netip.MustParseAddr("2001:db8::1"),
		netip.MustParseAddr("2001:db8::2"),
		netip.MustParseAddr("2001:db8::3"),
	}
	synctest.Test(t, func(t *testing.T) {
		dialler := &dialler{}
		start := time.Now()

		connection, err := Dial(context.Background(), append(slices.Clone(silent), alive), dialler.dial)

		if err != nil {
			t.Fatalf("the other family was not reached: %v", err)
		}
		_ = connection.Close()
		if waited := time.Since(start); waited != AttemptDelay {
			t.Errorf("connected after %v, want one attempt delay", waited)
		}
		if dialled := dialler.seen(); !slices.Equal(dialled, []netip.Addr{silent[0], alive}) {
			t.Errorf("dialled %v, want the first and then the other family", dialled)
		}
	})
}

// The cases the probes of XRay's addresses on Android are held to as well.
const familyOrderCasesPath = "../../../android/xray/src/test/resources/family_order_cases.json"

func TestTheFamiliesAlternateEachInItsOwnOrder(t *testing.T) {
	content, err := os.ReadFile(familyOrderCasesPath)
	if err != nil {
		t.Fatalf("no cases: %v", err)
	}
	var parsed struct {
		Cases []struct {
			Given []netip.Addr `json:"given"`
			Want  []netip.Addr `json:"want"`
		} `json:"cases"`
	}
	if err = json.Unmarshal(content, &parsed); err != nil {
		t.Fatalf("unreadable cases: %v", err)
	}
	if len(parsed.Cases) == 0 {
		t.Fatal("no cases in the file")
	}
	for _, check := range parsed.Cases {
		if got := Interleaved(check.Given); !slices.Equal(got, check.Want) {
			t.Errorf("Interleaved(%v) = %v, want %v", check.Given, got, check.Want)
		}
	}
}
