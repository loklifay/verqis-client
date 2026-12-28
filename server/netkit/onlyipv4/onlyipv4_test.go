package onlyipv4

import (
	"bytes"
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

var name = dnsmessage.MustNewName("example.com.")

func query(t *testing.T, kind dnsmessage.Type) []byte {
	t.Helper()
	message := dnsmessage.Message{
		Header:    dnsmessage.Header{ID: 7, RecursionDesired: true},
		Questions: []dnsmessage.Question{{Name: name, Type: kind, Class: dnsmessage.ClassINET}},
	}
	packed, err := message.Pack()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

func header(kind dnsmessage.Type) dnsmessage.ResourceHeader {
	return dnsmessage.ResourceHeader{Name: name, Type: kind, Class: dnsmessage.ClassINET, TTL: 60}
}

func TestAnAAAAQuestionIsAnsweredEmptyAndNoOtherIs(t *testing.T) {
	var answer dnsmessage.Message
	if err := answer.Unpack(Answer(query(t, dnsmessage.TypeAAAA))); err != nil {
		t.Fatal(err)
	}
	if answer.ID != 7 || !answer.Response || answer.RCode != dnsmessage.RCodeSuccess || len(answer.Answers) != 0 {
		t.Errorf("answered %+v, want an empty success", answer)
	}
	for _, kind := range []dnsmessage.Type{dnsmessage.TypeA, dnsmessage.TypeHTTPS} {
		if got := Answer(query(t, kind)); got != nil {
			t.Errorf("%v was answered here", kind)
		}
	}
	if Answer([]byte{1, 2, 3}) != nil {
		t.Error("a torn query was answered")
	}
}

func TestTheWaysToIPv6LeaveAnHTTPSAnswerAndTheRestStays(t *testing.T) {
	record := dnsmessage.HTTPSResource{SVCBResource: dnsmessage.SVCBResource{Priority: 1, Target: dnsmessage.MustNewName(".")}}
	record.SetParam(dnsmessage.SVCParamMandatory, []byte{0, 4, 0, 6})
	record.SetParam(dnsmessage.SVCParamIPv4Hint, []byte{198, 51, 100, 7})
	record.SetParam(dnsmessage.SVCParamIPv6Hint, bytes.Repeat([]byte{0x20}, 16))
	message := dnsmessage.Message{
		Header:  dnsmessage.Header{ID: 7, Response: true, AuthenticData: true},
		Answers: []dnsmessage.Resource{{Header: header(dnsmessage.TypeHTTPS), Body: &record}},
		Additionals: []dnsmessage.Resource{
			{Header: header(dnsmessage.TypeAAAA), Body: &dnsmessage.AAAAResource{AAAA: [16]byte{0x20, 1}}},
			{Header: header(dnsmessage.TypeA), Body: &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}}},
		},
	}
	packed, err := message.Pack()
	if err != nil {
		t.Fatal(err)
	}

	var stripped dnsmessage.Message
	if err := stripped.Unpack(Strip(packed)); err != nil {
		t.Fatal(err)
	}
	left := stripped.Answers[0].Body.(*dnsmessage.HTTPSResource)
	if _, present := left.GetParam(dnsmessage.SVCParamIPv6Hint); present {
		t.Error("the IPv6 hint stayed")
	}
	if _, present := left.GetParam(dnsmessage.SVCParamIPv4Hint); !present {
		t.Error("the IPv4 hint went with it")
	}
	if keys, _ := left.GetParam(dnsmessage.SVCParamMandatory); !bytes.Equal(keys, []byte{0, 4}) {
		t.Errorf("mandatory names %v, want the IPv4 hint alone", keys)
	}
	if len(stripped.Additionals) != 1 || stripped.Additionals[0].Header.Type != dnsmessage.TypeA {
		t.Errorf("beside it stand %v, want the IPv4 address alone", stripped.Additionals)
	}
	if stripped.AuthenticData {
		t.Error("a changed answer still claims to be authentic")
	}
}

func TestAnAnswerWithoutIPv6IsLeftByteForByte(t *testing.T) {
	message := dnsmessage.Message{
		Header:  dnsmessage.Header{ID: 7, Response: true, AuthenticData: true},
		Answers: []dnsmessage.Resource{{Header: header(dnsmessage.TypeA), Body: &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}}}},
	}
	packed, err := message.Pack()
	if err != nil {
		t.Fatal(err)
	}
	for _, answer := range [][]byte{packed, {1, 2, 3}} {
		if got := Strip(answer); !bytes.Equal(got, answer) {
			t.Errorf("%x came back as %x", answer, got)
		}
	}
}
