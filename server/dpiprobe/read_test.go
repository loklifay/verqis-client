package dpiprobe

import (
	"bufio"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"errors"
	"io"
	"math/big"
	"net"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"verqis.local/dpiprobe/censortest"
)

const probedName = "www.example.com"

// stallBound is how long a stalled site holds the connection open: a client still
// waiting then sees it end, which reads as cut short and not as frozen.
const stallBound = StallTimeout + time.Second

// answering stands in for the site: it reads the request head whole, then
// [answer] writes whatever the case needs and decides how the connection ends.
func answering(t *testing.T, answer func(connection *tls.Conn)) error {
	t.Helper()
	return answeringThrough(t, nil, answer)
}

// answeringThrough puts [between] in front of the site when it is given.
func answeringThrough(
	t *testing.T,
	between func(t *testing.T, upstream string) string,
	answer func(connection *tls.Conn),
) error {
	t.Helper()
	return answeringOver(t, between, nil, answer)
}

// answeringOver also hands the client's connection to [wrap] before TLS.
func answeringOver(
	t *testing.T,
	between func(t *testing.T, upstream string) string,
	wrap func(net.Conn) net.Conn,
	answer func(connection *tls.Conn),
) error {
	t.Helper()
	certificate, root := selfSigned(t)
	listener, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{certificate}})
	if err != nil {
		t.Fatalf("no server: %v", err)
	}
	t.Cleanup(func() { listener.Close() })
	go func() {
		accepted, err := listener.Accept()
		if err != nil {
			return
		}
		connection, ok := accepted.(*tls.Conn)
		if !ok {
			return
		}
		request := bufio.NewReader(connection)
		for {
			line, err := request.ReadString('\n')
			if err != nil {
				return
			}
			if line == "\r\n" {
				break
			}
		}
		answer(connection)
	}()

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	address := listener.Addr().String()
	if between != nil {
		address = between(t, address)
	}
	raw, err := net.Dial("tcp", address)
	if err != nil {
		t.Fatalf("no connection: %v", err)
	}
	defer raw.Close()
	if wrap != nil {
		raw = wrap(raw)
	}
	roots := x509.NewCertPool()
	roots.AddCert(root)
	client := tls.Client(raw, &tls.Config{ServerName: probedName, RootCAs: roots})
	if err := client.HandshakeContext(ctx); err != nil {
		t.Fatalf("no handshake: %v", err)
	}
	_, err = ReadPastFreeze(ctx, client, probedName)
	return err
}

func written(connection *tls.Conn, parts ...string) {
	for _, part := range parts {
		_, _ = connection.Write([]byte(part))
	}
}

// reset ends the connection with an RST rather than a close: what a box in the
// middle sends when it kills a flow.
func reset(connection *tls.Conn) {
	if tcp, ok := connection.NetConn().(*net.TCPConn); ok {
		_ = tcp.SetLinger(0)
		_ = tcp.Close()
	}
}

func TestAShortPageThatEndsIsAnAnswer(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: 2048\r\n\r\n", strings.Repeat("a", 2048))
	})

	if err != nil {
		t.Fatalf("a short page was read as %v", err)
	}
}

func TestARedirectIsAnAnswer(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 301 Moved Permanently\r\nLocation: https://example.com/\r\nContent-Length: 0\r\n\r\n")
	})

	if err != nil {
		t.Fatalf("a redirect was read as %v", err)
	}
}

func TestAPageWithoutALengthEndsWithTheConnection(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n", strings.Repeat("a", 2048))
	})

	if err != nil {
		t.Fatalf("a page ended by the close was read as %v", err)
	}
}

func TestAPageLongerThanTheThresholdIsAnAnswer(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		size := 2 * Threshold
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: "+strconv.Itoa(size)+"\r\n\r\n", strings.Repeat("a", size))
	})

	if err != nil {
		t.Fatalf("a long page was read as %v", err)
	}
}

func TestAResetAfterAFragmentIsCutShort(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: 40000\r\n\r\n", strings.Repeat("a", 4096))
		reset(connection)
	})

	if !errors.Is(err, ErrCutShort) {
		t.Fatalf("a reset mid-body was read as %v", err)
	}
}

const earlyHints = "HTTP/1.1 103 Early Hints\r\nLink: </main.css>; rel=preload; as=style\r\nAlt-Svc: h3=\":443\"\r\n\r\n"

func TestAnInterimAnswerIsReadPastToTheFinalOne(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, earlyHints, "HTTP/1.1 200 OK\r\nContent-Length: 2048\r\n\r\n", strings.Repeat("a", 2048))
	})

	if err != nil {
		t.Fatalf("a page after early hints was read as %v", err)
	}
}

func TestAnInterimAnswerThenAResetIsCutShort(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		written(connection, earlyHints)
		reset(connection)
	})

	if !errors.Is(err, ErrCutShort) {
		t.Fatalf("a reset after early hints was read as %v", err)
	}
}

func TestOnlyInterimAnswersAreCutShort(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, strings.Repeat(earlyHints, interimAtMost+1), "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
	})

	if !errors.Is(err, ErrCutShort) {
		t.Fatalf("nothing but early hints was read as %v", err)
	}
}

func TestABodyShorterThanItsLengthIsCutShort(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: 40000\r\n\r\n", strings.Repeat("a", 4096))
	})

	if !errors.Is(err, ErrCutShort) {
		t.Fatalf("a body short of its length was read as %v", err)
	}
}

func TestHeadersWithoutTheirBodyAreCutShort(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n")
	})

	if !errors.Is(err, ErrCutShort) {
		t.Fatalf("headers without a body were read as %v", err)
	}
}

