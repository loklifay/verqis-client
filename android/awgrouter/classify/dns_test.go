package classify

import (
	"net/netip"
	"strings"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/netkit/dnswire"

	"verqis-awg-router/router"
)

// response builds an answer the way a resolver would, independent of the parser.
func response(t *testing.T, question string, records ...dnsmessage.Resource) []byte {
	t.Helper()
	asked := dnsmessage.MustNewName(question)

	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{Response: true})
	builder.EnableCompression()
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	err := builder.Question(dnsmessage.Question{
		Name:  asked,
		Type:  dnsmessage.TypeA,
		Class: dnsmessage.ClassINET,
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAnswers(); err != nil {
		t.Fatal(err)
	}
	for _, record := range records {
		switch body := record.Body.(type) {
		case *dnsmessage.CNAMEResource:
			err = builder.CNAMEResource(record.Header, *body)
		case *dnsmessage.AResource:
			err = builder.AResource(record.Header, *body)
		case *dnsmessage.AAAAResource:
			err = builder.AAAAResource(record.Header, *body)
		}
		if err != nil {
			t.Fatal(err)
		}
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return message
}

// seen is one answer as the classifier hands it over.
func seen(name string, address netip.Addr, ttl time.Duration) Observation {
	return Observation{Name: name, Address: address, TTL: ttl}
}

// newNames is a map whose rules send `ads.` names past the tunnel and the rest into it.
func newNames(limit int) *Names {
	return NewNames(limit, func(name string, _ netip.Addr) router.Direction {
		if strings.HasPrefix(name, "ads.") {
			return router.DirectionDirect
		}
		return router.DirectionTunnel
	})
}

func header(name string, kind dnsmessage.Type, ttl uint32) dnsmessage.ResourceHeader {
	return dnsmessage.ResourceHeader{
		Name:  dnsmessage.MustNewName(name),
		Type:  kind,
		Class: dnsmessage.ClassINET,
		TTL:   ttl,
	}
}

// The address arrives under the CDN name the chain ends at, while the rule is
// about the name it started from.
func TestNameComesFromTheStartOfTheChain(t *testing.T) {
	message := response(t, "www.example.ru.",
		dnsmessage.Resource{
			Header: header("www.example.ru.", dnsmessage.TypeCNAME, 300),
			Body: &dnsmessage.CNAMEResource{
				CNAME: dnsmessage.MustNewName("edge.cdn.example.net."),
			},
		},
		dnsmessage.Resource{
			Header: header("edge.cdn.example.net.", dnsmessage.TypeA, 60),
			Body:   &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}},
		},
	)

	answers := ParseAnswers(message)
	if len(answers) != 1 {
		t.Fatalf("answers = %v", answers)
	}
	if answers[0].Name != "www.example.ru" {
		t.Errorf("name = %q, want www.example.ru", answers[0].Name)
	}
	if answers[0].Address != netip.MustParseAddr("198.51.100.7") {
		t.Errorf("address = %v", answers[0].Address)
	}
}

func TestBothFamiliesAreRead(t *testing.T) {
	message := response(t, "example.ru.",
		dnsmessage.Resource{
			Header: header("example.ru.", dnsmessage.TypeA, 600),
			Body:   &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}},
		},
		dnsmessage.Resource{
			Header: header("example.ru.", dnsmessage.TypeAAAA, 600),
			Body: &dnsmessage.AAAAResource{
				AAAA: netip.MustParseAddr("2001:db8::a").As16(),
			},
		},
	)

	answers := ParseAnswers(message)
	if len(answers) != 2 {
		t.Fatalf("answers = %v", answers)
	}
	if answers[1].Address != netip.MustParseAddr("2001:db8::a") {
		t.Errorf("the AAAA record was not read: %v", answers[1])
	}
}

// A response with nothing to route on, or cut in half, adds nothing to the map.
func TestAnswersWithNothingInThemAreEmptyRatherThanWrong(t *testing.T) {
	empty := response(t, "example.ru.")
	if answers := ParseAnswers(empty); len(answers) != 0 {
		t.Errorf("an empty answer produced %v", answers)
	}

	full := response(t, "example.ru.", dnsmessage.Resource{
		Header: header("example.ru.", dnsmessage.TypeA, 600),
		Body:   &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}},
	})
	if answers := ParseAnswers(full[:len(full)-6]); len(answers) != 0 {
		t.Errorf("a truncated answer produced %v", answers)
	}
	if answers := ParseAnswers([]byte{0x00}); len(answers) != 0 {
		t.Errorf("rubbish produced %v", answers)
	}
}

func TestAQueryIsNotObserved(t *testing.T) {
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{})
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	err := builder.Question(dnsmessage.Question{
		Name:  dnsmessage.MustNewName("example.ru."),
		Type:  dnsmessage.TypeA,
		Class: dnsmessage.ClassINET,
	})
	if err != nil {
		t.Fatal(err)
	}
	query, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	if answers := ParseAnswers(query); len(answers) != 0 {
		t.Errorf("a query produced %v", answers)
	}
}

