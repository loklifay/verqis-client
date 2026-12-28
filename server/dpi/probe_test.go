package dpi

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
	"strconv"
	"strings"
	"testing"
	"time"

	"verqis.local/dpiprobe"
	"verqis.local/dpiprobe/censortest"
)

// The name the stand-in censor is looking for. It is a real second-level
// domain shape on purpose: `midsld` is measured by counting the labels.
const probedName = "www.example.com"

// A censor that reads the first segment and drops the connection when the name
// is in there whole, the cheapest thing a box in the middle does.
func TestASplitGetsThroughACensorThatReadsTheFirstSegment(t *testing.T) {
	certificate, root := selfSigned(t)
	server := startTLSServer(t, certificate)
	censor := startCensor(t, server, probedName)

	roots := x509.NewCertPool()
	roots.AddCert(root)
	config := &tls.Config{RootCAs: roots, ServerName: probedName}

	if _, err := try(t, censor, Strategy{}, config); err == nil {
		t.Fatal("the censor let a whole name through; the stand-in is not standing in")
	}

	// The pause makes two writes two reads, as loopback has no round trip to separate them.
	elapsed, err := try(
		t,
		censor,
		Strategy{TLS: Stream{Split: markers(t, "midsld"), DelayMillis: 20}},
		config,
	)
	if err != nil {
		t.Fatalf("the handshake did not survive the censor: %v", err)
	}
	if elapsed <= 0 {
		t.Error("a handshake that completed took no time at all")
	}
}

// A candidate whose cut has no place in the handshake goes out whole, and
// what answered is then not the candidate it would be recommended as.
func TestACandidateThatFellShortIsNotASuccess(t *testing.T) {
	certificate, root := selfSigned(t)
	server := startTLSServer(t, certificate)

	roots := x509.NewCertPool()
	roots.AddCert(root)
	config := &tls.Config{RootCAs: roots, ServerName: probedName}

	_, err := try(t, server, Strategy{TLS: Stream{Split: markers(t, "60000")}}, config)
	var short ShortfallError
	if !errors.As(err, &short) || short.Short != ShortPosition {
		t.Fatalf("error = %v, want the position the cut had no place for", err)
	}
	if _, err := try(t, server, Strategy{TLS: Stream{Split: markers(t, "1")}}, config); err != nil {
		t.Fatalf("a cut that happened failed: %v", err)
	}
}

// A candidate with nothing to say to a TLS handshake sends it plainly, and what
// answered is the plain handshake, not the candidate.
func TestACandidateThatTouchedNothingIsNotASuccess(t *testing.T) {
	certificate, root := selfSigned(t)
	server := startTLSServer(t, certificate)

	roots := x509.NewCertPool()
	roots.AddCert(root)
	config := &tls.Config{RootCAs: roots, ServerName: probedName}

	_, err := try(t, server, Strategy{HTTP: Stream{Split: markers(t, "1")}}, config)
	var short ShortfallError
	if !errors.As(err, &short) || short.Short != ShortUnapplied {
		t.Fatalf("error = %v, want a candidate that did nothing", err)
	}
	if _, err := try(t, server, Strategy{}, config); err != nil {
		t.Fatalf("the plain control failed: %v", err)
	}
}

// A censor that lets the handshake through and freezes the body past a few
// kilobytes — what the current filter does to a connection whose evasion it
// noticed — is a failure, not the success the handshake alone would have read.
func TestAFrozenBodyIsNotASuccess(t *testing.T) {
	certificate, root := selfSigned(t)
	server := startTLSServer(t, certificate)
	censor := censortest.Freezing(t, server, 20*1024)

	roots := x509.NewCertPool()
	roots.AddCert(root)
	config := &tls.Config{RootCAs: roots, ServerName: probedName}

	if _, err := try(t, censor, Strategy{}, config); err == nil {
		t.Fatal("a connection frozen mid-body was taken for a working strategy")
	}
}

// The freeze counts bytes in both directions, so a site with a short page ends
// cleanly under it and would pass. The padded request carries the connection
// past the budget either way, and the stall shows.
func TestAShortPageDoesNotHideTheFreeze(t *testing.T) {
	certificate, root := selfSigned(t)
	listener, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{
		Certificates: []tls.Certificate{certificate},
		MinVersion:   tls.VersionTLS12,
	})
	if err != nil {
		t.Fatalf("no server: %v", err)
	}
	t.Cleanup(func() { listener.Close() })
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go servePage(connection, 2*1024)
		}
	}()
	censor := censortest.Counting(t, listener.Addr().String(), 16*1024)

	roots := x509.NewCertPool()
	roots.AddCert(root)
	config := &tls.Config{RootCAs: roots, ServerName: probedName}

	if _, err := try(t, censor, Strategy{}, config); err == nil {
		t.Fatal("a short page behind a freeze was taken for a working strategy")
	}
}

