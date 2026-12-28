package resolve

import (
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

func TestAQueryCarriesTheNameAndTheKindAsked(t *testing.T) {
	for _, name := range []string{"example.com", "example.com."} {
		query, err := Query(name, dnsmessage.TypeAAAA)
		if err != nil {
			t.Fatalf("%s: the query would not encode: %v", name, err)
		}

		var parser dnsmessage.Parser
		if _, err = parser.Start(query); err != nil {
			t.Fatalf("%s: the query would not parse: %v", name, err)
		}
		question, err := parser.Question()
		if err != nil {
			t.Fatalf("%s: no question in the query: %v", name, err)
		}
		if question.Name.String() != "example.com." {
			t.Errorf("%s: name = %q, want the fully qualified one", name, question.Name.String())
		}
		if question.Type != dnsmessage.TypeAAAA {
			t.Errorf("%s: type = %v, want AAAA", name, question.Type)
		}
	}
}

// EDNS0 keeps an upstream from cutting a UDP answer to 512 bytes.
func TestAQueryAdvertisesEDNS0(t *testing.T) {
	query, err := Query("example.com", dnsmessage.TypeA)
	if err != nil {
		t.Fatalf("the query would not encode: %v", err)
	}
	var message dnsmessage.Message
	if err = message.Unpack(query); err != nil {
		t.Fatalf("the query would not parse: %v", err)
	}
	if len(message.Additionals) != 1 {
		t.Fatalf("additionals = %d, want one OPT record", len(message.Additionals))
	}
	additional := message.Additionals[0]
	if _, ok := additional.Body.(*dnsmessage.OPTResource); !ok {
		t.Fatalf("the additional is %T, not an OPT record", additional.Body)
	}
	if size := additional.Header.Class; size != dnsmessage.Class(ednsPayloadSize) {
		t.Errorf("advertised UDP payload size = %d, want %d", size, ednsPayloadSize)
	}
}

func TestAFailedResponseCarriesNoRecords(t *testing.T) {
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{
		Response: true,
		RCode:    dnsmessage.RCodeServerFailure,
	})
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	if err := builder.Question(dnsmessage.Question{
		Name:  dnsmessage.MustNewName("example.com."),
		Type:  dnsmessage.TypeA,
		Class: dnsmessage.ClassINET,
	}); err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAnswers(); err != nil {
		t.Fatal(err)
	}
	if err := builder.AResource(dnsmessage.ResourceHeader{
		Name:  dnsmessage.MustNewName("example.com."),
		Class: dnsmessage.ClassINET,
		TTL:   60,
	}, dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}}); err != nil {
		t.Fatal(err)
	}
	response, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}

	if _, records := Records(response); len(records) != 0 {
		t.Errorf("a failed response yielded %v", records)
	}
}
