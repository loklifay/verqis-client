package geotable

import (
	"path/filepath"
	"testing"

	"verqis.local/netkit/geotable/geotabletest"
)

func TestACategoryTakesNamesTheWaysTheCoreDoes(t *testing.T) {
	table := geotabletest.Sites(map[string][]geotabletest.Domain{
		"VIDEO": {
			{Type: domainName, Value: "exact.example"},
			{Type: domainZone, Value: "Zone.example"},
			{Type: domainKeyword, Value: "videohost"},
			{Type: domainRegex, Value: `^r\d+\.cdn\.example$`},
			{Type: domainZone, Value: "ads.example", Attributes: []string{"ads"}},
			{Type: domainZone, Value: "both.example", Attributes: []string{"ads", "cn"}},
		},
		"OTHER": {{Type: domainZone, Value: "other.example"}},
	})
	found, err := Categories(table, []string{"video", "video@ads", "video@ads@cn", "absent"})
	if err != nil {
		t.Fatal(err)
	}

	for _, test := range []struct {
		code, name string
		want       bool
	}{
		{"video", "exact.example", true},
		{"video", "www.exact.example", false},
		{"video", "zone.example", true},
		{"video", "a.b.zone.example", true},
		{"video", "notzone.example", false},
		{"video", "eu.videohosting.net", true},
		{"video", "r12.cdn.example", true},
		{"video", "r.cdn.example", false},
		{"video", "x.ads.example", true},
		{"video", "other.example", false},
		{"video@ads", "x.ads.example", true},
		{"video@ads", "zone.example", false},
		{"video@ads@cn", "both.example", true},
		{"video@ads@cn", "ads.example", false},
		{"absent", "zone.example", false},
	} {
		if got := found[test.code].Holds(test.name); got != test.want {
			t.Errorf("%s takes %s: %v, want %v", test.code, test.name, got, test.want)
		}
	}
}

func TestATableThatIsNoTableIsAnError(t *testing.T) {
	whole := geotabletest.Sites(map[string][]geotabletest.Domain{"VIDEO": {{Type: domainZone, Value: "zone.example"}}})
	if _, err := Categories(whole[:len(whole)-3], []string{"video"}); err == nil {
		t.Error("a truncated table was read")
	}
	if _, err := LoadCategories(filepath.Join(t.TempDir(), "geosite.dat"), []string{"video"}); err == nil {
		t.Error("a table that is not there was read")
	}
}