// A middlebox that terminates the connection with a certificate of its own is a
// failure, not a success.
func TestAnAnswerFromSomebodyElseIsNotAnAnswer(t *testing.T) {
	certificate, _ := selfSigned(t)
	server := startTLSServer(t, certificate)

	_, err := try(t, server, Strategy{}, &tls.Config{ServerName: probedName})
	if err == nil {
		t.Fatal("a certificate nobody trusts was taken for a working handshake")
	}
}

func try(
	t *testing.T,
	address string,
	strategy Strategy,
	config *tls.Config,
) (time.Duration, error) {
	t.Helper()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	var dialer net.Dialer
	elapsed, _, err := Try(ctx, dialer.DialContext, address, probedName, strategy, config)
	return elapsed, err
}

// startCensor stands between the probe and the server: it reads once, drops the
// connection when the name is in that read whole, and otherwise relays.
func startCensor(t *testing.T, upstream, name string) string {
	t.Helper()

	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("no listener: %v", err)
	}
	t.Cleanup(func() { listener.Close() })

	go func() {
		for {
			inbound, err := listener.Accept()
			if err != nil {
				return
			}
			go relayPastTheCensor(inbound, upstream, name)
		}
	}()
	return listener.Addr().String()
}

func relayPastTheCensor(inbound net.Conn, upstream, name string) {
	defer inbound.Close()

	first := make([]byte, 16*1024)
	read, err := inbound.Read(first)
	if err != nil {
		return
	}
	if strings.Contains(string(first[:read]), name) {
		return
	}

	outbound, err := net.Dial("tcp", upstream)
	if err != nil {
		return
	}
	defer outbound.Close()

	if _, err := outbound.Write(first[:read]); err != nil {
		return
	}
	go func() {
		_, _ = io.Copy(outbound, inbound)
		outbound.Close()
	}()
	_, _ = io.Copy(inbound, outbound)
}

func startTLSServer(t *testing.T, certificate tls.Certificate) string {
	t.Helper()

	listener, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{
		Certificates: []tls.Certificate{certificate},
		MinVersion:   tls.VersionTLS12,
	})
	if err != nil {
		t.Fatalf("no server: %v", err)
	}
	t.Cleanup(func() { listener.Close() })

	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go serveOnePage(connection)
		}
	}()
	return listener.Addr().String()
}

// serveOnePage answers the probe's request with a body past the freeze
// threshold and closes, which is the clean end the probe reads as a working
// strategy.
func serveOnePage(connection net.Conn) {
	servePage(connection, dpiprobe.Threshold+16*1024)
}

// servePage reads the whole request before answering: closing with part of it
// unread makes the kernel reset the connection, and a reset may overtake the
// answer.
func servePage(connection net.Conn, size int) {
	defer connection.Close()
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
	body := make([]byte, size)
	header := "HTTP/1.1 200 OK\r\nContent-Length: " +
		strconv.Itoa(len(body)) + "\r\nConnection: close\r\n\r\n"
	if _, err := connection.Write([]byte(header)); err != nil {
		return
	}
	_, _ = connection.Write(body)
}

// The certificate names the probed host rather than the address it is reached
// at: that is what the handshake asks for, and what a censor reads on the way.
func selfSigned(t *testing.T) (tls.Certificate, *x509.Certificate) {
	t.Helper()

	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("no key: %v", err)
	}
	template := x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: probedName},
		DNSNames:              []string{probedName},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().Add(time.Hour),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		IsCA:                  true,
		BasicConstraintsValid: true,
	}
	raw, err := x509.CreateCertificate(rand.Reader, &template, &template, &key.PublicKey, key)
	if err != nil {
		t.Fatalf("no certificate: %v", err)
	}
	parsed, err := x509.ParseCertificate(raw)
	if err != nil {
		t.Fatalf("unreadable certificate: %v", err)
	}
	return tls.Certificate{
		Certificate: [][]byte{raw},
		PrivateKey:  key,
		Leaf:        parsed,
	}, parsed
}
