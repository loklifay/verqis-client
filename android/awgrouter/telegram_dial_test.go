package awgrouter

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"verqis-awg-router/direct"
)

// scriptedResolver answers each question by the network it was asked over and
// the kind it asked for, and waits for the end of a question it has no answer for.
type scriptedResolver struct {
	answers map[string]func(dnsmessage.Type) []byte

	mutex sync.Mutex
	asked []string
}

func (s *scriptedResolver) Exchange(ctx context.Context, network string, query []byte) []byte {
	s.mutex.Lock()
	s.asked = append(s.asked, network)
	s.mutex.Unlock()
	var parser dnsmessage.Parser
	if _, err := parser.Start(query); err != nil {
		return nil
	}
	question, err := parser.Question()
	if err != nil {
		return nil
	}
	if answer, ok := s.answers[network]; ok {
		if found := answer(question.Type); found != nil {
			return found
		}
	}
	<-ctx.Done()
	return nil
}

// truncatedAnswer is what the session resolver hands an asker over a datagram
// when the answer did not fit one: the bit set and no records.
func truncatedAnswer(t *testing.T) []byte {
	t.Helper()
	answer := answerWith(t, "kws2.web.telegram.org")
	answer[2] |= 0x02
	return answer
}

func TestTheRelayAsksATruncatedAnswerAgainOverAStream(t *testing.T) {
	endpoint := netip.MustParseAddr("149.154.167.99")
	resolver := &scriptedResolver{answers: map[string]func(dnsmessage.Type) []byte{
		"udp": func(dnsmessage.Type) []byte { return truncatedAnswer(t) },
		"tcp": func(kind dnsmessage.Type) []byte {
			if kind != dnsmessage.TypeA {
				return answerWith(t, "kws2.web.telegram.org")
			}
			return answerWith(t, "kws2.web.telegram.org", &dnsmessage.AResource{A: endpoint.As4()})
		},
	}}

	addresses, err := telegramDialer{resolver: resolver}.lookup(context.Background(), "kws2.web.telegram.org")
	if err != nil {
		t.Fatalf("the lookup failed: %v", err)
	}
	if !slices.Equal(addresses, []netip.Addr{endpoint}) {
		t.Errorf("found %v, want %v from the stream", addresses, endpoint)
	}
}

func TestTheRelayDoesNotWaitOutASilentFamily(t *testing.T) {
	endpoint := netip.MustParseAddr("149.154.167.99")
	resolver := &scriptedResolver{answers: map[string]func(dnsmessage.Type) []byte{
		"udp": func(kind dnsmessage.Type) []byte {
			if kind != dnsmessage.TypeA {
				return nil
			}
			return answerWith(t, "kws2.web.telegram.org", &dnsmessage.AResource{A: endpoint.As4()})
		},
	}}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	began := time.Now()

	addresses, err := telegramDialer{resolver: resolver}.lookup(ctx, "kws2.web.telegram.org")

	if err != nil || !slices.Equal(addresses, []netip.Addr{endpoint}) {
		t.Fatalf("found %v, %v; want %v", addresses, err, endpoint)
	}
	if waited := time.Since(began); waited > time.Second {
		t.Errorf("waited %v for the silent family", waited)
	}
}

// countingProtector counts the sockets the dialer opened.
type countingProtector struct{ asked atomic.Int64 }

func (c *countingProtector) Protect(int) bool {
	c.asked.Add(1)
	return true
}

func TestARelayEndpointTheResolverCouldNotFindIsNotDialledByName(t *testing.T) {
	protector := &countingProtector{}
	resolver := &scriptedResolver{answers: map[string]func(dnsmessage.Type) []byte{
		"udp": func(dnsmessage.Type) []byte { return answerWith(t, "kws2.web.telegram.org") },
	}}
	dialer := telegramDialer{dialer: direct.NewDialer(protector), resolver: resolver}

	if connection, err := dialer.Dial(context.Background(), "kws2.web.telegram.org:443"); err == nil {
		_ = connection.Close()
		t.Fatal("a name nothing answered for was dialled")
	}
	if opened := protector.asked.Load(); opened != 0 {
		t.Errorf("%d sockets were opened for a name nothing answered for", opened)
	}
}

func TestAnEndpointWithoutAReadablePortIsNotDialled(t *testing.T) {
	protector := &countingProtector{}
	resolved := func(context.Context, string) ([]netip.Addr, error) {
		t.Error("a name was asked for an endpoint with no port")
		return nil, errNothingAnswered
	}
	dialers := []interface {
		Dial(context.Context, string) (net.Conn, error)
	}{
		telegramDialer{dialer: direct.NewDialer(protector)},
		probeDialer{dialer: direct.NewDialer(protector), resolve: resolved},
	}
	for _, dialer := range dialers {
		for _, endpoint := range []string{"127.0.0.1", "127.0.0.1:65536", "kws2.web.telegram.org:https"} {
			if connection, err := dialer.Dial(context.Background(), endpoint); err == nil {
				_ = connection.Close()
				t.Errorf("%T dialled %q", dialer, endpoint)
			}
		}
	}
	if opened := protector.asked.Load(); opened != 0 {
		t.Errorf("%d sockets were opened", opened)
	}
}

func TestACheckGoesOnToTheNextAddressOfAnEndpoint(t *testing.T) {
	alive := netEchoListener(t)
	dialer := probeDialer{
		dialer: direct.NewDialer(nil),
		resolve: func(_ context.Context, host string) ([]netip.Addr, error) {
			if host != "kws2.web.telegram.org" {
				t.Errorf("asked about %q", host)
			}
			return []netip.Addr{netip.MustParseAddr("127.0.0.2"), alive.Addr()}, nil
		},
	}

	connection, err := dialer.Dial(context.Background(), fmt.Sprintf("kws2.web.telegram.org:%d", alive.Port()))

	if err != nil {
		t.Fatalf("the second address was not tried: %v", err)
	}
	defer connection.Close()
	if got := connection.RemoteAddr().String(); got != alive.String() {
		t.Errorf("connected to %s, want %s", got, alive)
	}
}
