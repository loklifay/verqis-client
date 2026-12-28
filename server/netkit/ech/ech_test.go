package ech

import (
	"bytes"
	"encoding/binary"
	"net/netip"
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

const front = "cloudflare-ech.com"

func contentsFronting(name string) []byte {
	contents := []byte{0x2a, 0x00, 0x20}                   // config id, KEM
	contents = binary.BigEndian.AppendUint16(contents, 32) // public key
	contents = append(contents, make([]byte, 32)...)
	contents = binary.BigEndian.AppendUint16(contents, 4) // one cipher suite
	contents = append(contents, 0x00, 0x01, 0x00, 0x01)
	contents = append(contents, 0x00, byte(len(name))) // maximum name length
	contents = append(contents, name...)
	return append(contents, 0x00, 0x00) // no extensions
}

func config(version uint16, contents []byte) []byte {
	config := binary.BigEndian.AppendUint16(nil, version)
	config = binary.BigEndian.AppendUint16(config, uint16(len(contents)))
	return append(config, contents...)
}

func list(configs ...[]byte) []byte {
	var joined []byte
	for _, config := range configs {
		joined = append(joined, config...)
	}
	return append(binary.BigEndian.AppendUint16(nil, uint16(len(joined))), joined...)
}

func TestTheFrontIsFoundWhereverItStands(t *testing.T) {
	ours := config(draft13, contentsFronting(front))
	other := config(draft13, contentsFronting("example.com"))
	unknown := config(0xfe0e, contentsFronting(front))
	whole := list(other, ours)

	cases := []struct {
		name string
		list []byte
		want bool
	}{
		{"the only configuration", list(ours), true},
		{"after another name", whole, true},
		{"in another case", list(config(draft13, contentsFronting("Cloudflare-ECH.com"))), true},
		{"another name alone", list(other), false},
		{"another version", list(unknown), false},
		{"after a version skipped by its length", list(unknown, ours), true},
		{"a list length past its end", append(binary.BigEndian.AppendUint16(nil, 0xffff), ours...), true},
		{"a list length short of the configuration", append(binary.BigEndian.AppendUint16(nil, 3), ours...), false},
		{"cut inside the name", whole[:len(whole)-4], false},
		{"cut inside the key", list(ours)[:20], false},
		{"empty", nil, false},
		{"a length alone", []byte{0x00}, false},
	}
	for _, c := range cases {
		if got := FrontsAs(c.list, front); got != c.want {
			t.Errorf("%s: fronts as %v, want %v", c.name, got, c.want)
		}
	}
}

// Only the configurations under the front go: the rest of a mixed list still
// protects the name, and a list with nothing else, or one that cannot be read
// to its end, is no list at all.
func TestOnlyTheConfigurationsUnderTheFrontAreTakenOut(t *testing.T) {
	ours := config(draft13, contentsFronting(front))
	other := config(draft13, contentsFronting("example.com"))
	unknown := config(0xfe0e, contentsFronting(front))

	cases := []struct {
		name string
		list []byte
		want []byte
	}{
		{"another name kept", list(other, ours), list(other)},
		{"another version kept", list(ours, unknown), list(unknown)},
		{"nothing to take", list(other), list(other)},
		{"nothing left", list(ours, ours), nil},
		{"a list length past its end", append(binary.BigEndian.AppendUint16(nil, 0xffff), other...), nil},
		{"cut inside a configuration", list(other, ours)[:len(list(other, ours))-4], nil},
		{"empty", nil, nil},
	}
	for _, c := range cases {
		if got := Without(c.list, front); !bytes.Equal(got, c.want) {
			t.Errorf("%s: left %x, want %x", c.name, got, c.want)
		}
	}
}

func TestContentsTooShortForTheirFieldsHaveNoName(t *testing.T) {
	whole := contentsFronting(front)
	for cut := range len(whole) - 2 {
		if name, ok := publicName(whole[:cut]); ok && name == front {
			t.Errorf("cut at %d still read the whole name", cut)
		}
	}
}

func FuzzFrontsAs(f *testing.F) {
	f.Add(list(config(draft13, contentsFronting(front))))
	f.Add(list(config(0xfe0e, contentsFronting(front)), config(draft13, contentsFronting("a"))))
	f.Add([]byte{0xff, 0xff, 0xfe, 0x0d, 0xff, 0xff})
	f.Fuzz(func(t *testing.T, list []byte) {
		FrontsAs(list, front)
		if rest := Without(list, front); FrontsAs(rest, front) {
			t.Errorf("%x still fronts as %s", rest, front)
		}
	})
}

func httpsAnswer(f *testing.F, params []dnsmessage.SVCParam) []byte {
	f.Helper()
	name := dnsmessage.MustNewName("example.com.")
	packed, err := (&dnsmessage.Message{
		Header:    dnsmessage.Header{ID: 1, Response: true, AuthenticData: true},
		Questions: []dnsmessage.Question{{Name: name, Type: dnsmessage.TypeHTTPS, Class: dnsmessage.ClassINET}},
		Answers: []dnsmessage.Resource{{
			Header: dnsmessage.ResourceHeader{Name: name, Type: dnsmessage.TypeHTTPS, Class: dnsmessage.ClassINET, TTL: 300},
			Body:   &dnsmessage.HTTPSResource{SVCBResource: dnsmessage.SVCBResource{Priority: 1, Target: name, Params: params}},
		}},
	}).Pack()
	if err != nil {
		f.Fatal(err)
	}
	return packed
}

func FuzzUnwrap(f *testing.F) {
	fronted := list(config(draft13, contentsFronting(front)))
	mixed := list(config(draft13, contentsFronting(front)), config(draft13, contentsFronting("a")))
	f.Add(httpsAnswer(f, []dnsmessage.SVCParam{
		{Key: dnsmessage.SVCParamMandatory, Value: []byte{0x00, 0x05}},
		{Key: dnsmessage.SVCParamIPv4Hint, Value: []byte{198, 51, 100, 7}},
		{Key: dnsmessage.SVCParamECH, Value: fronted},
	}))
	f.Add(httpsAnswer(f, []dnsmessage.SVCParam{{Key: dnsmessage.SVCParamECH, Value: mixed}}))
	f.Fuzz(func(t *testing.T, answer []byte) {
		unwrapped, taken := Unwrap(answer, func([]netip.Addr) bool { return true })
		if !taken {
			if !bytes.Equal(unwrapped, answer) {
				t.Fatalf("nothing was taken, yet the answer changed")
			}
			return
		}
		var message dnsmessage.Message
		if err := message.Unpack(unwrapped); err != nil {
			t.Fatalf("the rewritten answer does not read: %v", err)
		}
		if message.Header.AuthenticData {
			t.Errorf("a rewritten answer still claims AD")
		}
		for _, section := range [][]dnsmessage.Resource{message.Answers, message.Additionals} {
			for _, resource := range section {
				record, ok := resource.Body.(*dnsmessage.HTTPSResource)
				if !ok {
					continue
				}
				if configs, present := record.GetParam(dnsmessage.SVCParamECH); present && FrontsAs(configs, front) {
					t.Errorf("an ECH under %s is left in %x", front, unwrapped)
				}
			}
		}
	})
}
