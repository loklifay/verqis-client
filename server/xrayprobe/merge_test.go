package xrayprobe

import (
	"encoding/json"
	"testing"
)

func TestTheSameEntranceAskedTwiceSharesOneOutbound(t *testing.T) {
	merged, tags, _ := merge([][]byte{[]byte(directDocument), []byte(silentDocument), []byte(directDocument)})

	if tags[0] != tags[2] || tags[0] == tags[1] {
		t.Errorf("tags = %v, want the first and the last alike and the middle apart", tags)
	}
	if outbounds := merged["outbounds"].([]any); len(outbounds) != 2 {
		t.Errorf("%d outbounds, want two", len(outbounds))
	}
}

func TestOnlyTheFirstOutboundAndItsHopsAreKept(t *testing.T) {
	document := `{"outbounds": [
  {"protocol": "vless", "tag": "proxy", "proxySettings": {"tag": "hop"}},
  {"protocol": "freedom", "tag": "direct"},
  {"protocol": "freedom", "tag": "hop"}
], "routing": {"rules": []}, "observatory": {}, "policy": {"levels": {}}}`

	merged, tags, failures := merge([][]byte{[]byte(document)})

	if failures[0] != nil {
		t.Fatalf("refused: %v", failures[0])
	}
	encoded, _ := json.Marshal(merged)
	want := `{"outbounds":[{"protocol":"vless","proxySettings":{"tag":"probe0.hop"},"tag":"probe0"},` +
		`{"protocol":"freedom","tag":"probe0.hop"}],"policy":{"levels":{}}}`
	if string(encoded) != want {
		t.Errorf("merged = %s\nwant %s", encoded, want)
	}
	if tags[0] != "probe0" {
		t.Errorf("tag = %q, want probe0", tags[0])
	}
}
