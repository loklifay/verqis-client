// Copied into app/dns by tool/xray_sources.dart.
package dns

import (
	"context"
	"errors"
	"slices"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"github.com/xtls/xray-core/app/dns/failover"
	dns "github.com/xtls/xray-core/app/dns/types"
	"github.com/xtls/xray-core/common/net"
	"golang.org/x/net/dns/dnsmessage"
)

const verqisPatience = 4 * time.Second

// verqisServer gives one answer, or none until it is given up on.
type verqisServer struct {
	name   string
	ips    []net.IP
	err    error
	silent bool
	asked  *verqisAsked
}

type verqisAsked struct {
	mutex sync.Mutex
	names []string
}

func (a *verqisAsked) take() []string {
	a.mutex.Lock()
	defer a.mutex.Unlock()
	names := a.names
	a.names = nil
	return names
}

func (s *verqisServer) Name() string         { return s.name }
func (s *verqisServer) IsDisableCache() bool { return true }
func (s *verqisServer) QueryIP(ctx context.Context, _ string, _ dns.IPOption) ([]net.IP, uint32, error) {
	s.asked.mutex.Lock()
	s.asked.names = append(s.asked.names, s.name)
	s.asked.mutex.Unlock()
	if s.silent {
		<-ctx.Done()
		return nil, 0, ctx.Err()
	}
	return s.ips, 60, s.err
}

// verqisPair is a session's two resolvers, tagged from [prefix], the second always answering.
func verqisPair(prefix string, first *verqisServer) (*DNS, *verqisAsked) {
	asked := &verqisAsked{}
	first.name, first.asked = "0", asked
	client := func(server *verqisServer) *Client {
		return &Client{
			server:    server,
			tag:       prefix + server.name,
			timeoutMs: verqisPatience,
			ipOption:  &dns.IPOption{IPv4Enable: true, IPv6Enable: true},
		}
	}
	return &DNS{
		ctx: context.Background(),
		clients: []*Client{
			client(first),
			client(&verqisServer{name: "1", ips: []net.IP{{192, 0, 2, 7}}, asked: asked}),
		},
	}, asked
}

func verqisAsk(subject *DNS) error {
	_, _, err := subject.serialQuery(context.Background(), "nas.internal", dns.IPOption{IPv4Enable: true})
	return err
}

func TestVerqisAnAnswerOfASessionResolverIsFinal(t *testing.T) {
	missing := dns.RCodeError(dnsmessage.RCodeNameError)
	refused := dns.RCodeError(dnsmessage.RCodeRefused)
	for name, example := range map[string]struct {
		prefix string
		first  error
		asked  []string
	}{
		"no record":               {sessionServerTag, nil, []string{"0"}},
		"no name":                 {sessionServerTag, missing, []string{"0"}},
		"a refusal":               {sessionServerTag, refused, []string{"0", "1"}},
		"a failure":               {sessionServerTag, errors.New("unreachable"), []string{"0", "1"}},
		"no name in another list": {"home-", missing, []string{"0", "1"}},
	} {
		t.Run(name, func(t *testing.T) {
			subject, asked := verqisPair(example.prefix, &verqisServer{err: example.first})
			err := verqisAsk(subject)
			if got := asked.take(); !slices.Equal(got, example.asked) {
				t.Errorf("asked %v, want %v", got, example.asked)
			}
			if ends := len(example.asked) == 1; ends != (err != nil) {
				t.Errorf("error %v, want one only where the first answer ends it", err)
			}
			if example.first == missing && len(example.asked) == 1 && err != missing {
				t.Errorf("error %v, want the missing name as the resolver said it", err)
			}
		})
	}
}

func TestVerqisASilentSessionResolverIsWaitedForOnce(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		subject, asked := verqisPair(sessionServerTag, &verqisServer{silent: true})

		started := time.Now()
		if err := verqisAsk(subject); err != nil {
			t.Fatal(err)
		}
		if waited := time.Since(started); waited != failover.Stagger {
			t.Errorf("the first name waited %v, want %v", waited, failover.Stagger)
		}
		asked.take()

		started = time.Now()
		if err := verqisAsk(subject); err != nil {
			t.Fatal(err)
		}
		if waited := time.Since(started); waited != 0 {
			t.Errorf("the next name waited %v for a resolver known to be silent", waited)
		}

		time.Sleep(failover.Hold)
		asked.take()
		if err := verqisAsk(subject); err != nil {
			t.Fatal(err)
		}
		if got := asked.take(); !slices.Equal(got, []string{"0", "1"}) {
			t.Errorf("asked %v after a while, want the first one first again", got)
		}
	})
}

func TestVerqisARefusalDoesNotSendTheNextNamesElsewhere(t *testing.T) {
	first := &verqisServer{err: dns.RCodeError(dnsmessage.RCodeRefused)}
	subject, asked := verqisPair(sessionServerTag, first)
	if err := verqisAsk(subject); err != nil {
		t.Fatal(err)
	}
	asked.take()

	first.err, first.ips = nil, []net.IP{{10, 8, 1, 3}}
	if err := verqisAsk(subject); err != nil {
		t.Fatal(err)
	}
	if got := asked.take(); !slices.Equal(got, []string{"0"}) {
		t.Errorf("asked %v, want the resolver that refused another name", got)
	}
}