func TestANameExpiresWithItsLifetime(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	names := newNames(8)
	names.now = func() time.Time { return now }

	address := netip.MustParseAddr("198.51.100.7")
	names.Observe(names.Network(), []Observation{seen("example.ru", address, time.Minute)})
	if name, ok := names.Lookup(address); !ok || name != "example.ru" {
		t.Fatalf("lookup = %q, %v", name, ok)
	}

	now = now.Add(dnswire.MinimumLifetime + time.Second)
	if _, ok := names.Lookup(address); ok {
		t.Error("an expired name was answered with")
	}
	if names.Expire(); names.Len() != 0 {
		t.Errorf("the map still holds %d entries", names.Len())
	}
}

func TestAShorterAnswerDoesNotCutShortTheNameAlreadyPromised(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	names := newNames(8)
	names.now = func() time.Time { return now }

	address := netip.MustParseAddr("198.51.100.7")
	names.Observe(names.Network(), []Observation{seen("example.ru", address, dnswire.MaximumLifetime)})
	now = now.Add(time.Minute)
	names.Observe(names.Network(), []Observation{seen("cdn.example.ru", address, 30*time.Second)})

	now = now.Add(dnswire.MinimumLifetime + time.Second)
	if _, ok := names.Lookup(address); !ok {
		t.Error("the shorter answer cut short the name the first one promised")
	}
}

func TestTheOldestNameIsEvictedWhenFull(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	names := newNames(2)
	names.now = func() time.Time { return now }

	for index, address := range []string{"198.51.100.1", "198.51.100.2"} {
		names.Observe(names.Network(), []Observation{
			seen("example.ru", netip.MustParseAddr(address), time.Hour),
		})
		now = now.Add(time.Duration(index+1) * time.Second)
	}
	// Touching the first one makes the second the least recently used.
	names.Lookup(netip.MustParseAddr("198.51.100.1"))
	now = now.Add(time.Second)

	names.Observe(names.Network(), []Observation{
		seen("example.ru", netip.MustParseAddr("198.51.100.3"), time.Hour),
	})

	if _, ok := names.Lookup(netip.MustParseAddr("198.51.100.2")); ok {
		t.Error("the least recently used name survived")
	}
	if _, ok := names.Lookup(netip.MustParseAddr("198.51.100.1")); !ok {
		t.Error("the recently used name was evicted")
	}
}

func TestAnAddressWithTwoNamesThatDisagreeIsContested(t *testing.T) {
	address := netip.MustParseAddr("198.51.100.7")
	names := newNames(8)

	names.Observe(names.Network(), []Observation{seen("example.ru", address, time.Hour)})
	if name, ok := names.Lookup(address); !ok || name != "example.ru" {
		t.Fatalf("the first name = %q, %v", name, ok)
	}

	names.Observe(names.Network(), []Observation{
		seen("ads.example.net", address, time.Hour),
	})
	if name, ok := names.Lookup(address); ok {
		t.Errorf("a contested address answered with %q", name)
	}
	if names.Contested() != 1 {
		t.Errorf("contested = %d, want 1", names.Contested())
	}
}

func TestTwoNamesThatAgreeKeepTheFastPath(t *testing.T) {
	address := netip.MustParseAddr("198.51.100.7")
	names := newNames(8)

	names.Observe(names.Network(), []Observation{
		seen("example.ru", address, time.Hour),
		seen("other.example.ru", address, time.Hour),
	})

	if _, ok := names.Lookup(address); !ok {
		t.Error("an address both rules agree about was given up on")
	}
	if names.Contested() != 0 {
		t.Errorf("contested = %d, want 0", names.Contested())
	}
}

// An entry that left the map by any way out, not only Expire, must leave the count too.
func TestAContestedAddressLeavesTheCountWithItsEntry(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	address := netip.MustParseAddr("198.51.100.7")
	contested := []Observation{
		seen("example.ru", address, time.Minute),
		seen("ads.example.net", address, time.Minute),
	}

	names := newNames(8)
	names.now = func() time.Time { return now }
	names.Observe(names.Network(), contested)
	if names.Contested() != 1 {
		t.Fatalf("contested = %d, want 1", names.Contested())
	}

	now = now.Add(dnswire.MinimumLifetime + time.Second)
	names.Expire()
	if names.Contested() != 0 || names.Len() != 0 {
		t.Errorf("after expiry: contested = %d, entries = %d", names.Contested(), names.Len())
	}

	names.Observe(names.Network(), contested)
	names.Clear()
	if names.Contested() != 0 {
		t.Errorf("after clearing: contested = %d", names.Contested())
	}
}

func TestClearForgetsEverything(t *testing.T) {
	names := newNames(8)
	names.Observe(names.Network(), []Observation{
		seen("example.ru", netip.MustParseAddr("198.51.100.7"), time.Hour),
	})

	names.Clear()
	if names.Len() != 0 {
		t.Errorf("the map still holds %d entries", names.Len())
	}
}

// answerA is the record a test needs most often: one address under one name.
func answerA(t *testing.T, name string, address string) dnsmessage.Resource {
	t.Helper()
	return dnsmessage.Resource{
		Header: header(name, dnsmessage.TypeA, 600),
		Body:   &dnsmessage.AResource{A: netip.MustParseAddr(address).As4()},
	}
}
