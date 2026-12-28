package resolverprobe

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/netip"
	"slices"
	"strings"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

// records answers [question] with [code] and, for its type, the addresses of
// that family among [addresses].
func records(t *testing.T, question []byte, code dnsmessage.RCode, addresses ...string) []byte {
	t.Helper()
	var parser dnsmessage.Parser
	header, err := parser.Start(question)
	if err != nil {
		t.Fatal(err)
	}
	asked, err := parser.Question()
	if err != nil {
		t.Fatal(err)
	}
	header.Response = true
	header.RCode = code
	builder := dnsmessage.NewBuilder(nil, header)
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	if err := builder.Question(asked); err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAnswers(); err != nil {
		t.Fatal(err)
	}
	for _, text := range addresses {
		address := netip.MustParseAddr(text)
		resource := dnsmessage.ResourceHeader{Name: asked.Name, Class: dnsmessage.ClassINET, TTL: 60}
		switch {
		case address.Is4() && asked.Type == dnsmessage.TypeA:
			err = builder.AResource(resource, dnsmessage.AResource{A: address.As4()})
		case address.Is6() && asked.Type == dnsmessage.TypeAAAA:
			err = builder.AAAAResource(resource, dnsmessage.AAAAResource{AAAA: address.As16()})
		}
		if err != nil {
			t.Fatal(err)
		}
	}
	packed, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

func typeOf(t *testing.T, question []byte) dnsmessage.Type {
	t.Helper()
	var parser dnsmessage.Parser
	if _, err := parser.Start(question); err != nil {
		t.Fatal(err)
	}
	asked, err := parser.Question()
	if err != nil {
		t.Fatal(err)
	}
	return asked.Type
}

func addressStrings(addresses []netip.Addr) []string {
	texts := make([]string, 0, len(addresses))
	for _, address := range addresses {
		texts = append(texts, address.String())
	}
	slices.Sort(texts)
	return texts
}

func TestBothFamiliesAreAskedAndJoined(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		return [][]byte{records(t, question, dnsmessage.RCodeSuccess, "198.51.100.7", "2001:db8::7")}
	})

	answer, err := Lookup(within(t, 5*time.Second), connection, "example.org", false)
	if err != nil {
		t.Fatal(err)
	}
	if got := addressStrings(answer.Addresses); !slices.Equal(got, []string{"198.51.100.7", "2001:db8::7"}) {
		t.Fatalf("the addresses read as %v", got)
	}
	if answer.RCode != dnsmessage.RCodeSuccess {
		t.Fatalf("the code read as %v", answer.RCode)
	}
}

func TestANameThatDoesNotExistIsAnAnswer(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		return [][]byte{records(t, question, dnsmessage.RCodeNameError)}
	})

	answer, err := Lookup(within(t, 5*time.Second), connection, "nowhere.example", false)
	if err != nil {
		t.Fatal(err)
	}
	if answer.RCode != dnsmessage.RCodeNameError || len(answer.Addresses) != 0 {
		t.Fatalf("NXDOMAIN read as %+v", answer)
	}
}

// A filter that drops AAAA questions must not hide the A answer that came.
func TestOneFamilyAnsweredIsStillAnAnswer(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		if typeOf(t, question) == dnsmessage.TypeAAAA {
			return nil
		}
		return [][]byte{records(t, question, dnsmessage.RCodeSuccess, "198.51.100.7")}
	})

	answer, err := Lookup(within(t, 1500*time.Millisecond), connection, "example.org", false)
	if err != nil {
		t.Fatal(err)
	}
	if got := addressStrings(answer.Addresses); !slices.Equal(got, []string{"198.51.100.7"}) {
		t.Fatalf("the addresses read as %v", got)
	}
	if !answer.IPv4.Answered || answer.IPv6.Answered {
		t.Fatalf("the families read as %+v and %+v", answer.IPv4, answer.IPv6)
	}
}

