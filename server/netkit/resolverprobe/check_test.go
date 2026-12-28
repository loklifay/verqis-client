package resolverprobe

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"errors"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/doh"
)

// enough lets a stage that answers do so, brief is spent in full by a silent one.
const (
	enough = 10 * time.Second
	brief  = 300 * time.Millisecond
)

// certificate signs [template] by itself, with the pool that trusts it.
func certificate(t *testing.T, template x509.Certificate) (tls.Certificate, *x509.CertPool) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template.SerialNumber = big.NewInt(1)
	template.Subject = pkix.Name{CommonName: "resolver"}
	template.IsCA, template.BasicConstraintsValid = true, true
	if template.NotAfter.IsZero() {
		template.NotAfter = time.Now().Add(time.Hour)
	}
	template.NotBefore = template.NotAfter.Add(-48 * time.Hour)
	signed, err := x509.CreateCertificate(rand.Reader, &template, &template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	leaf, err := x509.ParseCertificate(signed)
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(leaf)
	return tls.Certificate{Certificate: [][]byte{signed}, PrivateKey: key}, roots
}

func ofLoopback(t *testing.T) (tls.Certificate, *x509.CertPool) {
	return certificate(t, x509.Certificate{IPAddresses: []net.IP{net.IPv4(127, 0, 0, 1)}})
}

// secure is a resolver over both encrypted transports. [answer] gets the
// number of the question from one, and gives nil to keep quiet.
type secure struct {
	addresses map[Transport]netip.AddrPort
	accepted  atomic.Int32
}

func serveSecure(t *testing.T, shown tls.Certificate, answer func(number int32, question []byte) []byte) *secure {
	t.Helper()
	s := &secure{addresses: map[Transport]netip.AddrPort{}}
	var asked atomic.Int32

	server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, request *http.Request) {
		question, _ := io.ReadAll(request.Body)
		response := answer(asked.Add(1), question)
		if response == nil {
			<-request.Context().Done()
			return
		}
		w.Header().Set("Content-Type", doh.MediaType)
		_, _ = w.Write(response)
	}))
	server.TLS = &tls.Config{Certificates: []tls.Certificate{shown}}
	server.EnableHTTP2 = true
	server.Config.ConnState = func(_ net.Conn, state http.ConnState) {
		if state == http.StateNew {
			s.accepted.Add(1)
		}
	}
	server.StartTLS()
	t.Cleanup(server.Close)
	s.addresses[TransportHTTPS] = netip.MustParseAddrPort(server.Listener.Addr().String())

	listener, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{shown}})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			s.accepted.Add(1)
			go func() {
				defer connection.Close()
				buffer := make([]byte, 1<<16)
				for {
					size, err := readOne(connection, buffer, true)
					if err != nil {
						return
					}
					if response := answer(asked.Add(1), buffer[:size]); response != nil {
						_, _ = connection.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(response))), response...))
					}
				}
			}()
		}
	}()
	s.addresses[TransportTLS] = netip.MustParseAddrPort(listener.Addr().String())
	return s
}

func dialed(ctx context.Context, network string, address netip.AddrPort) (net.Conn, error) {
	var dialer net.Dialer
	return dialer.DialContext(ctx, network, address.String())
}

// overBoth runs [test] for each encrypted transport.
func overBoth(t *testing.T, test func(t *testing.T, transport Transport)) {
	for _, transport := range []Transport{TransportTLS, TransportHTTPS} {
		t.Run(string(transport), func(t *testing.T) { test(t, transport) })
	}
}

func checked(t *testing.T, address netip.AddrPort, transport Transport, roots *x509.CertPool, timeout time.Duration) Verdict {
	t.Helper()
	verdict, err := Check(context.Background(), address, transport, dialed, roots, timeout)
	if err != nil {
		t.Fatal(err)
	}
	return verdict
}

func succeeds(t *testing.T) func(int32, []byte) []byte {
	return func(_ int32, question []byte) []byte {
		return records(t, question, dnsmessage.RCodeSuccess, "192.0.2.80")
	}
}

func TestBothQuestionsGoOverOneConnection(t *testing.T) {
	overBoth(t, func(t *testing.T, transport Transport) {
		shown, roots := ofLoopback(t)
		s := serveSecure(t, shown, succeeds(t))

		verdict := checked(t, s.addresses[transport], transport, roots, enough)

		if verdict.Stage != "" || verdict.FirstMillis == nil || verdict.RepeatMillis == nil {
			t.Errorf("an answering resolver read as %+v", verdict)
		}
		if opened := s.accepted.Load(); opened != 1 {
			t.Errorf("%d connections were opened, want 1", opened)
		}
	})
}

