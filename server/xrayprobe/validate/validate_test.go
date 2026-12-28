package validate

import "testing"

func TestADocumentTheCoreBuildsIsTaken(t *testing.T) {
	if rejection := Document([]byte(`{"outbounds": [{"protocol": "freedom", "tag": "proxy"}]}`)); rejection != nil {
		t.Fatalf("rejected %+v, want nothing", *rejection)
	}
}

func TestTheFirstPartTheCoreRefusesIsNamed(t *testing.T) {
	const badOutbound = `{"protocol": "freedom", "tag": "proxy", "settings": {"redirect": 5}}`
	const badRouting = `"routing": {"rules": [{"port": "https", "outboundTag": "proxy"}]}`
	for name, test := range map[string]struct {
		document string
		section  string
		tag      string
	}{
		"an outbound by its tag":               {`{"outbounds": [{"protocol": "freedom", "tag": "direct"}, ` + badOutbound + `]}`, "outbounds", "proxy"},
		"the routing ahead of an outbound":     {`{"outbounds": [` + badOutbound + `], ` + badRouting + `}`, "routing", ""},
		"the earlier of two outbounds":         {`{"outbounds": [` + badOutbound + `, {"protocol": "bogus", "tag": "spare"}]}`, "outbounds", "proxy"},
		"a section of the wrong type":          {`{"outbounds": [` + badOutbound + `], "policy": {"levels": "none"}}`, "policy", ""},
		"a document that is not JSON":          {`{"outbounds": [`, "document", ""},
		"an inbound only the whole build sees": {`{"inbounds": [{"protocol": "bogus", "port": 1080}]}`, "document", ""},
	} {
		t.Run(name, func(t *testing.T) {
			rejection := Document([]byte(test.document))
			if rejection == nil {
				t.Fatal("taken, want a rejection")
			}
			if rejection.Section != test.section || rejection.Tag != test.tag {
				t.Errorf("rejected %q/%q, want %q/%q", rejection.Section, rejection.Tag, test.section, test.tag)
			}
			if rejection.Message == "" {
				t.Error("the core's words were lost")
			}
		})
	}
}
