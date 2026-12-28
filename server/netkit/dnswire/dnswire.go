// Package dnswire tells the response to a query from anything else that came
// back on its socket, for every side that reads a resolver's answer.
package dnswire

import (
	"strings"

	"golang.org/x/net/dns/dnsmessage"
)

// Answers reports whether [response] is a readable response to [query]: a
// a whole header with the response bit, the query's identifier, opcode and questions
// in order, names compared without case. A truncated response passes.
func Answers(query, response []byte) bool {
	var parser dnsmessage.Parser
	header, err := parser.Start(response)
	return err == nil && Matches(query, header, &parser)
}

// Matches is [Answers] for a response whose [header] the caller has read. [answered]
// stands past the header, and a true answer leaves it past the questions.
func Matches(query []byte, header dnsmessage.Header, answered *dnsmessage.Parser) bool {
	var asked dnsmessage.Parser
	queryHeader, err := asked.Start(query)
	if err != nil || !header.Response || header.ID != queryHeader.ID || header.OpCode != queryHeader.OpCode {
		return false
	}
	questions, err := asked.AllQuestions()
	if err != nil {
		return false
	}
	echoed, err := answered.AllQuestions()
	if err != nil || len(echoed) != len(questions) {
		return false
	}
	for index, question := range questions {
		if !sameQuestion(question, echoed[index]) {
			return false
		}
	}
	return true
}

// Unanswered reports whether [response] says its resolver could not or would
// not answer — SERVFAIL or REFUSED — which another resolver of the same set
// may still do. NXDOMAIN and an empty answer are answers.
func Unanswered(response []byte) bool {
	var parser dnsmessage.Parser
	header, err := parser.Start(response)
	return err == nil && (header.RCode == dnsmessage.RCodeServerFailure || header.RCode == dnsmessage.RCodeRefused)
}

func sameQuestion(asked, echoed dnsmessage.Question) bool {
	return asked.Type == echoed.Type && asked.Class == echoed.Class &&
		strings.EqualFold(asked.Name.String(), echoed.Name.String())
}
