package dnswire

import (
	"bytes"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

func ttlResponse(t *testing.T, alias, address, authority uint32) []byte {
	t.Helper()
	asked, target := dnsmessage.MustNewName("example.com."), dnsmessage.MustNewName("edge.example.net.")
	header := func(name dnsmessage.Name, kind dnsmessage.Type, ttl uint32) dnsmessage.ResourceHeader {
		return dnsmessage.ResourceHeader{Name: name, Type: kind, Class: dnsmessage.ClassINET, TTL: ttl}
	}
	var option dnsmessage.ResourceHeader
	if err := option.SetEDNS0(1232, dnsmessage.RCodeSuccess, true); err != nil {
		t.Fatal(err)
	}
	option.TTL |= 0x01000000
	packed, err := (&dnsmessage.Message{
		Header:    dnsmessage.Header{Response: true},
		Questions: []dnsmessage.Question{{Name: asked, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET}},
		Answers: []dnsmessage.Resource{
			{Header: header(asked, dnsmessage.TypeCNAME, alias), Body: &dnsmessage.CNAMEResource{CNAME: target}},
			{Header: header(target, dnsmessage.TypeA, address), Body: &dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}}},
		},
		Authorities: []dnsmessage.Resource{{Header: header(target, dnsmessage.TypeNS, authority), Body: &dnsmessage.NSResource{NS: asked}}},
		Additionals: []dnsmessage.Resource{{Header: option, Body: &dnsmessage.OPTResource{}}},
	}).Pack()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

func TestLongTTLsAreCappedAndTheRestOfTheAnswerStays(t *testing.T) {
	got := ttlResponse(t, 3600, 60, 86400)
	CapTTLs(got, 30*time.Minute)
	if want := ttlResponse(t, 1800, 60, 1800); !bytes.Equal(got, want) {
		t.Errorf("the answer is %x, want %x", got, want)
	}
}

func TestAnAnswerCutShortIsCappedAsFarAsItReads(t *testing.T) {
	whole, capped := ttlResponse(t, 3600, 3600, 3600), ttlResponse(t, 1800, 1800, 1800)
	for length := range whole {
		got := bytes.Clone(whole[:length])
		CapTTLs(got, 30*time.Minute)
		for at := range got {
			if got[at] != whole[at] && got[at] != capped[at] {
				t.Fatalf("cut to %d: byte %d is %x", length, at, got[at])
			}
		}
	}
}
