package resolve

import (
	"bytes"
	"context"
	"encoding/binary"
	"net"
	"net/netip"
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

// echConfigs is an ECHConfigList of one draft-13 configuration fronting as
// [front]: what an HTTPS record of a Cloudflare name carries.
func echConfigs(front string) []byte {
	contents := []byte{0x2a, 0x00, 0x20}                   // config id, KEM
	contents = binary.BigEndian.AppendUint16(contents, 32) // public key
	contents = append(contents, make([]byte, 32)...)
	contents = binary.BigEndian.AppendUint16(contents, 4) // one cipher suite
	contents = append(contents, 0x00, 0x01, 0x00, 0x01)
	contents = append(contents, 0x00, byte(len(front))) // maximum name length
	contents = append(contents, front...)
	contents = append(contents, 0x00, 0x00) // no extensions

	config := binary.BigEndian.AppendUint16(nil, 0xfe0d)
	config = binary.BigEndian.AppendUint16(config, uint16(len(contents)))
	config = append(config, contents...)
	return append(binary.BigEndian.AppendUint16(nil, uint16(len(config))), config...)
}

func httpsQuery(t *testing.T, name string, identifier uint16) []byte {
	t.Helper()

	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: identifier, RecursionDesired: true})
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	err := builder.Question(dnsmessage.Question{
		Name:  dnsmessage.MustNewName(name),
		Type:  dnsmessage.TypeHTTPS,
		Class: dnsmessage.ClassINET,
	})
	if err != nil {
		t.Fatal(err)
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return message
}

func httpsAnswer(t *testing.T, name string, identifier uint16, params []dnsmessage.SVCParam) []byte {
	t.Helper()

	asked := dnsmessage.MustNewName(name)
	message := dnsmessage.Message{
		Header: dnsmessage.Header{ID: identifier, Response: true},
		Questions: []dnsmessage.Question{
			{Name: asked, Type: dnsmessage.TypeHTTPS, Class: dnsmessage.ClassINET},
		},
		Answers: []dnsmessage.Resource{{
			Header: dnsmessage.ResourceHeader{Name: asked, Class: dnsmessage.ClassINET, TTL: 300},
			Body: &dnsmessage.HTTPSResource{SVCBResource: dnsmessage.SVCBResource{
				Priority: 1,
				Target:   dnsmessage.MustNewName("."),
				Params:   params,
			}},
		}},
	}
	packed, err := message.Pack()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

// paramsOf reads back the parameters of the one HTTPS record an answer carries.
func paramsOf(t *testing.T, answer []byte) []dnsmessage.SVCParam {
	t.Helper()

	var message dnsmessage.Message
	if err := message.Unpack(answer); err != nil {
		t.Fatalf("the answer is not readable: %v", err)
	}
	if len(message.Answers) != 1 {
		t.Fatalf("the answer carries %d records", len(message.Answers))
	}
	record, ok := message.Answers[0].Body.(*dnsmessage.HTTPSResource)
	if !ok {
		t.Fatalf("the record is %T", message.Answers[0].Body)
	}
	return record.Params
}

func exposing(t *testing.T, replied []byte, exposed bool) *Resolver {
	t.Helper()

	upstream := &stub{reply: func([]byte) []byte { return replied }}
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
		Tunnel: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			return upstream, nil
		},
		Exposed: func(string, []netip.Addr) bool { return exposed },
	})
	if err != nil {
		t.Fatal(err)
	}
	return resolver
}

// rrsigType is DNS type 46, which dnsmessage has no constant for.
const rrsigType dnsmessage.Type = 46

var alpn = dnsmessage.SVCParam{Key: dnsmessage.SVCParamALPN, Value: []byte{2, 'h', '2'}}

func TestABlockedECHIsTakenOutOfAnAnswerForANameLeavingPastTheTunnel(t *testing.T) {
	replied := httpsAnswer(t, "example.ru.", 5, []dnsmessage.SVCParam{
		alpn,
		{Key: dnsmessage.SVCParamECH, Value: echConfigs("cloudflare-ech.com")},
	})
	resolver := exposing(t, replied, true)

	params := paramsOf(t, resolver.Exchange(context.Background(), "udp", httpsQuery(t, "example.ru.", 5)))
	if len(params) != 1 || params[0].Key != dnsmessage.SVCParamALPN {
		t.Errorf("params = %v, want alpn alone", params)
	}
	if resolver.Unwrapped() != 1 {
		t.Errorf("unwrapped = %d, want 1", resolver.Unwrapped())
	}
}

