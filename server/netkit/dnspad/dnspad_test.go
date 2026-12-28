package dnspad

import (
	"bytes"
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

func query(t testing.TB, name string, option *dnsmessage.OPTResource) []byte {
	t.Helper()
	message := dnsmessage.Message{
		Header: dnsmessage.Header{ID: 0x1234, RecursionDesired: true},
		Questions: []dnsmessage.Question{{
			Name:  dnsmessage.MustNewName(name),
			Type:  dnsmessage.TypeA,
			Class: dnsmessage.ClassINET,
		}},
	}
	if option != nil {
		var header dnsmessage.ResourceHeader
		if err := header.SetEDNS0(4096, dnsmessage.RCodeSuccess, true); err != nil {
			t.Fatal(err)
		}
		message.Additionals = []dnsmessage.Resource{{Header: header, Body: option}}
	}
	packed, err := message.Pack()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

func unpacked(t testing.TB, packed []byte) dnsmessage.Message {
	t.Helper()
	var message dnsmessage.Message
	if err := message.Unpack(packed); err != nil {
		t.Fatal(err)
	}
	return message
}

func paddingOf(message dnsmessage.Message) (int, bool) {
	_, body := optionOf(message.Additionals)
	if body == nil {
		return 0, false
	}
	for _, option := range body.Options {
		if option.Code == optionPadding {
			return len(option.Data), true
		}
	}
	return 0, false
}

func TestNamesOfDifferentLengthsLeaveTheSameLength(t *testing.T) {
	short, _, err := Query(query(t, "a.io.", nil))
	if err != nil {
		t.Fatal(err)
	}
	long, _, err := Query(query(t, "a-much-longer-name.example.org.", nil))
	if err != nil {
		t.Fatal(err)
	}
	if len(short) != Block || len(long) != Block {
		t.Fatalf("padded to %d and %d, want %d both", len(short), len(long), Block)
	}
}

func TestALengthOnTheBoundaryIsNotPaddedFurther(t *testing.T) {
	once, _, err := Query(query(t, "example.com.", nil))
	if err != nil {
		t.Fatal(err)
	}
	twice, added, err := Query(once)
	if err != nil {
		t.Fatal(err)
	}
	if added || len(twice) != len(once) {
		t.Fatalf("padded again to %d (added %v), want %d unchanged", len(twice), added, len(once))
	}
}

func TestTheStubsOwnOptionIsKept(t *testing.T) {
	cookie := dnsmessage.Option{Code: 10, Data: []byte{1, 2, 3, 4, 5, 6, 7, 8}}
	stale := dnsmessage.Option{Code: optionPadding, Data: make([]byte, 300)}
	padded, added, err := Query(query(t, "example.com.", &dnsmessage.OPTResource{
		Options: []dnsmessage.Option{cookie, stale},
	}))
	if err != nil {
		t.Fatal(err)
	}
	if added {
		t.Fatal("an OPT record was added beside the stub's own")
	}
	message := unpacked(t, padded)
	if len(padded)%Block != 0 {
		t.Fatalf("padded to %d, not a multiple of %d", len(padded), Block)
	}
	_, body := optionOf(message.Additionals)
	if body.Options[0].Code != cookie.Code || !bytes.Equal(body.Options[0].Data, cookie.Data) {
		t.Fatalf("options %v, want the cookie first", body.Options)
	}
	if size, _ := paddingOf(message); size >= len(stale.Data) {
		t.Fatalf("the stub's padding of %d was kept as %d", len(stale.Data), size)
	}
	if !message.Additionals[0].Header.DNSSECAllowed() {
		t.Fatal("the stub's DO bit was lost")
	}
}

func answerTo(t *testing.T, asked []byte) []byte {
	t.Helper()
	message := unpacked(t, asked)
	message.Header.Response = true
	message.Answers = []dnsmessage.Resource{{
		Header: dnsmessage.ResourceHeader{
			Name:  message.Questions[0].Name,
			Type:  dnsmessage.TypeA,
			Class: dnsmessage.ClassINET,
			TTL:   60,
		},
		Body: &dnsmessage.AResource{A: [4]byte{192, 0, 2, 1}},
	}}
	packed, err := message.Pack()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

func TestAStubThatSentNoOptionGetsNoneBack(t *testing.T) {
	padded, added, err := Query(query(t, "example.com.", nil))
	if err != nil {
		t.Fatal(err)
	}
	if !added {
		t.Fatal("no OPT record was reported added")
	}
	answer, err := Answer(answerTo(t, padded), added)
	if err != nil {
		t.Fatal(err)
	}
	message := unpacked(t, answer)
	if len(message.Additionals) != 0 {
		t.Fatalf("additionals %v, want none", message.Additionals)
	}
	if len(message.Answers) != 1 {
		t.Fatalf("answers %v, want the one record", message.Answers)
	}
}

func TestTheAnswerKeepsTheStubsOptionWithoutPadding(t *testing.T) {
	padded, added, err := Query(query(t, "example.com.", &dnsmessage.OPTResource{}))
	if err != nil {
		t.Fatal(err)
	}
	answer, err := Answer(answerTo(t, padded), added)
	if err != nil {
		t.Fatal(err)
	}
	message := unpacked(t, answer)
	if len(message.Additionals) != 1 {
		t.Fatalf("additionals %v, want the stub's OPT", message.Additionals)
	}
	if _, padded := paddingOf(message); padded {
		t.Fatal("the padding reached the stub")
	}
}

func TestAnAnswerWithNothingToTakeOutIsReturnedAsItCame(t *testing.T) {
	plain := answerTo(t, query(t, "example.com.", &dnsmessage.OPTResource{}))
	answer, err := Answer(plain, false)
	if err != nil {
		t.Fatal(err)
	}
	if &answer[0] != &plain[0] {
		t.Fatal("an answer without padding was packed again")
	}
}

func FuzzPadding(f *testing.F) {
	f.Add(query(f, "example.com.", nil))
	f.Add(query(f, "a.very.long.name.of.many.labels.example.com.", &dnsmessage.OPTResource{}))
	f.Add(query(f, "example.com.", &dnsmessage.OPTResource{Options: []dnsmessage.Option{{Code: optionPadding, Data: make([]byte, 40)}}}))
	f.Fuzz(func(t *testing.T, message []byte) {
		padded, addedOption, err := Query(message)
		if err != nil {
			return
		}
		if len(padded)%Block != 0 {
			t.Fatalf("padded to %d bytes, not a multiple of %d", len(padded), Block)
		}
		back, err := Answer(padded, addedOption)
		if err != nil {
			t.Fatalf("the padded message does not read back: %v", err)
		}
		if _, padded := paddingOf(unpacked(t, back)); padded {
			t.Fatalf("padding is left in %x", back)
		}
	})
}
