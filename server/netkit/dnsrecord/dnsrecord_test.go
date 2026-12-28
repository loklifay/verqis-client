package dnsrecord

import (
	"encoding/json"
	"net/netip"
	"os"
	"slices"
	"testing"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnswire"
)

func asked(t *testing.T, records Records, name string, kind dnsmessage.Type, payloadSize uint16) *dnsmessage.Message {
	t.Helper()
	query, err := dnswire.Query(0x1234, name, kind, payloadSize)
	if err != nil {
		t.Fatal(err)
	}
	packed := records.Answer(query)
	if packed == nil {
		return nil
	}
	if !dnswire.Answers(query, packed) {
		t.Errorf("%s: the response does not answer the question", name)
	}
	var message dnsmessage.Message
	if err := message.Unpack(packed); err != nil {
		t.Fatal(err)
	}
	return &message
}

func addressesOf(t *testing.T, message *dnsmessage.Message) []string {
	t.Helper()
	found := []string{}
	for _, answer := range message.Answers {
		if answer.Header.TTL != TTL {
			t.Errorf("a lifetime of %d, want %d", answer.Header.TTL, TTL)
		}
		switch body := answer.Body.(type) {
		case *dnsmessage.AResource:
			found = append(found, netip.AddrFrom4(body.A).String())
		case *dnsmessage.AAAAResource:
			found = append(found, netip.AddrFrom16(body.AAAA).String())
		default:
			t.Errorf("an answer of %v", answer.Header.Type)
		}
	}
	return found
}

func TestARecordAnswersItsNameAndNothingElse(t *testing.T) {
	records := New([]Record{
		{Name: "API.stand.example.", IPv4: "192.0.2.40", IPv6: "2001:db8::40"},
		{Name: "db.stand.example", IPv4: "192.0.2.41"},
		{Name: "six.stand.example", IPv6: "2001:db8::42"},
	})
	for _, check := range []struct {
		name string
		kind dnsmessage.Type
		want []string
	}{
		{"api.stand.example", dnsmessage.TypeA, []string{"192.0.2.40"}},
		{"Api.Stand.Example.", dnsmessage.TypeAAAA, []string{"2001:db8::40"}},
		{"db.stand.example", dnsmessage.TypeA, []string{"192.0.2.41"}},
		{"db.stand.example", dnsmessage.TypeAAAA, []string{}},
		{"six.stand.example", dnsmessage.TypeA, []string{}},
		{"api.stand.example", typeHTTPS, []string{}},
		{"api.stand.example", typeSVCB, []string{}},
		{"_8443._https.api.stand.example", typeHTTPS, []string{}},
		{"api.stand.example", dnsmessage.TypeTXT, []string{}},
		{"api.stand.example", dnsmessage.TypeALL, []string{}},
		{"stand.example", dnsmessage.TypeA, nil},
		{"v2.api.stand.example", dnsmessage.TypeA, nil},
		{"_acme-challenge.api.stand.example", dnsmessage.TypeTXT, nil},
	} {
		message := asked(t, records, check.name, check.kind, 0)
		if message == nil {
			if check.want != nil {
				t.Errorf("%s %v went unanswered", check.name, check.kind)
			}
			continue
		}
		if message.RCode != dnsmessage.RCodeSuccess {
			t.Errorf("%s %v answered %v", check.name, check.kind, message.RCode)
		}
		if got := addressesOf(t, message); check.want == nil || !slices.Equal(got, check.want) {
			t.Errorf("%s %v answered %v, want %v", check.name, check.kind, got, check.want)
		}
	}
}

func TestAnAnswerOffersEDNSOnlyToWhoOfferedIt(t *testing.T) {
	records := New([]Record{{Name: "api.stand.example", IPv4: "192.0.2.40"}})
	for _, size := range []uint16{0, 4096} {
		message := asked(t, records, "api.stand.example", dnsmessage.TypeA, size)
		if offered := len(message.Additionals) > 0; offered != (size > 0) {
			t.Errorf("size %d: an OPT record = %v", size, offered)
		}
	}
}

func TestARecordThatCannotAnswerIsLeftOut(t *testing.T) {
	if !New(nil).Empty() || !(Records{}).Empty() {
		t.Error("no records are not empty")
	}
	for name, record := range map[string]Record{
		"no name":            {IPv4: "192.0.2.40"},
		"no address":         {Name: "api.stand.example"},
		"families swapped":   {Name: "api.stand.example", IPv4: "2001:db8::40", IPv6: "192.0.2.40"},
		"a mapped address":   {Name: "api.stand.example", IPv6: "::ffff:192.0.2.40"},
		"an address of mDNS": {Name: "printer.local", IPv4: "192.0.2.40"},
	} {
		if !New([]Record{record}).Empty() {
			t.Errorf("%s: the record was kept", name)
		}
	}
}

func TestWhatIsNotAQuestionIsNotAnswered(t *testing.T) {
	records := New([]Record{{Name: "api.stand.example", IPv4: "192.0.2.40"}})
	question := dnsmessage.Question{
		Name: dnsmessage.MustNewName("api.stand.example."), Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET,
	}
	for name, header := range map[string]dnsmessage.Header{
		"a response": {Response: true},
		"an update":  {OpCode: 5},
	} {
		packed, err := (&dnsmessage.Message{Header: header, Questions: []dnsmessage.Question{question}}).Pack()
		if err != nil {
			t.Fatal(err)
		}
		if records.Answer(packed) != nil {
			t.Errorf("%s was answered", name)
		}
	}
	if records.Answer([]byte{1, 2}) != nil {
		t.Error("an unreadable query was answered")
	}
}

// The client refuses the same names by the same table.
func TestReservedNamesAreTheOnesOfTheSharedTable(t *testing.T) {
	encoded, err := os.ReadFile("testdata/reserved_names.json")
	if err != nil {
		t.Fatal(err)
	}
	var table struct{ Reserved, Free []string }
	if err := json.Unmarshal(encoded, &table); err != nil {
		t.Fatal(err)
	}
	for _, name := range table.Reserved {
		if !Reserved(name) {
			t.Errorf("%s is free", name)
		}
	}
	for _, name := range table.Free {
		if Reserved(name) {
			t.Errorf("%s is reserved", name)
		}
	}
}
