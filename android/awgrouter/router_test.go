package awgrouter

import (
	"os"
	"testing"
	"time"

	"verqis-awg-router/router"
)

// The descriptor belongs to this package once Start is called, as Kotlin detached it.
// A refusal that returned without closing it would blackhole the device until the process dies.
func TestAStartThatRefusesGivesTheDescriptorBack(t *testing.T) {
	cases := map[string]func(*Router, int32) error{
		"a policy that does not parse": func(r *Router, descriptor int32) error {
			return r.Start(descriptor, 1280, "10.0.0.2/32", "", "{", "", "", 0)
		},
		"an address that does not parse": func(r *Router, descriptor int32) error {
			return r.Start(descriptor, 1280, "not an address", "", "{}", "", "", 0)
		},
		"a resolver upstream that does not parse": func(r *Router, descriptor int32) error {
			return r.Start(descriptor, 1280, "10.0.0.2/32", "", "{}", "10.0.0.2", "nowhere", 0)
		},
		"no MTU at all": func(r *Router, descriptor int32) error {
			return r.Start(descriptor, 0, "10.0.0.2/32", "", "{}", "", "", 0)
		},
		"a session with no tunnel handed a rule that points into one": func(
			r *Router, descriptor int32,
		) error {
			return r.StartDirect(descriptor, 1280, `{"default": "tunnel"}`, "", "")
		},
		"a session with no tunnel handed a policy that does not parse": func(
			r *Router, descriptor int32,
		) error {
			return r.StartDirect(descriptor, 1280, "{", "", "")
		},
	}

	for name, start := range cases {
		t.Run(name, func(t *testing.T) {
			reader, descriptor, closeWriter := rawPipe(t)
			defer reader.Close()

			if err := start(NewRouter(nil, nil, nil), descriptor); err == nil {
				closeWriter()
				t.Fatal("the start was expected to refuse")
			}
			// Never written to again: a closed handle may already name something else.
			if !writerClosed(reader) {
				closeWriter()
				t.Error("the descriptor was left open")
			}
		})
	}
}

// writerClosed answers whether the only write end of [reader]'s pipe is gone.
func writerClosed(reader *os.File) bool {
	ended := make(chan struct{})
	go func() {
		_, _ = reader.Read(make([]byte, 1))
		close(ended)
	}()
	select {
	case <-ended:
		return true
	case <-time.After(2 * time.Second):
		return false
	}
}

func TestAFlowForgetsItselfWhileTheSessionIsTornDown(t *testing.T) {
	r := NewRouter(nil, nil, nil)
	r.mutex.Lock()
	defer r.mutex.Unlock()

	done := make(chan struct{})
	go func() {
		r.RegisterSlow(router.Flow{})
		r.ForgetSlow(router.Flow{})
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the flow registry waited for the lock the teardown holds")
	}
}

// IPv6 is never reported deliverable past the tunnel: redialling it on the protected socket
// defeated block and hung dual-stack applications on a mobile link with an IPv6 address and no route.
func TestTheBypassProbeNeverCarriesIPv6(t *testing.T) {
	v4, v6 := bypassProbe(func(string) bool { return true })()
	if !v4 {
		t.Error("IPv4 reachability was dropped along with IPv6")
	}
	if v6 {
		t.Error("IPv6 was reported reachable past the tunnel")
	}

	// Only the IPv4 half is probed.
	asked := make([]string, 0, 2)
	bypassProbe(func(network string) bool {
		asked = append(asked, network)
		return false
	})()
	if len(asked) != 1 || asked[0] != "udp4" {
		t.Errorf("the probe asked %v, want one udp4 call", asked)
	}
}

// These are asked from the main thread while a stop holds the mutex, so they must answer without it.
func TestTheMainThreadQuestionsDoNotWaitForAStop(t *testing.T) {
	var r Router
	r.mutex.Lock()
	defer r.mutex.Unlock()

	answered := make(chan struct{})
	go func() {
		r.Channels()
		r.ProxyClients()
		close(answered)
	}()
	select {
	case <-answered:
	case <-time.After(time.Second):
		t.Fatal("a question waited for the mutex a stop holds")
	}
}
