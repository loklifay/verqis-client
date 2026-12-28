// Copied into xray by tool/xray_sources.dart.
package xray

import (
	"reflect"
	"testing"

	"github.com/xtls/xray-core/common/net"
)

func TestVerqisAProcessIsNamedByThePackageTheNamerGives(t *testing.T) {
	var asked []any
	SetProcessNamer(func(network, sourceIP string, sourcePort uint16, targetIP string, targetPort uint16) string {
		asked = []any{network, sourceIP, sourcePort, targetIP, targetPort}
		return "org.example.browser"
	})
	t.Cleanup(func() { SetProcessNamer(nil) })

	pid, name, path, err := findProcess("tcp", "10.8.1.2", 40000, "198.51.100.7", 443)

	if err != nil || pid != 0 || name != "org.example.browser" || path != "" {
		t.Fatalf("found %d %q %q %v", pid, name, path, err)
	}
	if want := []any{"tcp", "10.8.1.2", uint16(40000), "198.51.100.7", uint16(443)}; !reflect.DeepEqual(asked, want) {
		t.Errorf("the namer was asked %v", asked)
	}
}

func TestVerqisAFlowNobodyNamesMatchesNoProcessQuietly(t *testing.T) {
	if _, _, _, err := findProcess("udp", "10.8.1.2", 40000, "198.51.100.7", 443); err != net.ErrNotLocal {
		t.Errorf("without a namer: %v", err)
	}

	SetProcessNamer(func(string, string, uint16, string, uint16) string { return "" })
	t.Cleanup(func() { SetProcessNamer(nil) })

	if _, name, _, err := findProcess("udp", "10.8.1.2", 40000, "198.51.100.7", 443); err != net.ErrNotLocal || name != "" {
		t.Errorf("an unnamed owner: %q %v", name, err)
	}
}
