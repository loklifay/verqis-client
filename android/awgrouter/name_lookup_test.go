package awgrouter

import (
	"encoding/json"
	"testing"

	"verqis.local/netkit/resolverprobe"
)

func TestANameIsNotLookedUpWithoutASession(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	if answer, err := subject.LookupInTunnel("example.org", "172.29.172.254", 100); err == nil {
		t.Errorf("a router with no tunnel answered %q instead of saying it cannot ask", answer)
	}
}

// An unprotected socket past the tunnel would loop straight back into it.
func TestNoLookupPastTheTunnelWithoutAProtector(t *testing.T) {
	if _, err := LookupPastTunnel("example.org", "192.0.2.53", 100, nil); err == nil {
		t.Error("a lookup past the tunnel went ahead without a protector")
	}
}

type allowAll struct{}

func (allowAll) Protect(int32) bool { return true }

func TestANetworkWithoutAResolverAsksNobody(t *testing.T) {
	answer, err := LookupPastTunnel("example.org", "", 100, allowAll{})
	if err != nil {
		t.Fatal(err)
	}
	var side resolverprobe.Side
	if err := json.Unmarshal([]byte(answer), &side); err != nil {
		t.Fatal(err)
	}
	if side.Status != resolverprobe.StatusNone {
		t.Errorf("no resolver read as %+v", side)
	}
}

func TestAnUnreadableResolverIsNotLookedUp(t *testing.T) {
	if _, err := LookupPastTunnel("example.org", "not-an-address", 100, allowAll{}); err == nil {
		t.Error("an unreadable resolver address was accepted")
	}
}
