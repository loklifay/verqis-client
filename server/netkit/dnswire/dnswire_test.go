package dnswire

import (
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

func message(t *testing.T, header dnsmessage.Header, questions ...dnsmessage.Question) []byte {
	t.Helper()
	packed, err := (&dnsmessage.Message{Header: header, Questions: questions}).Pack()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

func question(name string, kind dnsmessage.Type, class dnsmessage.Class) dnsmessage.Question {
	return dnsmessage.Question{Name: dnsmessage.MustNewName(name), Type: kind, Class: class}
}

func TestOnlyTheResponseToTheQueryAnswersIt(t *testing.T) {
	asked := question("example.com.", dnsmessage.TypeA, dnsmessage.ClassINET)
	query := message(t, dnsmessage.Header{ID: 0x1234, RecursionDesired: true}, asked)
	reply := dnsmessage.Header{ID: 0x1234, Response: true, RecursionDesired: true}

	for _, tc := range []struct {
		name     string
		response []byte
		answers  bool
	}{
		{"the response", message(t, reply, asked), true},
		{"the name in another case", message(t, reply, question("ExAmple.COM.", dnsmessage.TypeA, dnsmessage.ClassINET)), true},
		{"a truncated response", message(t, dnsmessage.Header{ID: 0x1234, Response: true, Truncated: true}, asked), true},
		{"two bytes of the identifier", []byte{0x12, 0x34}, false},
		{"a header alone", message(t, reply), false},
		{"the query sent back", query, false},
		{"another identifier", message(t, dnsmessage.Header{ID: 0x4321, Response: true}, asked), false},
		{"another opcode", message(t, dnsmessage.Header{ID: 0x1234, Response: true, OpCode: 4}, asked), false},
		{"another name", message(t, reply, question("example.net.", dnsmessage.TypeA, dnsmessage.ClassINET)), false},
		{"another type", message(t, reply, question("example.com.", dnsmessage.TypeAAAA, dnsmessage.ClassINET)), false},
		{"another class", message(t, reply, question("example.com.", dnsmessage.TypeA, dnsmessage.ClassCHAOS)), false},
		{"a question too many", message(t, reply, asked, asked), false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if got := Answers(query, tc.response); got != tc.answers {
				t.Errorf("Answers = %v, want %v", got, tc.answers)
			}
		})
	}
}

func TestAnUnreadableQueryIsAnsweredByNothing(t *testing.T) {
	response := message(t, dnsmessage.Header{ID: 1, Response: true},
		question("example.com.", dnsmessage.TypeA, dnsmessage.ClassINET))
	if Answers([]byte{0, 1}, response) {
		t.Error("a response answered a query that could not be read")
	}
}

func TestOnlyAFailureOrARefusalLeavesTheQuestionOpen(t *testing.T) {
	asked := question("example.com.", dnsmessage.TypeA, dnsmessage.ClassINET)
	for _, tc := range []struct {
		code       dnsmessage.RCode
		unanswered bool
	}{
		{dnsmessage.RCodeServerFailure, true},
		{dnsmessage.RCodeRefused, true},
		{dnsmessage.RCodeSuccess, false},
		{dnsmessage.RCodeNameError, false},
	} {
		t.Run(tc.code.String(), func(t *testing.T) {
			response := message(t, dnsmessage.Header{ID: 1, Response: true, RCode: tc.code}, asked)
			if got := Unanswered(response); got != tc.unanswered {
				t.Errorf("Unanswered = %v, want %v", got, tc.unanswered)
			}
		})
	}
}
