// Copied into xray by tool/xray_sources.dart.
package xray

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"

	"github.com/xtls/xray-core/app/proxyman"
	commlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/proxy/tun"
)

type verqisLog struct {
	mu    sync.Mutex
	lines []string
}

func (l *verqisLog) Handle(message commlog.Message) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.lines = append(l.lines, message.String())
}

const verqisFakeDNSDocument = `{
  "dns": {"servers": ["fakedns", "1.1.1.1"]},
  "fakeDns": [{"ipPool": "198.18.0.0/15", "poolSize": 65535}],
  "inbounds": [{
    "protocol": "tun",
    "tag": "socks-in",
    "sniffing": {"enabled": true, "destOverride": ["http", "tls", "fakedns"], "routeOnly": true}
  }],
  "outbounds": [{"protocol": "freedom", "tag": "direct"}],
  "routing": {"rules": [{"type": "field", "inboundTag": ["socks-in"], "outboundTag": "direct"}]}
}`

func TestVerqisTunSniffingIsSeenByTheFakeDNSCheck(t *testing.T) {
	log := &verqisLog{}
	commlog.RegisterHandler(log)

	path := filepath.Join(t.TempDir(), "config.json")
	if err := os.WriteFile(path, []byte(verqisFakeDNSDocument), 0o600); err != nil {
		t.Fatal(err)
	}
	config, err := loadOnTun(path, 1280)
	if err != nil {
		t.Fatal(err)
	}

	log.mu.Lock()
	for _, line := range log.lines {
		if strings.Contains(line, "FakeDNS") {
			t.Errorf("the core warned of the sniffing it was given: %s", line)
		}
	}
	log.mu.Unlock()

	if len(config.Inbound) != 1 || config.Inbound[0].Tag != "socks-in" {
		t.Fatalf("the inbounds are %v, not the tun one alone", config.Inbound)
	}
	proxy, err := config.Inbound[0].ProxySettings.GetInstance()
	if err != nil {
		t.Fatal(err)
	}
	if _, isTun := proxy.(*tun.Config); !isTun {
		t.Fatalf("the inbound in the tun's place is a %T", proxy)
	}
	receiver, err := config.Inbound[0].ReceiverSettings.GetInstance()
	if err != nil {
		t.Fatal(err)
	}
	settings, isReceiver := receiver.(*proxyman.ReceiverConfig)
	if !isReceiver {
		t.Fatalf("the tun inbound is received by a %T", receiver)
	}
	sniffing := settings.GetSniffingSettings()
	if !slices.Contains(sniffing.GetDestinationOverride(), "fakedns") {
		t.Fatalf("the tun inbound sniffs %v", sniffing.GetDestinationOverride())
	}
}
