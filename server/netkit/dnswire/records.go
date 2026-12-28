package dnswire

import (
	"net/netip"
	"strings"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

// rootName is the owner of the OPT pseudo-record, which is always the root.
var rootName = dnsmessage.MustNewName(".")

// Query asks about one kind of record under [name], with or without the root
// label, under [id]. A [payloadSize] above zero is advertised with EDNS(0), so
// an upstream that honours it does not cut a datagram answer to 512 bytes.
func Query(id uint16, name string, kind dnsmessage.Type, payloadSize uint16) ([]byte, error) {
	if !strings.HasSuffix(name, ".") {
		name += "."
	}
	asked, err := dnsmessage.NewName(name)
	if err != nil {
		return nil, err
	}
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: id, RecursionDesired: true})
	builder.EnableCompression()
	if err = builder.StartQuestions(); err != nil {
		return nil, err
	}
	if err = builder.Question(dnsmessage.Question{Name: asked, Type: kind, Class: dnsmessage.ClassINET}); err != nil {
		return nil, err
	}
	if payloadSize > 0 {
		if err = builder.StartAdditionals(); err != nil {
			return nil, err
		}
		if err = builder.OPTResource(dnsmessage.ResourceHeader{
			Name:  rootName,
			Type:  dnsmessage.TypeOPT,
			Class: dnsmessage.Class(payloadSize),
		}, dnsmessage.OPTResource{}); err != nil {
			return nil, err
		}
	}
	return builder.Finish()
}

// Record is one address an answer carried, and how long it may be kept.
type Record struct {
	Address netip.Addr
	TTL     time.Duration
}

// AnswerRecords reads the address records of the answer section, whichever name
// they stand under: a CNAME is stepped over, since the resolver followed it. [parser]
// stands past the header. Anything unreadable ends the list with what was read, so a truncated answer is fewer addresses, not none.
func AnswerRecords(parser *dnsmessage.Parser) []Record {
	if err := parser.SkipAllQuestions(); err != nil {
		return nil
	}
	var records []Record
	for {
		header, err := parser.AnswerHeader()
		if err != nil {
			return records
		}
		ttl := time.Duration(header.TTL) * time.Second
		switch header.Type {
		case dnsmessage.TypeA:
			record, err := parser.AResource()
			if err != nil {
				return records
			}
			records = append(records, Record{Address: netip.AddrFrom4(record.A), TTL: ttl})
		case dnsmessage.TypeAAAA:
			record, err := parser.AAAAResource()
			if err != nil {
				return records
			}
			records = append(records, Record{Address: netip.AddrFrom16(record.AAAA), TTL: ttl})
		default:
			if err := parser.SkipAnswer(); err != nil {
				return records
			}
		}
	}
}
