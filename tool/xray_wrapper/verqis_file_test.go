// Copied into xray by tool/xray_sources.dart.
package xray

import (
	"os"
	"path/filepath"
	"testing"
)

func TestVerqisTheCoreIsRaisedFromTheDocumentAtThePath(t *testing.T) {
	directory := t.TempDir()
	path := filepath.Join(directory, "config.json")
	document := []byte(`{"log": {"loglevel": "none"}, "outbounds": [{"tag": "from-file", "protocol": "freedom"}]}`)
	if err := os.WriteFile(path, document, 0o600); err != nil {
		t.Fatal(err)
	}

	if err := RunXrayShaped(directory, path, 0, document); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = StopXray() })

	if Running() == nil {
		t.Error("no core runs")
	}
}
