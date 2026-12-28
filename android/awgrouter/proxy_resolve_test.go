package awgrouter

import (
	"net/netip"
	"slices"
	"testing"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/netkit/dnswire"

	"verqis-awg-router/resolve"
)

func answerWith(t *testing.T, name string, records ...dnsmessage.ResourceBody) []byte {
	t.Helper()
	asked, err := dnsmessage.NewName(name + ".")
	if err != nil {
		t.Fatalf("the name would not encode: %v", err)
	}
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{Response: true})
	if err = builder.StartQuestions(); err != nil {
		t.Fatalf("questions: %v", err)
	}
	if err = builder.Question(dnsmessage.Question{
		Name:  asked,
		Type:  dnsmessage.TypeA,
		Class: dnsmessage.ClassINET,
	}); err != nil {
		t.Fatalf("question: %v", err)
	}
	if err = builder.StartAnswers(); err != nil {
		t.Fatalf("answers: %v", err)
	}
	for _, record := range records {
		header := dnsmessage.ResourceHeader{
			Name:  asked,
			Class: dnsmessage.ClassINET,
			TTL:   60,
		}
		switch record := record.(type) {
		case *dnsmessage.AResource:
			header.Type = dnsmessage.TypeA
			if err = builder.AResource(header, *record); err != nil {
				t.Fatalf("A: %v", err)
			}
		case *dnsmessage.AAAAResource:
			header.Type = dnsmessage.TypeAAAA
			if err = builder.AAAAResource(header, *record); err != nil {
				t.Fatalf("AAAA: %v", err)
			}
		case *dnsmessage.CNAMEResource:
			header.Type = dnsmessage.TypeCNAME
			if err = builder.CNAMEResource(header, *record); err != nil {
				t.Fatalf("CNAME: %v", err)
			}
		}
	}
	encoded, err := builder.Finish()
	if err != nil {
		t.Fatalf("the answer would not encode: %v", err)
	}
	return encoded
}

func TestEveryAddressIsReadOutOfTheAnswerInItsOrder(t *testing.T) {
	answer := answerWith(t, "example.com",
		&dnsmessage.AResource{A: [4]byte{93, 184, 216, 34}},
		&dnsmessage.AResource{A: [4]byte{93, 184, 216, 35}},
	)

	addresses := addressesIn(answer, dnsmessage.TypeA)
	want := []netip.Addr{netip.AddrFrom4([4]byte{93, 184, 216, 34}), netip.AddrFrom4([4]byte{93, 184, 216, 35})}
	if !slices.Equal(addresses, want) {
		t.Errorf("addresses = %v, want %v", addresses, want)
	}
}

// The records before the addresses are stepped over, not chased.
func TestARecordOfAnotherKindIsSteppedOver(t *testing.T) {
	target, err := dnsmessage.NewName("cdn.example.net.")
	if err != nil {
		t.Fatalf("the name would not encode: %v", err)
	}
	answer := answerWith(t, "example.com",
		&dnsmessage.CNAMEResource{CNAME: target},
		&dnsmessage.AResource{A: [4]byte{10, 0, 0, 7}},
	)

	addresses := addressesIn(answer, dnsmessage.TypeA)
	if !slices.Equal(addresses, []netip.Addr{netip.AddrFrom4([4]byte{10, 0, 0, 7})}) {
		t.Errorf("addresses = %v, want the address after the chain", addresses)
	}
}

func TestAnAnswerWithoutTheKindAskedYieldsNothing(t *testing.T) {
	answer := answerWith(t, "example.com", &dnsmessage.AResource{A: [4]byte{10, 0, 0, 7}})

	if addresses := addressesIn(answer, dnsmessage.TypeAAAA); len(addresses) != 0 {
		t.Errorf("an answer with no AAAA was read as %v", addresses)
	}
}

// The identifier is drawn per query so that an answer to another one is told apart.
func TestAnAnswerToAnotherQuestionIsNotTheAddress(t *testing.T) {
	query, err := resolve.Query("example.com", dnsmessage.TypeA)
	if err != nil {
		t.Fatalf("the query was not built: %v", err)
	}
	answer := answerWith(t, "example.com", &dnsmessage.AResource{A: [4]byte{93, 184, 216, 34}})

	elsewhere := append([]byte(nil), answer...)
	elsewhere[0] = query[0] ^ 0xFF
	elsewhere[1] = query[1] ^ 0xFF

	if dnswire.Answers(query, elsewhere) {
		t.Error("an answer carrying another identifier was taken for this one")
	}
	if dnswire.Answers(query, query[:2]) {
		t.Error("two bytes of the identifier were taken for an answer")
	}

	mine := append([]byte(nil), answer...)
	mine[0], mine[1] = query[0], query[1]
	if !dnswire.Answers(query, mine) {
		t.Error("the answer to this very query was turned away")
	}
}