func TestECHIsKeptForANameInsideTheTunnel(t *testing.T) {
	replied := httpsAnswer(t, "example.ru.", 6, []dnsmessage.SVCParam{
		{Key: dnsmessage.SVCParamECH, Value: echConfigs("cloudflare-ech.com")},
	})
	resolver := exposing(t, replied, false)

	if got := resolver.Exchange(context.Background(), "udp", httpsQuery(t, "example.ru.", 6)); string(got) != string(replied) {
		t.Error("an answer for a name inside the tunnel came back changed")
	}
}

func TestTheHintsOfARecordAreAskedAbout(t *testing.T) {
	replied := httpsAnswer(t, "example.ru.", 9, []dnsmessage.SVCParam{
		{Key: dnsmessage.SVCParamIPv4Hint, Value: []byte{104, 21, 32, 39}},
		{Key: dnsmessage.SVCParamECH, Value: echConfigs("cloudflare-ech.com")},
	})
	upstream := &stub{reply: func([]byte) []byte { return replied }}
	var asked []netip.Addr
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
		Tunnel: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			return upstream, nil
		},
		Exposed: func(_ string, hints []netip.Addr) bool {
			asked = hints
			return false
		},
	})
	if err != nil {
		t.Fatal(err)
	}

	resolver.Exchange(context.Background(), "udp", httpsQuery(t, "example.ru.", 9))
	if want := netip.MustParseAddr("104.21.32.39"); len(asked) != 1 || asked[0] != want {
		t.Errorf("hints = %v, want %v", asked, want)
	}
}

// signatureResource is an RRSIG over [covered], with only the type-covered field
// filled in.
func signatureResource(name dnsmessage.Name, covered dnsmessage.Type) dnsmessage.Resource {
	data := make([]byte, 20)
	binary.BigEndian.PutUint16(data, uint16(covered))
	return dnsmessage.Resource{
		Header: dnsmessage.ResourceHeader{Name: name, Type: rrsigType, Class: dnsmessage.ClassINET, TTL: 300},
		Body:   &dnsmessage.UnknownResource{Type: rrsigType, Data: data},
	}
}

func TestTakingECHOutDropsTheAuthenticityItBroke(t *testing.T) {
	asked := dnsmessage.MustNewName("example.ru.")
	message := dnsmessage.Message{
		Header: dnsmessage.Header{ID: 11, Response: true, AuthenticData: true},
		Questions: []dnsmessage.Question{
			{Name: asked, Type: dnsmessage.TypeHTTPS, Class: dnsmessage.ClassINET},
		},
		Answers: []dnsmessage.Resource{
			{
				Header: dnsmessage.ResourceHeader{Name: asked, Class: dnsmessage.ClassINET, TTL: 300},
				Body: &dnsmessage.HTTPSResource{SVCBResource: dnsmessage.SVCBResource{
					Priority: 1,
					Target:   dnsmessage.MustNewName("."),
					Params: []dnsmessage.SVCParam{
						alpn,
						{Key: dnsmessage.SVCParamECH, Value: echConfigs("cloudflare-ech.com")},
					},
				}},
			},
			signatureResource(asked, dnsmessage.TypeHTTPS),
			signatureResource(asked, dnsmessage.TypeA),
		},
	}
	replied, err := message.Pack()
	if err != nil {
		t.Fatal(err)
	}
	resolver := exposing(t, replied, true)

	var back dnsmessage.Message
	if err := back.Unpack(resolver.Exchange(context.Background(), "udp", httpsQuery(t, "example.ru.", 11))); err != nil {
		t.Fatalf("the answer is not readable: %v", err)
	}
	if back.Header.AuthenticData {
		t.Error("the answer still claims authenticity after it was changed")
	}

	covered := map[dnsmessage.Type]bool{}
	for _, resource := range back.Answers {
		if resource.Header.Type == rrsigType {
			covered[dnsmessage.Type(binary.BigEndian.Uint16(resource.Body.(*dnsmessage.UnknownResource).Data))] = true
		}
	}
	if covered[dnsmessage.TypeHTTPS] {
		t.Error("the signature over the rewritten HTTPS record was kept")
	}
	if !covered[dnsmessage.TypeA] {
		t.Error("a signature over another type was dropped")
	}
}

