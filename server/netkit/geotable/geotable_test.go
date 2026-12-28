package geotable

import (
	"testing"

	"verqis.local/netkit/geotable/geotabletest"
)

func TestOnlyTheCountriesAskedAreRead(t *testing.T) {
	data := geotabletest.Table(map[string][]string{
		"RU": {"5.8.0.0/16"},
		"CN": {"1.2.4.0/24"},
	})

	found, err := Countries(data, map[string]bool{"ru": true})

	if err != nil {
		t.Fatalf("read: %v", err)
	}
	if len(found) != 1 || len(found["ru"]) != 1 {
		t.Errorf("read %v, want the one range of ru", found)
	}
}

func TestNothingAskedReadsNothing(t *testing.T) {
	found, err := Countries([]byte{0xff}, nil)

	if err != nil || len(found) != 0 {
		t.Errorf("read %v, %v from a table nobody asked about", found, err)
	}
}
