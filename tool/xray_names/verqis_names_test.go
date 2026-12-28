// Copied into proxy/vless/outbound by tool/xray_sources.dart.
package outbound

import (
	"context"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/common/buf"
	"github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/pipe"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/proxy/vless/multiplex"
)

// The core's logger starts a goroutine synctest would wait for.
type verqisQuiet struct{}

func (verqisQuiet) Handle(log.Message) {}

func init() { log.RegisterHandler(verqisQuiet{}) }

var verqisResolver = net.UDPDestination(net.ParseAddress("192.0.2.53"), 53)

// verqisServer answers names over connections it counts, or refuses or ignores them.
type verqisServer struct {
	opened  atomic.Int32
	refuses atomic.Bool
	silent  atomic.Bool
}

func (s *verqisServer) open(ctx context.Context) (context.Context, *buf.Link, error) {
	s.opened.Add(1)
	fromClient, toServer := pipe.New(pipe.WithoutSizeLimit())
	fromServer, toClient := pipe.New(pipe.WithoutSizeLimit())
	if s.refuses.Load() {
		common.Must(toClient.Close())
	} else {
		multiplex.NewServerWorker(ctx, s.answer, &buf.Link{Reader: fromClient, Writer: toClient})
	}
	return ctx, &buf.Link{Reader: fromServer, Writer: toServer}, nil
}

func (s *verqisServer) answer(_ context.Context, _ net.Destination, link *buf.Link) error {
	go func() {
		for {
			asked, err := link.Reader.ReadMultiBuffer()
			if err != nil {
				return
			}
			if s.silent.Load() {
				buf.ReleaseMulti(asked)
				continue
			}
			for _, question := range asked {
				question.SetByte(2, question.Byte(2)|0x80)
			}
			if err := link.Writer.WriteMultiBuffer(asked); err != nil {
				return
			}
		}
	}()
	return nil
}

func verqisTo(t *testing.T, target net.Destination) context.Context {
	return session.ContextWithOutbounds(t.Context(), []*session.Outbound{{Target: target}})
}

// verqisAsk asks one name over the shared connection, its program waiting for [patience], and
// answers whether the name came back.
func verqisAsk(t *testing.T, names *namesMux, patience time.Duration) bool {
	t.Helper()
	ctx, giveUp := context.WithCancel(verqisTo(t, verqisResolver))
	defer giveUp()
	if !names.takes(ctx) {
		t.Fatal("a name was not taken over the shared connection")
	}
	questions, program := pipe.New(pipe.WithoutSizeLimit())
	answers, reply := pipe.New(pipe.WithoutSizeLimit())
	question := buf.New()
	common.Must2(question.Write([]byte{0, 7, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 'a', 0, 0, 1, 0, 1}))
	common.Must(program.WriteMultiBuffer(buf.MultiBuffer{question}))
	go func() { _ = names.dispatch(ctx, &buf.Link{Reader: questions, Writer: reply}) }()
	answer, err := answers.ReadMultiBufferTimeout(patience)
	buf.ReleaseMulti(answer)
	giveUp()
	common.Must(common.Interrupt(questions))
	time.Sleep(time.Second)
	return err == nil
}

func verqisProven(t *testing.T, server *verqisServer) *namesMux {
	t.Helper()
	names := newNamesMux(t.Context(), "raw", server.open)
	if names.takes(verqisTo(t, verqisResolver)) {
		t.Fatal("the first name was risked on a connection nothing had come back over")
	}
	synctest.Wait()
	return names
}

func TestVerqisNamesShareAConnectionOnceAnAnswerCameBackOverIt(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		server := &verqisServer{}
		names := verqisProven(t, server)

		for range 20 {
			if !verqisAsk(t, names, time.Second) {
				t.Fatal("a name got no answer")
			}
		}
		if opened := server.opened.Load(); opened != 1 {
			t.Errorf("twenty names opened %d connections, want one", opened)
		}
	})
}

func TestVerqisAServerThatRefusesIsTriedRarerAndRarer(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		server := &verqisServer{}
		server.refuses.Store(true)
		names := verqisProven(t, server)

		tried := func(after time.Duration, want int32) {
			t.Helper()
			time.Sleep(after)
			if names.takes(verqisTo(t, verqisResolver)) {
				t.Fatal("a name went over a connection the server refuses")
			}
			synctest.Wait()
			if opened := server.opened.Load(); opened != want {
				t.Fatalf("tried %d times, want %d", opened, want)
			}
		}
		tried(59*time.Second, 1)
		tried(2*time.Second, 2)
		tried(3*time.Minute, 2)
		tried(61*time.Second, 3)
	})
}

func TestVerqisSilenceGivesNamesTheirOwnConnectionsBack(t *testing.T) {
	for about, patience := range map[string]time.Duration{
		"programs that wait it out":  8 * time.Second,
		"programs that give up soon": 2 * time.Second,
	} {
		t.Run(about, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				server := &verqisServer{}
				names := verqisProven(t, server)
				server.silent.Store(true)

				for range namesMisses {
					if verqisAsk(t, names, patience) {
						t.Fatal("a silent server answered")
					}
				}
				if names.takes(verqisTo(t, verqisResolver)) {
					t.Error("names still go where none is answered")
				}
			})
		})
	}
}

func TestVerqisAnAnswerForgivesTheMissesBeforeIt(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		server := &verqisServer{}
		names := verqisProven(t, server)

		for range 3 {
			server.silent.Store(true)
			for range namesMisses - 1 {
				verqisAsk(t, names, 2*time.Second)
			}
			server.silent.Store(false)
			if !verqisAsk(t, names, time.Second) {
				t.Fatal("a name got no answer")
			}
		}
		if !names.takes(verqisTo(t, verqisResolver)) {
			t.Error("scattered misses took names off the shared connection")
		}
	})
}

func TestVerqisOnlyNamesAskedOverUDPAreShared(t *testing.T) {
	server := &verqisServer{}
	names := newNamesMux(t.Context(), "raw", server.open)
	resolver := verqisResolver.Address
	for _, target := range []net.Destination{
		net.TCPDestination(resolver, 53), net.UDPDestination(resolver, 443), net.UDPDestination(resolver, 3478),
	} {
		if names.takes(verqisTo(t, target)) || names.trying {
			t.Errorf("%v was taken for a name", target)
		}
	}
	for _, network := range []string{"xhttp", "grpc", "xdrive", "hysteria"} {
		if newNamesMux(t.Context(), network, server.open).takes(verqisTo(t, verqisResolver)) || server.opened.Load() != 0 {
			t.Errorf("%s shares its connections already and was given another", network)
		}
	}
}

func TestVerqisASocketDoneWithItsNameIsLetGo(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		names := verqisProven(t, &verqisServer{})
		questions, _ := pipe.New(pipe.WithoutSizeLimit())
		_, reply := pipe.New(pipe.WithoutSizeLimit())
		ctx := verqisTo(t, verqisResolver)
		if !names.takes(ctx) {
			t.Fatal("a name was not taken over the shared connection")
		}

		began := time.Now()
		_ = names.dispatch(ctx, &buf.Link{Reader: questions, Writer: reply})
		if held := time.Since(began); held > 2*namesIdle {
			t.Errorf("an idle socket was held for %v", held)
		}
		common.Interrupt(questions)
	})
}