func TestAnECHFrontedByAnotherNameIsKept(t *testing.T) {
	replied := httpsAnswer(t, "example.ru.", 7, []dnsmessage.SVCParam{
		{Key: dnsmessage.SVCParamECH, Value: echConfigs("ech.example.net")},
	})
	resolver := exposing(t, replied, true)

	if got := resolver.Exchange(context.Background(), "udp", httpsQuery(t, "example.ru.", 7)); string(got) != string(replied) {
		t.Error("an ECH the network does not block was taken out")
	}
}

// joined is one ECHConfigList of the configurations of [lists].
func joined(lists ...[]byte) []byte {
	var configs []byte
	for _, list := range lists {
		configs = append(configs, list[2:]...)
	}
	return append(binary.BigEndian.AppendUint16(nil, uint16(len(configs))), configs...)
}

func TestOnlyTheBlockedConfigurationOfAMixedListIsTakenOut(t *testing.T) {
	other := echConfigs("ech.example.net")
	replied := httpsAnswer(t, "example.ru.", 9, []dnsmessage.SVCParam{
		{Key: dnsmessage.SVCParamECH, Value: joined(echConfigs("cloudflare-ech.com"), other)},
	})
	resolver := exposing(t, replied, true)

	params := paramsOf(t, resolver.Exchange(context.Background(), "udp", httpsQuery(t, "example.ru.", 9)))
	if len(params) != 1 || params[0].Key != dnsmessage.SVCParamECH || !bytes.Equal(params[0].Value, other) {
		t.Errorf("params = %v, want the other configuration alone", params)
	}
}

// A client ignores a record whose `mandatory` names a key it does not carry.
func TestMandatoryStopsNamingTheTakenKey(t *testing.T) {
	mandatory := []byte{0x00, byte(dnsmessage.SVCParamALPN), 0x00, byte(dnsmessage.SVCParamECH)}
	replied := httpsAnswer(t, "example.ru.", 8, []dnsmessage.SVCParam{
		{Key: dnsmessage.SVCParamMandatory, Value: mandatory},
		alpn,
		{Key: dnsmessage.SVCParamECH, Value: echConfigs("cloudflare-ech.com")},
	})
	resolver := exposing(t, replied, true)

	params := paramsOf(t, resolver.Exchange(context.Background(), "udp", httpsQuery(t, "example.ru.", 8)))
	if len(params) != 2 || params[0].Key != dnsmessage.SVCParamMandatory {
		t.Fatalf("params = %v, want mandatory and alpn", params)
	}
	if want := []byte{0x00, byte(dnsmessage.SVCParamALPN)}; string(params[0].Value) != string(want) {
		t.Errorf("mandatory = %v, want %v", params[0].Value, want)
	}
}

// A stub that sets the checking-disabled flag validates for itself, so it gets
// the signed answer.
func TestAStubValidatingItselfGetsTheSignedAnswer(t *testing.T) {
	replied := httpsAnswer(t, "example.ru.", 9, []dnsmessage.SVCParam{
		{Key: dnsmessage.SVCParamECH, Value: echConfigs("cloudflare-ech.com")},
	})
	resolver := exposing(t, replied, true)

	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: 9, RecursionDesired: true, CheckingDisabled: true})
	builder.EnableCompression()
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	question := dnsmessage.Question{Name: dnsmessage.MustNewName("example.ru."), Type: dnsmessage.TypeHTTPS, Class: dnsmessage.ClassINET}
	if err := builder.Question(question); err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAdditionals(); err != nil {
		t.Fatal(err)
	}
	var options dnsmessage.ResourceHeader
	if err := options.SetEDNS0(1232, dnsmessage.RCodeSuccess, true); err != nil {
		t.Fatal(err)
	}
	if err := builder.OPTResource(options, dnsmessage.OPTResource{}); err != nil {
		t.Fatal(err)
	}
	query, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}

	params := paramsOf(t, resolver.Exchange(context.Background(), "udp", query))
	if len(params) != 1 || params[0].Key != dnsmessage.SVCParamECH {
		t.Errorf("params = %v, want the ECH kept", params)
	}
	if resolver.Unwrapped() != 0 {
		t.Errorf("unwrapped = %d, want 0", resolver.Unwrapped())
	}
}
