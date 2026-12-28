package ech

import (
	"encoding/binary"
	"net/netip"

	"golang.org/x/net/dns/dnsmessage"
)

// The rewrite of an answer read with dnsmessage, shared by the router's
// resolver and the copy of xray-core, which reads its DNS the same way.

// BlockedFront is the outer name every ECH configuration Cloudflare hands out carries. A Russian TSPU drops a hello
// with the ECH extension and this name together, towards Cloudflare's addresses, and other fronts pass (Niere et al.,
// FOCI 2025). The name is the trigger, so it is the one thing matched.
const BlockedFront = "cloudflare-ech.com"

// Unwrap takes the configurations that front as [BlockedFront] out of every HTTPS record whose flows [exposed] says
// leave past the tunnel (a name in the open a strategy can cut, a hello with ECH the box drops whatever is done to it)
// and reports whether anything was taken. [exposed] gets the hinted addresses. Anything unreadable comes back untouched.
func Unwrap(answer []byte, exposed func(hints []netip.Addr) bool) ([]byte, bool) {
	var message dnsmessage.Message
	if err := message.Unpack(answer); err != nil {
		return answer, false
	}
	taken := EditHTTPS(&message, func(record *dnsmessage.HTTPSResource) bool {
		configs, present := record.GetParam(dnsmessage.SVCParamECH)
		if !present || !FrontsAs(configs, BlockedFront) || !exposed(hintsOf(record)) {
			return false
		}
		if rest := Without(configs, BlockedFront); rest != nil {
			record.SetParam(dnsmessage.SVCParamECH, rest)
			return true
		}
		return DropParam(record, dnsmessage.SVCParamECH)
	})
	if !taken {
		return answer, false
	}
	packed, err := message.Pack()
	if err != nil {
		return answer, false
	}
	return packed, true
}

// EditHTTPS hands every HTTPS record of [message] to [change] and reports whether any was changed. A changed record is bogus
// to a validating stub and genuine to one trusting AD, so the AD flag and the signature go.
func EditHTTPS(message *dnsmessage.Message, change func(*dnsmessage.HTTPSResource) bool) bool {
	changed := false
	for _, section := range [][]dnsmessage.Resource{message.Answers, message.Additionals} {
		for _, resource := range section {
			if record, ok := resource.Body.(*dnsmessage.HTTPSResource); ok && change(record) {
				changed = true
			}
		}
	}
	if changed {
		message.Header.AuthenticData = false
		message.Answers = withoutHTTPSSignatures(message.Answers)
		message.Additionals = withoutHTTPSSignatures(message.Additionals)
	}
	return changed
}

// rrsigType is DNS type 46, which dnsmessage keeps as an [dnsmessage.UnknownResource].
const rrsigType dnsmessage.Type = 46

// withoutHTTPSSignatures drops the RRSIG records covering HTTPS, whose data was
// rewritten. A signature over any other type still verifies and stays.
func withoutHTTPSSignatures(section []dnsmessage.Resource) []dnsmessage.Resource {
	kept := section[:0:0]
	for _, resource := range section {
		if coversHTTPS(resource) {
			continue
		}
		kept = append(kept, resource)
	}
	return kept
}

// coversHTTPS answers whether a resource is an RRSIG over the HTTPS type, read
// from the first two bytes of its rdata, the signature's type-covered field.
func coversHTTPS(resource dnsmessage.Resource) bool {
	if resource.Header.Type != rrsigType {
		return false
	}
	unknown, ok := resource.Body.(*dnsmessage.UnknownResource)
	if !ok || len(unknown.Data) < 2 {
		return false
	}
	return dnsmessage.Type(binary.BigEndian.Uint16(unknown.Data)) == dnsmessage.TypeHTTPS
}

// hintsOf reads the addresses an HTTPS record suggests for its name.
func hintsOf(record *dnsmessage.HTTPSResource) []netip.Addr {
	var hints []netip.Addr
	if value, ok := record.GetParam(dnsmessage.SVCParamIPv4Hint); ok {
		for index := 0; index+4 <= len(value); index += 4 {
			hints = append(hints, netip.AddrFrom4([4]byte(value[index:index+4])))
		}
	}
	if value, ok := record.GetParam(dnsmessage.SVCParamIPv6Hint); ok {
		for index := 0; index+16 <= len(value); index += 16 {
			hints = append(hints, netip.AddrFrom16([16]byte(value[index:index+16])))
		}
	}
	return hints
}

// DropParam takes [key] out of a record and reports whether it was there. It leaves the `mandatory` list too, as a client
// must ignore a record whose list names a key it does not carry.
func DropParam(record *dnsmessage.HTTPSResource, key dnsmessage.SVCParamKey) bool {
	if !record.DeleteParam(key) {
		return false
	}
	keys, ok := record.GetParam(dnsmessage.SVCParamMandatory)
	if !ok {
		return true
	}
	kept := make([]byte, 0, len(keys))
	for index := 0; index+1 < len(keys); index += 2 {
		if dnsmessage.SVCParamKey(binary.BigEndian.Uint16(keys[index:])) != key {
			kept = append(kept, keys[index:index+2]...)
		}
	}
	if len(kept) == 0 {
		record.DeleteParam(dnsmessage.SVCParamMandatory)
	} else {
		record.SetParam(dnsmessage.SVCParamMandatory, kept)
	}
	return true
}

// ValidatesItself answers whether a query asks with DO and CD: a stub that
// checks the signatures itself throws a rewritten answer away whole, the name
// with it, so it is given the signed one.
func ValidatesItself(query []byte) bool {
	var parser dnsmessage.Parser
	header, err := parser.Start(query)
	if err != nil || !header.CheckingDisabled {
		return false
	}
	if parser.SkipAllQuestions() != nil || parser.SkipAllAnswers() != nil || parser.SkipAllAuthorities() != nil {
		return false
	}
	for {
		resource, err := parser.AdditionalHeader()
		if err != nil {
			return false
		}
		if resource.Type == dnsmessage.TypeOPT {
			return resource.DNSSECAllowed()
		}
		if parser.SkipAdditional() != nil {
			return false
		}
	}
}
