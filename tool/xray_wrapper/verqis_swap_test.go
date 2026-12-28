// Copied into xray by tool/xray_sources.dart.
package xray

import (
	"context"
	"errors"
	"io"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/app/outbound"
	managers "github.com/xtls/xray-core/app/proxyman/outbound"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

const verqisSwapDocument = `{
  "routing": {"rules": [{"type": "field", "ip": ["10.0.0.0/8"], "outboundTag": "direct"}]},
  "outbounds": [
    {"tag": "proxy", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}},
    {"tag": "direct", "protocol": "freedom"},
    {"tag": "spare", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}}
  ]
}`

func verqisStartCore(t *testing.T, document string) outbound.Manager {
	t.Helper()
	decoded, err := serial.DecodeJSONConfig(strings.NewReader(document))
	if err != nil {
		t.Fatal(err)
	}
	config, err := decoded.Build()
	if err != nil {
		t.Fatal(err)
	}
	instance, err := core.New(config)
	if err != nil {
		t.Fatal(err)
	}
	if err := instance.Start(); err != nil {
		t.Fatal(err)
	}
	coreServer = instance
	t.Cleanup(func() {
		_ = instance.Close()
		coreServer = nil
	})
	return instance.Outbound
}

func verqisHandlers(manager outbound.Manager) map[string]outbound.Handler {
	return map[string]outbound.Handler{
		"proxy":   manager.GetHandler("proxy"),
		"direct":  manager.GetHandler("direct"),
		"spare":   manager.GetHandler("spare"),
		"default": manager.GetDefaultHandler(),
	}
}

func verqisUnchanged(t *testing.T, manager outbound.Manager, before map[string]outbound.Handler) {
	t.Helper()
	for name, handler := range verqisHandlers(manager) {
		if handler != before[name] {
			t.Errorf("the %s handler was replaced", name)
		}
	}
}

func TestVerqisSwapReplacesOnlyTheChangedOutbounds(t *testing.T) {
	manager := verqisStartCore(t, verqisSwapDocument)
	before := verqisHandlers(manager)
	next := strings.Replace(verqisSwapDocument, `"tag": "proxy", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}`,
		`"tag": "proxy", "protocol": "freedom", "settings": {"domainStrategy": "UseIPv4"}`, 1)
	next = strings.Replace(next, `"tag": "spare", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}`,
		`"tag": "spare", "protocol": "freedom", "settings": {"domainStrategy": "UseIPv6"}`, 1)

	swapped, dropped, err := SwapOutbounds([]byte(verqisSwapDocument), []byte(next))
	if err != nil {
		t.Fatal(err)
	}
	if swapped != 2 {
		t.Fatalf("%d outbounds were swapped", swapped)
	}
	if dropped {
		t.Error("outbounds dialling a connection per flow dropped flows")
	}

	after := verqisHandlers(manager)
	if after["proxy"] == nil || after["proxy"] == before["proxy"] {
		t.Fatal("the proxy handler was not replaced")
	}
	if after["spare"] == nil || after["spare"] == before["spare"] {
		t.Fatal("the spare handler was not replaced")
	}
	if after["direct"] != before["direct"] {
		t.Fatal("the unchanged handler was replaced")
	}
	if after["default"] != after["proxy"] {
		t.Fatalf("the default handler is %v, not the first outbound", after["default"])
	}
}

func TestVerqisSwapRefusesADocumentChangedBeyondItsOutbounds(t *testing.T) {
	manager := verqisStartCore(t, verqisSwapDocument)
	before := verqisHandlers(manager)
	changes := map[string]string{
		"routing": strings.Replace(verqisSwapDocument, "10.0.0.0/8", "172.16.0.0/12", 1),
		"tag":     strings.Replace(verqisSwapDocument, `"tag": "spare"`, `"tag": "other"`, 1),
		"count":   strings.Replace(verqisSwapDocument, `{"tag": "direct", "protocol": "freedom"},`, "", 1),
		"proxy and routing": strings.Replace(
			strings.Replace(verqisSwapDocument, "10.0.0.0/8", "172.16.0.0/12", 1),
			`"domainStrategy": "AsIs"`, `"domainStrategy": "UseIPv4"`, 1),
	}
	for name, next := range changes {
		if _, _, err := SwapOutbounds([]byte(verqisSwapDocument), []byte(next)); !errors.Is(err, ErrBeyondOutbounds) {
			t.Errorf("a change of %s answered %v", name, err)
		}
	}
	verqisUnchanged(t, manager, before)
}

func TestVerqisSwapThatDoesNotBuildChangesNothing(t *testing.T) {
	manager := verqisStartCore(t, verqisSwapDocument)
	before := verqisHandlers(manager)
	next := strings.Replace(verqisSwapDocument, `"tag": "proxy", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}`,
		`"tag": "proxy", "protocol": "freedom", "settings": {"domainStrategy": "UseIPv4"}`, 1)
	next = strings.Replace(next, `"tag": "spare", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}`,
		`"tag": "spare", "protocol": "freedom", "settings": {"domainStrategy": "Bogus"}`, 1)

	_, _, err := SwapOutbounds([]byte(verqisSwapDocument), []byte(next))

	if err == nil || errors.Is(err, ErrBeyondOutbounds) {
		t.Fatalf("a document that does not build answered %v", err)
	}
	verqisUnchanged(t, manager, before)
}

func TestVerqisSwapMovesATagBetweenAProxyAndTheNetworkHere(t *testing.T) {
	manager := verqisStartCore(t, verqisSwapDocument)
	for _, protocol := range []string{"blackhole", "freedom"} {
		running := verqisSwapDocument
		next := strings.Replace(running, `"tag": "spare", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}`,
			`"tag": "spare", "protocol": "`+protocol+`"`, 1)
		before := manager.GetHandler("spare")

		if _, _, err := SwapOutbounds([]byte(running), []byte(next)); err != nil {
			t.Fatalf("%s: %v", protocol, err)
		}

		if after := manager.GetHandler("spare"); after == nil || after == before {
			t.Errorf("%s did not take the place of the spare handler", protocol)
		}
		if _, _, err := SwapOutbounds([]byte(next), []byte(running)); err != nil {
			t.Fatalf("back from %s: %v", protocol, err)
		}
	}
}

func TestVerqisAFlowOutlivesTheSwapOfItsOutbound(t *testing.T) {
	document := strings.Replace(verqisSwapDocument, `"domainStrategy": "AsIs"}`,
		`"domainStrategy": "AsIs", "firewall": [{"action": "allow"}]}`, 1)
	manager := verqisStartCore(t, document)
	replaced, ok := manager.GetHandler("proxy").(*managers.Handler)
	if !ok {
		t.Fatal("the outbound is not the core's handler")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	flow, err := core.Dial(session.SetForcedOutboundTagToContext(ctx, "proxy"), coreServer,
		xnet.TCPDestination(xnet.LocalHostIP, xnet.Port(verqisEcho(t))))
	if err != nil {
		t.Fatal(err)
	}
	echoes := func(word string) {
		t.Helper()
		if _, err := io.WriteString(flow, word); err != nil {
			t.Fatal(err)
		}
		answer := make([]byte, len(word))
		if _, err := io.ReadFull(flow, answer); err != nil || string(answer) != word {
			t.Fatalf("%q came back, %v", answer, err)
		}
	}
	echoes("before")

	next := strings.Replace(document, `"domainStrategy": "AsIs"`, `"domainStrategy": "UseIPv4"`, 1)
	if _, dropped, err := SwapOutbounds([]byte(document), []byte(next)); err != nil || dropped {
		t.Fatalf("dropped %v, %v", dropped, err)
	}

	echoes("after")
	if replaced.Ctx.Err() != nil {
		t.Error("the replaced outbound closed under its flow")
	}
	_ = flow.Close()
	select {
	case <-replaced.Ctx.Done():
	case <-time.After(5 * time.Second):
		t.Error("the replaced outbound outlived its last flow")
	}
}