// A resolver that fails one family has still resolved the name by the other.
func TestOneFamilyFailingDoesNotHideTheOther(t *testing.T) {
	for _, failing := range []dnsmessage.Type{dnsmessage.TypeA, dnsmessage.TypeAAAA} {
		connection := resolver(t, func(question []byte) [][]byte {
			if typeOf(t, question) == failing {
				return [][]byte{records(t, question, dnsmessage.RCodeServerFailure)}
			}
			return [][]byte{records(t, question, dnsmessage.RCodeSuccess, "198.51.100.7", "2001:db8::7")}
		})

		answer, err := Lookup(within(t, 5*time.Second), connection, "example.org", false)
		if err != nil {
			t.Fatal(err)
		}
		if answer.RCode != dnsmessage.RCodeSuccess || len(answer.Addresses) != 1 {
			t.Fatalf("SERVFAIL on %v read as %+v", failing, answer)
		}
		failed, resolved := answer.IPv4, answer.IPv6
		if failing == dnsmessage.TypeAAAA {
			failed, resolved = resolved, failed
		}
		if failed != (Family{Answered: true, RCode: dnsmessage.RCodeServerFailure}) ||
			resolved != (Family{Answered: true, RCode: dnsmessage.RCodeSuccess}) {
			t.Fatalf("SERVFAIL on %v read as %+v", failing, answer)
		}
	}
}

func TestNothingBackIsSilence(t *testing.T) {
	connection := resolver(t, func([]byte) [][]byte { return nil })

	_, err := Lookup(within(t, 300*time.Millisecond), connection, "example.org", false)
	if !errors.Is(err, ErrSilent) {
		t.Fatalf("silence read as %v", err)
	}
}

func TestANameNoResolverTakesIsNotAsked(t *testing.T) {
	for _, name := range []string{strings.Repeat("a", 64) + ".example", strings.Repeat("a.", 130) + "example", "a..example"} {
		connection := resolver(t, func([]byte) [][]byte {
			t.Errorf("%q was asked", name)
			return nil
		})

		if _, err := Lookup(within(t, 300*time.Millisecond), connection, name, false); err == nil || errors.Is(err, ErrSilent) {
			t.Errorf("%q read as %v, want a refusal of the name", name, err)
		}
	}
}

// streamResolver is [resolver] over TCP. A nil from [answer] closes the stream.
func streamResolver(t *testing.T, answer func(question []byte) []byte) net.Conn {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		server, err := listener.Accept()
		if err != nil {
			return
		}
		defer server.Close()
		for range 2 {
			var prefix [2]byte
			if _, err := io.ReadFull(server, prefix[:]); err != nil {
				return
			}
			question := make([]byte, binary.BigEndian.Uint16(prefix[:]))
			if _, err := io.ReadFull(server, question); err != nil {
				return
			}
			packed := answer(question)
			if packed == nil {
				return
			}
			_, _ = server.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(packed))), packed...))
		}
	}()
	client, err := net.Dial("tcp", listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	return client
}

// What a core carries: both questions on one stream, each with its length.
func TestAStreamTakesBothQuestionsAtOnce(t *testing.T) {
	client := streamResolver(t, func(question []byte) []byte {
		return records(t, question, dnsmessage.RCodeSuccess, "198.51.100.7", "2001:db8::7")
	})

	answer, err := Lookup(within(t, 5*time.Second), client, "example.org", true)
	if err != nil {
		t.Fatal(err)
	}
	if len(answer.Addresses) != 2 {
		t.Fatalf("the addresses read as %v", answer.Addresses)
	}
}

func TestReportSaysWhoWasAsked(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		return [][]byte{records(t, question, dnsmessage.RCodeSuccess, "198.51.100.7")}
	})
	dial := func(context.Context, string, netip.AddrPort) (net.Conn, error) { return connection, nil }

	side := Report(within(t, 1500*time.Millisecond), netip.MustParseAddrPort("192.0.2.53:53"), dial, false, "example.org")

	if side.Status != StatusAnswered || side.Resolver != "192.0.2.53" || !slices.Equal(side.Addresses, []string{"198.51.100.7"}) {
		t.Fatalf("the side read as %+v", side)
	}
}

// The screen tells an incomplete answer by these: one family refused, the
// other never back.
func TestReportGivesEachFamilyItsCode(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		if typeOf(t, question) == dnsmessage.TypeAAAA {
			return nil
		}
		return [][]byte{records(t, question, dnsmessage.RCodeServerFailure)}
	})
	dial := func(context.Context, string, netip.AddrPort) (net.Conn, error) { return connection, nil }

	side := Report(within(t, 1500*time.Millisecond), netip.MustParseAddrPort("192.0.2.53:53"), dial, false, "example.org")

	encoded, err := json.Marshal(side)
	if err != nil {
		t.Fatal(err)
	}
	if want := `{"resolver":"192.0.2.53","status":"answered","rcode":2,"rcodeA":2}`; string(encoded) != want {
		t.Fatalf("the side read as %s", encoded)
	}
}

