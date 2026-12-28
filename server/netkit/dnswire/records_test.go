package dnswire

import (
	"net/netip"
	"slices"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

func TestAQueryAdvertisesEDNSOnlyWhenAskedTo(t *testing.T) {
	for _, size := range []uint16{0, 1232} {
		query, err := Query(0x1234, "example.com", dnsmessage.TypeAAAA, size)
		if err != nil {
			t.Fatal(err)
		}
		var message dnsmessage.Message
		if err := message.Unpack(query); err != nil {
			t.Fatal(err)
		}
		if message.ID != 0x1234 || !message.RecursionDesired || len(message.Questions) != 1 ||
			message.Questions[0].Name.String() != "example.com." || message.Questions[0].Type != dnsmessage.TypeAAAA {
			t.Errorf("size %d: query %+v", size, message)
		}
		if advertised := len(message.Additionals) > 0; advertised != (size > 0) {
			t.Errorf("size %d: an OPT record = %v", size, advertised)
		}
		if size > 0 && message.Additionals[0].Header.Class != dnsmessage.Class(size) {
			t.Errorf("advertised %d, want %d", message.Additionals[0].Header.Class, size)
		}
	}
}

func TestTheAddressesAfterAChainAreReadAndATruncatedOneKeepsWhatCame(t *testing.T) {
	asked := dnsmessage.MustNewName("example.com.")
	header := func(kind dnsmessage.Type, ttl uint32) dnsmessage.ResourceHeader {
		return dnsmessage.ResourceHeader{Name: asked, Type: kind, Class: dnsmessage.ClassINET, TTL: ttl}
	}
	packed, err := (&dnsmessage.Message{
		Header:    dnsmessage.Header{ID: 1, Response: true},
		Questions: []dnsmessage.Question{{Name: asked, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET}},
		Answers: []dnsmessage.Resource{
			{Header: header(dnsmessage.TypeCNAME, 60), Body: &dnsmessage.CNAMEResource{CNAME: dnsmessage.MustNewName("cdn.example.net.")}},
			{Header: header(dnsmessage.TypeA, 60), Body: &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}}},
			{Header: header(dnsmessage.TypeAAAA, 30), Body: &dnsmessage.AAAAResource{AAAA: netip.MustParseAddr("2001:db8::7").As16()}},
		},
	}).Pack()
	if err != nil {
		t.Fatal(err)
	}
	want := []Record{
		{Address: netip.MustParseAddr("198.51.100.7"), TTL: time.Minute},
		{Address: netip.MustParseAddr("2001:db8::7"), TTL: 30 * time.Second},
	}

	var parser dnsmessage.Parser
	if _, err := parser.Start(packed); err != nil {
		t.Fatal(err)
	}
	if got := AnswerRecords(&parser); !slices.Equal(got, want) {
		t.Errorf("records = %v, want %v", got, want)
	}

	var cut dnsmessage.Parser
	if _, err := cut.Start(packed[:len(packed)-4]); err != nil {
		t.Fatal(err)
	}
	if got := AnswerRecords(&cut); !slices.Equal(got, want[:1]) {
		t.Errorf("records of a cut answer = %v, want %v", got, want[:1])
	}
}

func TestTheParserThatMatchedTheQuestionReadsTheRecords(t *testing.T) {
	query, err := Query(7, "Example.com", dnsmessage.TypeA, 0)
	if err != nil {
		t.Fatal(err)
	}
	asked := dnsmessage.MustNewName("example.COM.")
	packed, err := (&dnsmessage.Message{
		Header:    dnsmessage.Header{ID: 7, Response: true, Truncated: true, RCode: dnsmessage.RCodeNameError},
		Questions: []dnsmessage.Question{{Name: asked, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET}},
		Answers: []dnsmessage.Resource{{
			Header: dnsmessage.ResourceHeader{Name: asked, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET, TTL: 60},
			Body:   &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}},
		}},
	}).Pack()
	if err != nil {
		t.Fatal(err)
	}

	var parser dnsmessage.Parser
	header, err := parser.Start(packed)
	if err != nil {
		t.Fatal(err)
	}
	if !Matches(query, header, &parser) {
		t.Fatal("the response did not match its query")
	}
	want := []Record{{Address: netip.MustParseAddr("198.51.100.7"), TTL: time.Minute}}
	if got := AnswerRecords(&parser); !slices.Equal(got, want) {
		t.Errorf("records = %v, want %v", got, want)
	}
}

func FuzzAnswerRecords(f *testing.F) {
	asked := dnsmessage.MustNewName("example.com.")
	header := func(kind dnsmessage.Type) dnsmessage.ResourceHeader {
		return dnsmessage.ResourceHeader{Name: asked, Type: kind, Class: dnsmessage.ClassINET, TTL: 60}
	}
	packed, err := (&dnsmessage.Message{
		Header:    dnsmessage.Header{ID: 1, Response: true},
		Questions: []dnsmessage.Question{{Name: asked, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET}},
		Answers: []dnsmessage.Resource{
			{Header: header(dnsmessage.TypeCNAME), Body: &dnsmessage.CNAMEResource{CNAME: dnsmessage.MustNewName("cdn.example.net.")}},
			{Header: header(dnsmessage.TypeA), Body: &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}}},
			{Header: header(dnsmessage.TypeAAAA), Body: &dnsmessage.AAAAResource{AAAA: netip.MustParseAddr("2001:db8::7").As16()}},
		},
	}).Pack()
	if err != nil {
		f.Fatal(err)
	}
	f.Add(packed)
	f.Add(packed[:len(packed)-4])
	f.Fuzz(func(t *testing.T, response []byte) {
		Unanswered(response)
		Answers(response, response)
		var parser dnsmessage.Parser
		if _, err := parser.Start(response); err != nil {
			return
		}
		for _, record := range AnswerRecords(&parser) {
			if !record.Address.IsValid() || record.TTL < 0 {
				t.Fatalf("read %+v", record)
			}
		}
	})
}