func TestPlainDNSIsAskedTwice(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		return [][]byte{records(t, question, dnsmessage.RCodeSuccess)}
	})
	address := netip.MustParseAddrPort(connection.RemoteAddr().String())
	_ = connection.Close()

	verdict := checked(t, address, TransportPlain, nil, enough)
	if verdict.Stage != "" || verdict.FirstMillis == nil || verdict.RepeatMillis == nil {
		t.Errorf("an answering resolver read as %+v", verdict)
	}
}

func TestASilentPlainResolverFailsAtTheAnswer(t *testing.T) {
	connection := resolver(t, func([]byte) [][]byte { return nil })
	address := netip.MustParseAddrPort(connection.RemoteAddr().String())
	_ = connection.Close()

	verdict := checked(t, address, TransportPlain, nil, brief)
	if verdict != (Verdict{Stage: StageAnswer, Reason: ReasonSilent}) {
		t.Errorf("silence read as %+v", verdict)
	}
}

// The network lets UDP through and drops the encrypted port.
func TestARefusedConnectionIsNotAskedInTheOpen(t *testing.T) {
	overBoth(t, func(t *testing.T, transport Transport) {
		var mutex sync.Mutex
		var networks []string
		verdict, err := Check(context.Background(), netip.MustParseAddrPort("192.0.2.53:443"), transport,
			func(_ context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
				mutex.Lock()
				defer mutex.Unlock()
				networks = append(networks, network)
				return nil, errors.New("connection was refused")
			}, nil, enough)
		if err != nil {
			t.Fatal(err)
		}

		if verdict != (Verdict{Stage: StageConnection, Reason: ReasonFailed}) {
			t.Errorf("a refused connection read as %+v", verdict)
		}
		mutex.Lock()
		defer mutex.Unlock()
		if len(networks) != 1 || networks[0] != "tcp" {
			t.Errorf("dialled %v, want tcp once", networks)
		}
	})
}

func TestAConnectionNobodyTakesIsSilent(t *testing.T) {
	overBoth(t, func(t *testing.T, transport Transport) {
		ended := make(chan struct{}, 1)
		verdict, err := Check(context.Background(), netip.MustParseAddrPort("192.0.2.53:443"), transport,
			func(ctx context.Context, _ string, _ netip.AddrPort) (net.Conn, error) {
				<-ctx.Done()
				ended <- struct{}{}
				return nil, ctx.Err()
			}, nil, brief)
		if err != nil {
			t.Fatal(err)
		}
		if verdict != (Verdict{Stage: StageConnection, Reason: ReasonSilent}) {
			t.Errorf("a dropped connection read as %+v", verdict)
		}
		select {
		case <-ended:
		case <-time.After(enough):
			t.Error("the dial outlived the check")
		}
	})
}

func TestAHandshakeLeftHangingFailsAtTLS(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	ended := make(chan struct{}, 2)
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				_, _ = io.Copy(io.Discard, connection)
				ended <- struct{}{}
			}()
		}
	}()
	overBoth(t, func(t *testing.T, transport Transport) {
		verdict := checked(t, netip.MustParseAddrPort(listener.Addr().String()), transport, nil, brief)
		if verdict != (Verdict{Stage: StageTLS, Reason: ReasonSilent}) {
			t.Errorf("a hanging handshake read as %+v", verdict)
		}
		select {
		case <-ended:
		case <-time.After(enough):
			t.Error("the connection outlived the check")
		}
	})
}

func TestACertificateFailsApartFromTheHandshake(t *testing.T) {
	loopback := []net.IP{net.IPv4(127, 0, 0, 1)}
	foreign, foreignRoots := certificate(t, x509.Certificate{DNSNames: []string{"dns.example.net"}})
	elsewhere, elsewhereRoots := certificate(t, x509.Certificate{IPAddresses: []net.IP{net.IPv4(192, 0, 2, 53)}})
	expired, expiredRoots := certificate(t, x509.Certificate{IPAddresses: loopback, NotAfter: time.Now().Add(-time.Hour)})
	unknown, _ := certificate(t, x509.Certificate{IPAddresses: loopback})
	for _, tc := range []struct {
		name  string
		shown tls.Certificate
		roots *x509.CertPool
		want  Verdict
	}{
		{"another name", foreign, foreignRoots, Verdict{Stage: StageCertificate, Reason: ReasonName, IssuedTo: "dns.example.net"}},
		{"another address", elsewhere, elsewhereRoots, Verdict{Stage: StageCertificate, Reason: ReasonName, IssuedTo: "192.0.2.53"}},
		{"expired", expired, expiredRoots, Verdict{Stage: StageCertificate, Reason: ReasonExpired}},
		{"unknown authority", unknown, x509.NewCertPool(), Verdict{Stage: StageCertificate, Reason: ReasonUntrusted}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			overBoth(t, func(t *testing.T, transport Transport) {
				s := serveSecure(t, tc.shown, succeeds(t))
				if verdict := checked(t, s.addresses[transport], transport, tc.roots, enough); verdict != tc.want {
					t.Errorf("read as %+v, want %+v", verdict, tc.want)
				}
			})
		})
	}
}