// cut is [packet] with the mark of an answer that did not fit.
func cut(packet []byte) []byte {
	packet[2] |= 0x02
	return packet
}

func TestATruncatedAnswerIsReadWholeOverAStream(t *testing.T) {
	for _, answeredFamily := range []bool{true, false} {
		datagrams := resolver(t, func(question []byte) [][]byte {
			if typeOf(t, question) == dnsmessage.TypeAAAA && !answeredFamily {
				return nil
			}
			return [][]byte{cut(records(t, question, dnsmessage.RCodeSuccess))}
		})
		stream := streamResolver(t, func(question []byte) []byte {
			return records(t, question, dnsmessage.RCodeSuccess, "198.51.100.7", "2001:db8::7")
		})
		var dialled []netip.AddrPort
		dial := func(_ context.Context, network string, destination netip.AddrPort) (net.Conn, error) {
			if network == "udp" {
				return datagrams, nil
			}
			dialled = append(dialled, destination)
			return stream, nil
		}
		asked := netip.MustParseAddrPort("192.0.2.53:53")

		side := Report(within(t, 5*time.Second), asked, dial, false, "example.org")

		if side.Status != StatusAnswered || side.Truncated || !slices.Equal(side.Addresses, []string{"198.51.100.7", "2001:db8::7"}) {
			t.Fatalf("the side read as %+v", side)
		}
		if !slices.Equal(dialled, []netip.AddrPort{asked}) {
			t.Fatalf("the stream went to %v, want %v once", dialled, asked)
		}
	}
}

func TestATruncatedAnswerNoStreamCompletesStaysMarked(t *testing.T) {
	streams := map[string]func(t *testing.T, ctx context.Context) (net.Conn, error){
		"refused": func(*testing.T, context.Context) (net.Conn, error) { return nil, errors.New("refused") },
		"out of time": func(_ *testing.T, ctx context.Context) (net.Conn, error) {
			<-ctx.Done()
			return nil, ctx.Err()
		},
		"closed": func(t *testing.T, _ context.Context) (net.Conn, error) {
			return streamResolver(t, func([]byte) []byte { return nil }), nil
		},
	}
	for name, stream := range streams {
		t.Run(name, func(t *testing.T) {
			datagrams := resolver(t, func(question []byte) [][]byte {
				if typeOf(t, question) == dnsmessage.TypeA {
					return [][]byte{cut(records(t, question, dnsmessage.RCodeSuccess))}
				}
				return [][]byte{records(t, question, dnsmessage.RCodeSuccess, "2001:db8::7")}
			})
			dial := func(ctx context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
				if network == "udp" {
					return datagrams, nil
				}
				return stream(t, ctx)
			}

			side := Report(within(t, 500*time.Millisecond), netip.MustParseAddrPort("192.0.2.53:53"), dial, false, "example.org")

			if side.Status != StatusAnswered || !side.Truncated || !slices.Equal(side.Addresses, []string{"2001:db8::7"}) {
				t.Fatalf("the side read as %+v", side)
			}
		})
	}
}

func TestAWholeAnswerOpensNoStream(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		return [][]byte{records(t, question, dnsmessage.RCodeServerFailure)}
	})
	dial := func(_ context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
		if network != "udp" {
			t.Errorf("a whole answer was asked again over %s", network)
		}
		return connection, nil
	}

	side := Report(within(t, 5*time.Second), netip.MustParseAddrPort("192.0.2.53:53"), dial, false, "example.org")

	if side.Status != StatusAnswered || side.Truncated || side.RCode != int(dnsmessage.RCodeServerFailure) {
		t.Fatalf("the side read as %+v", side)
	}
}

func TestReportWithoutAResolverAsksNobody(t *testing.T) {
	dial := func(context.Context, string, netip.AddrPort) (net.Conn, error) {
		t.Fatal("nobody should have been dialled")
		return nil, nil
	}

	if side := Report(context.Background(), netip.AddrPort{}, dial, false, "example.org"); side.Status != StatusNone {
		t.Fatalf("no resolver read as %+v", side)
	}
}

func TestReportOfAFailedDialIsAFailure(t *testing.T) {
	dial := func(context.Context, string, netip.AddrPort) (net.Conn, error) {
		return nil, errors.New("no route")
	}

	side := Report(context.Background(), netip.MustParseAddrPort("192.0.2.53:53"), dial, false, "example.org")
	if side.Status != StatusFailed {
		t.Fatalf("a failed dial read as %+v", side)
	}
}
