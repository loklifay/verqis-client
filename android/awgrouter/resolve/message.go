package resolve

import (
	"math/rand/v2"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/netkit/dnswire"
)

// ednsPayloadSize is advertised with every query so an upstream does not cut a
// UDP answer to 512 bytes. 1232 is the DNS-flag-day figure that avoids IP fragmentation.
const ednsPayloadSize = 1232

// Query asks about one kind of record under [name]. The identifier is random per
// query, so [dnswire.Answers] can match the answer.
func Query(name string, kind dnsmessage.Type) ([]byte, error) {
	return dnswire.Query(uint16(rand.UintN(1<<16)), name, kind, ednsPayloadSize)
}

// widened is [query] offering a datagram of [ednsPayloadSize], and whether its
// OPT record had to be added, nil when the query offered as much already.
func widened(query []byte) (wider []byte, addedOption bool) {
	var message dnsmessage.Message
	if err := message.Unpack(query); err != nil {
		return nil, false
	}
	offered := false
	for index, resource := range message.Additionals {
		if resource.Header.Type != dnsmessage.TypeOPT {
			continue
		}
		if int(resource.Header.Class) >= ednsPayloadSize {
			return nil, false
		}
		message.Additionals[index].Header.Class = dnsmessage.Class(ednsPayloadSize)
		offered = true
	}
	if !offered {
		var header dnsmessage.ResourceHeader
		if err := header.SetEDNS0(ednsPayloadSize, dnsmessage.RCodeSuccess, false); err != nil {
			return nil, false
		}
		message.Additionals = append(message.Additionals, dnsmessage.Resource{Header: header, Body: &dnsmessage.OPTResource{}})
		addedOption = true
	}
	wider, err := message.Pack()
	if err != nil {
		return nil, false
	}
	return wider, addedOption
}

type Record = dnswire.Record

// Records reads the name that was asked and the addresses a successful response
// carries, as [dnswire.AnswerRecords] reads them.
func Records(response []byte) (string, []Record) {
	var parser dnsmessage.Parser
	header, err := parser.Start(response)
	if err != nil || !header.Response || header.RCode != dnsmessage.RCodeSuccess {
		return "", nil
	}
	question, err := parser.Question()
	if err != nil {
		return "", nil
	}
	return question.Name.String(), dnswire.AnswerRecords(&parser)
}
