package awgrouter

import (
	"net"
	"strings"
	"testing"
)

const bypassEverything = `{"default":"bypass"}`

func TestAListenerSomebodyElseHoldsIsToldApartFromOtherFailures(t *testing.T) {
	held, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer held.Close()
	subject := NewRouter(nil, nil, nil)

	err = subject.StartProxy(held.Addr().String(), "user", "password", 0, "", "", bypassEverything, "")

	if err == nil {
		subject.Stop()
		t.Fatal("the port somebody else holds was opened")
	}
	if !subject.ProxyPortRefused() {
		t.Fatalf("a busy port read as another failure: %v", err)
	}
}

func TestAFailureBeforeTheListenerIsNotABusyPort(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	err := subject.StartProxy("127.0.0.1:1", "user", "password", 0, "", "", "not a policy", "")

	if err == nil {
		subject.Stop()
		t.Fatal("an unreadable policy raised a session")
	}
	if subject.ProxyPortRefused() {
		t.Fatal("an unreadable policy read as a busy port")
	}
}

func TestAPortWithNoPasswordIsNotABusyPort(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	err := subject.StartProxy("127.0.0.1:0", "user", "", 0, "", "", bypassEverything, "")

	if err == nil {
		subject.Stop()
		t.Fatal("a port with no password was opened")
	}
	if subject.ProxyPortRefused() {
		t.Fatal("a missing password read as a busy port")
	}
}

func TestAPortWithNoTunnelRefusesAPolicyThatNeedsOne(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	err := subject.StartProxy("127.0.0.1:0", "user", "password", 0, "", "", `{"default":"tunnel"}`, "")

	if err == nil {
		subject.Stop()
		t.Fatal("traffic of a tunnel that is not there was taken onto the port")
	}
	if subject.ProxyPortRefused() {
		t.Fatal("a policy without its tunnel read as a busy port")
	}
}

func TestAPortWithNoTunnelLearnsBypassNames(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	if err := subject.StartProxy("127.0.0.1:0", "user", "password", 0, "", "",
		`{"default":"bypass","auto":{"names":[{"name":"learned.example"}]}}`, ""); err != nil {
		t.Fatalf("a port with no tunnel needs no MTU: %v", err)
	}
	defer subject.Stop()

	if names := subject.classifier.AutoNames(); !strings.Contains(names, "learned.example") {
		t.Errorf("the session holds %q, want the learned name", names)
	}
}

func TestASessionWithATunnelLearnsNoBypassNames(t *testing.T) {
	const policy = `{"default":"tunnel","auto":{"names":[{"name":"learned.example"}]}}`
	rules, _, err := readPolicy(policy, "10.0.0.2/32", true)
	if err != nil {
		t.Fatal(err)
	}
	subject := NewRouter(nil, nil, nil)

	subject.classifyBy(policy, rules, nil, true)

	if names := subject.classifier.AutoNames(); strings.Contains(names, "learned.example") {
		t.Errorf("the session holds %q", names)
	}
}
