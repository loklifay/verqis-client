package dnswire

import "golang.org/x/net/dns/dnsmessage"

const payloadSize = 1232

// Respond is the whole response to [query] written here, with the records [fill] adds and
// no error code. Nil for anything but one plain question, or when [fill] answers an error.
func Respond(query []byte, fill func(*dnsmessage.Builder, dnsmessage.Question) error) []byte {
	var parser dnsmessage.Parser
	header, err := parser.Start(query)
	if err != nil || header.Response || header.OpCode != 0 {
		return nil
	}
	question, err := parser.Question()
	if err != nil {
		return nil
	}
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{
		ID:                 header.ID,
		Response:           true,
		RecursionDesired:   header.RecursionDesired,
		RecursionAvailable: true,
		CheckingDisabled:   header.CheckingDisabled,
	})
	builder.EnableCompression()
	if builder.StartQuestions() != nil || builder.Question(question) != nil || builder.StartAnswers() != nil ||
		fill(&builder, question) != nil {
		return nil
	}
	// A stub that offered EDNS and got none back takes the resolver for one without it.
	if offered, dnssec := edns(&parser); offered {
		var option dnsmessage.ResourceHeader
		if option.SetEDNS0(payloadSize, dnsmessage.RCodeSuccess, dnssec) != nil ||
			builder.StartAdditionals() != nil ||
			builder.OPTResource(option, dnsmessage.OPTResource{}) != nil {
			return nil
		}
	}
	answer, err := builder.Finish()
	if err != nil {
		return nil
	}
	return answer
}

// edns reads whether the rest of a query offers EDNS and asks for signatures.
func edns(parser *dnsmessage.Parser) (offered, dnssec bool) {
	if parser.SkipAllQuestions() != nil || parser.SkipAllAnswers() != nil || parser.SkipAllAuthorities() != nil {
		return false, false
	}
	for {
		header, err := parser.AdditionalHeader()
		if err != nil {
			return false, false
		}
		if header.Type == dnsmessage.TypeOPT {
			return true, header.DNSSECAllowed()
		}
		if parser.SkipAdditional() != nil {
			return false, false
		}
	}
}
