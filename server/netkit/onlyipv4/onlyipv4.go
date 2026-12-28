// Package onlyipv4 keeps the addresses of IPv6 out of what a stub is told about a name. It is
// for a name a rule sends into a tunnel that carries IPv4 alone: where the system lets IPv6 past
// the tunnel, such an address would lead the name's flows around the rule.
package onlyipv4

import (
	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/ech"
)

// Answer is the response to an AAAA [query]: the name exists and has no such address, which
// sends the asking program to IPv4 at once. Nil for a question of any other type.
func Answer(query []byte) []byte {
	var parser dnsmessage.Parser
	if _, err := parser.Start(query); err != nil {
		return nil
	}
	if question, err := parser.Question(); err != nil || question.Type != dnsmessage.TypeAAAA {
		return nil
	}
	return dnswire.Respond(query, func(*dnsmessage.Builder, dnsmessage.Question) error { return nil })
}

// Strip takes the IPv6 hints of the HTTPS records and the IPv6 addresses beside them out of
// [answer]: a browser connects to either without asking for AAAA (RFC 9460 §5.2, §7.3).
// An answer with neither, or one not readable, comes back as it is.
func Strip(answer []byte) []byte {
	var message dnsmessage.Message
	if err := message.Unpack(answer); err != nil {
		return answer
	}
	taken := ech.EditHTTPS(&message, func(record *dnsmessage.HTTPSResource) bool {
		return ech.DropParam(record, dnsmessage.SVCParamIPv6Hint)
	})
	for _, section := range []*[]dnsmessage.Resource{&message.Answers, &message.Additionals} {
		kept := (*section)[:0:0]
		for _, resource := range *section {
			if resource.Header.Type != dnsmessage.TypeAAAA {
				kept = append(kept, resource)
			}
		}
		if len(kept) < len(*section) {
			*section = kept
			taken = true
		}
	}
	if !taken {
		return answer
	}
	message.Header.AuthenticData = false
	packed, err := message.Pack()
	if err != nil {
		return answer
	}
	return packed
}