func TestWhatCameBackInPlaceOfAnAnswerIsTold(t *testing.T) {
	for _, tc := range []struct {
		name    string
		answer  func(t *testing.T, question []byte) []byte
		timeout time.Duration
		reason  string
	}{
		{"nothing", func(*testing.T, []byte) []byte { return nil }, brief, ReasonSilent},
		{"a page", func(*testing.T, []byte) []byte { return []byte("<html></html>") }, enough, ReasonForeign},
		{"a refusal", func(t *testing.T, question []byte) []byte {
			return records(t, question, dnsmessage.RCodeRefused)
		}, enough, ReasonDeclined},
	} {
		t.Run(tc.name, func(t *testing.T) {
			overBoth(t, func(t *testing.T, transport Transport) {
				shown, roots := ofLoopback(t)
				s := serveSecure(t, shown, func(_ int32, question []byte) []byte { return tc.answer(t, question) })
				verdict := checked(t, s.addresses[transport], transport, roots, tc.timeout)
				if verdict != (Verdict{Stage: StageAnswer, Reason: tc.reason}) {
					t.Errorf("read as %+v, want %s", verdict, tc.reason)
				}
			})
		})
	}
}

func TestAWebServerIsNoResolver(t *testing.T) {
	shown, roots := ofLoopback(t)
	server := httptest.NewUnstartedServer(http.NotFoundHandler())
	server.TLS = &tls.Config{Certificates: []tls.Certificate{shown}}
	server.StartTLS()
	t.Cleanup(server.Close)

	verdict := checked(t, netip.MustParseAddrPort(server.Listener.Addr().String()), TransportHTTPS, roots, enough)
	if verdict != (Verdict{Stage: StageAnswer, Reason: ReasonForeign}) {
		t.Errorf("a web server read as %+v", verdict)
	}
}

func TestAResolverLostTheSecondTimeStillAnswered(t *testing.T) {
	overBoth(t, func(t *testing.T, transport Transport) {
		shown, roots := ofLoopback(t)
		s := serveSecure(t, shown, func(number int32, question []byte) []byte {
			if number > 1 {
				return []byte("?")
			}
			return records(t, question, dnsmessage.RCodeSuccess)
		})

		verdict := checked(t, s.addresses[transport], transport, roots, enough)
		if verdict.Stage != "" || verdict.FirstMillis == nil || verdict.RepeatMillis != nil {
			t.Errorf("read as %+v", verdict)
		}
	})
}

// RFC 7858 lets a resolver close an idle connection, and a session redials.
func TestAConnectionClosedBetweenTheQuestionsIsOpenedAgain(t *testing.T) {
	shown, roots := ofLoopback(t)
	listener, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{shown}})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			buffer := make([]byte, 1<<16)
			if size, err := readOne(connection, buffer, true); err == nil {
				response := records(t, buffer[:size], dnsmessage.RCodeSuccess)
				_, _ = connection.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(response))), response...))
			}
			_ = connection.Close()
		}
	}()

	verdict := checked(t, netip.MustParseAddrPort(listener.Addr().String()), TransportTLS, roots, enough)
	if verdict.Stage != "" || verdict.RepeatMillis == nil {
		t.Errorf("read as %+v", verdict)
	}
}

func TestATransportWithNoClientIsNotCheckedAsPlain(t *testing.T) {
	if _, err := Transport("").Port(); !errors.Is(err, ErrTransport) {
		t.Errorf("no transport has a port, err = %v", err)
	}
	for _, transport := range []Transport{TransportQUIC, ""} {
		_, err := Check(context.Background(), netip.MustParseAddrPort("192.0.2.53:853"), transport, dialed, nil, brief)
		if !errors.Is(err, ErrTransport) {
			t.Errorf("%q was checked, err = %v", transport, err)
		}
	}
}