func TestAnUnfinishedChunkedBodyIsCutShort(t *testing.T) {
	err := answering(t, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n", "400\r\n", strings.Repeat("a", 1024), "\r\n")
	})

	if !errors.Is(err, ErrCutShort) {
		t.Fatalf("a chunked body without its last chunk was read as %v", err)
	}
}

func TestABodyThatStopsIsFrozen(t *testing.T) {
	t.Parallel()
	left := make(chan struct{})
	err := answering(t, func(connection *tls.Conn) {
		defer close(left)
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: 40000\r\n\r\n", strings.Repeat("a", 4096))
		_ = connection.SetReadDeadline(time.Now().Add(stallBound))
		_, _ = io.Copy(io.Discard, connection)
	})
	select {
	case <-left:
	case <-time.After(2 * stallBound):
		t.Error("the site never let go of the connection")
	}

	if !errors.Is(err, ErrFrozen) {
		t.Fatalf("a stalled body was read as %v", err)
	}
}

// silentConnection times out on every read and counts them.
type silentConnection struct {
	net.Conn
	head  string
	reads int
}

func (c *silentConnection) Write(data []byte) (int, error)   { return len(data), nil }
func (c *silentConnection) SetReadDeadline(time.Time) error  { return nil }
func (c *silentConnection) SetWriteDeadline(time.Time) error { return nil }
func (c *silentConnection) Read(buffer []byte) (int, error) {
	c.reads++
	if c.reads == 1 {
		return copy(buffer, c.head), nil
	}
	return 0, os.ErrDeadlineExceeded
}

// Closing the answer's body drains it, and each further read would wait out
// another StallTimeout.
func TestAStallIsWaitedOutOnce(t *testing.T) {
	for name, head := range map[string]string{
		"a body":                       "HTTP/1.1 200 OK\r\nContent-Length: 40000\r\n\r\n",
		"the page after an early hint": earlyHints,
	} {
		t.Run(name, func(t *testing.T) {
			connection := &silentConnection{head: head}

			_, err := ReadPastFreeze(context.Background(), connection, probedName)

			if !errors.Is(err, ErrFrozen) {
				t.Fatalf("a stall was read as %v", err)
			}
			if connection.reads != 2 {
				t.Fatalf("the connection was read %d times, want the head and one stall", connection.reads)
			}
		})
	}
}

// answeredConnection holds a whole answer.
type answeredConnection struct {
	silentConnection
	answer *strings.Reader
}

func (c *answeredConnection) Read(buffer []byte) (int, error) { return c.answer.Read(buffer) }

func TestHTTP3IsWhatTheFinalAnswerOffers(t *testing.T) {
	for name, test := range map[string]struct {
		answer string
		want   bool
	}{
		"an interim offer alone": {earlyHints + "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n", false},
		"the final answer's": {
			"HTTP/1.1 103 Early Hints\r\n\r\nHTTP/1.1 200 OK\r\nAlt-Svc: h3=\":443\"\r\nContent-Length: 0\r\n\r\n", true,
		},
	} {
		t.Run(name, func(t *testing.T) {
			connection := &answeredConnection{answer: strings.NewReader(test.answer)}

			reply, err := ReadPastFreeze(context.Background(), connection, probedName)

			if err != nil || reply.HTTP3 != test.want {
				t.Errorf("reply %+v, %v, want HTTP/3 %v", reply, err, test.want)
			}
		})
	}
}

// The freeze counts bytes both ways, so without the padded request a short
// page behind it would end cleanly and pass.
func TestAShortPageBehindTheFreezeIsNotAnAnswer(t *testing.T) {
	t.Parallel()
	censor := func(t *testing.T, upstream string) string { return censortest.Counting(t, upstream, 16*1024) }

	err := answeringThrough(t, censor, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: 2048\r\n\r\n", strings.Repeat("a", 2048))
	})

	if !errors.Is(err, ErrFrozen) {
		t.Fatalf("a freeze was read as %v", err)
	}
}

// deaf ignores deadlines, as the connection xray-core's core.Dial returns does.
type deaf struct{ net.Conn }

func (deaf) SetDeadline(time.Time) error      { return nil }
func (deaf) SetReadDeadline(time.Time) error  { return nil }
func (deaf) SetWriteDeadline(time.Time) error { return nil }

func TestAFreezeIsToldApartOverAConnectionThatIgnoresDeadlines(t *testing.T) {
	t.Parallel()
	censor := func(t *testing.T, upstream string) string { return censortest.Counting(t, upstream, 16*1024) }
	overTheCore := func(connection net.Conn) net.Conn { return Deadlined(deaf{connection}) }

	err := answeringOver(t, censor, overTheCore, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: 2048\r\n\r\n", strings.Repeat("a", 2048))
	})

	if !errors.Is(err, ErrFrozen) {
		t.Fatalf("a freeze over the core was read as %v", err)
	}
}

func TestAnAnswerOverAConnectionThatIgnoresDeadlinesIsAnAnswer(t *testing.T) {
	overTheCore := func(connection net.Conn) net.Conn { return Deadlined(deaf{connection}) }

	err := answeringOver(t, nil, overTheCore, func(connection *tls.Conn) {
		defer connection.Close()
		written(connection, "HTTP/1.1 200 OK\r\nContent-Length: 2048\r\n\r\n", strings.Repeat("a", 2048))
	})

	if err != nil {
		t.Fatalf("a short page over the core was read as %v", err)
	}
}

func selfSigned(t *testing.T) (tls.Certificate, *x509.Certificate) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: probedName},
		DNSNames:              []string{probedName},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().Add(time.Hour),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
		IsCA:                  true,
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	certificate, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, certificate
}
