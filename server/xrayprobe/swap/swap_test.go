package swap

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/xtls/xray-core/app/outbound"
	"github.com/xtls/xray-core/app/proxyman"
	managers "github.com/xtls/xray-core/app/proxyman/outbound"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

const runningDocument = `{
  "routing": {"rules": [{"type": "field", "ip": ["10.0.0.0/8"], "outboundTag": "direct"}]},
  "outbounds": [
    {"tag": "proxy", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}},
    {"tag": "direct", "protocol": "freedom"},
    {"tag": "spare", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}}
  ]
}`

func raised(t *testing.T, document string) (*core.Instance, outbound.Manager) {
	t.Helper()
	decoded, err := serial.DecodeJSONConfig(strings.NewReader(document))
	if err != nil {
		t.Fatal(err)
	}
	built, err := decoded.Build()
	if err != nil {
		t.Fatal(err)
	}
	instance, err := core.New(built)
	if err != nil {
		t.Fatal(err)
	}
	if err := instance.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = instance.Close() })
	return instance, instance.Outbound
}

func handlersOf(manager outbound.Manager) map[string]outbound.Handler {
	return map[string]outbound.Handler{
		"proxy":   manager.GetHandler("proxy"),
		"direct":  manager.GetHandler("direct"),
		"spare":   manager.GetHandler("spare"),
		"default": manager.GetDefaultHandler(),
	}
}

func assertUnchanged(t *testing.T, manager outbound.Manager, before map[string]outbound.Handler) {
	t.Helper()
	for name, handler := range handlersOf(manager) {
		if handler != before[name] {
			t.Errorf("the %s handler was replaced", name)
		}
	}
}

func withStrategy(document, tag, strategy string) string {
	return strings.Replace(document, `"tag": "`+tag+`", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}`,
		`"tag": "`+tag+`", "protocol": "freedom", "settings": {"domainStrategy": "`+strategy+`"}`, 1)
}

func apply(instance *core.Instance, next string) (int, bool, error) {
	plan, err := Compare([]byte(runningDocument), []byte(next))
	if err != nil {
		return 0, false, err
	}
	return plan.Apply(instance)
}

func TestAPlanReplacesOnlyTheChangedOutbounds(t *testing.T) {
	instance, manager := raised(t, runningDocument)
	before := handlersOf(manager)

	swapped, dropped, err := apply(instance, withStrategy(withStrategy(runningDocument, "proxy", "UseIPv4"), "spare", "UseIPv6"))
	if err != nil || dropped || swapped != 2 {
		t.Fatalf("swapped %d, dropped %v, %v", swapped, dropped, err)
	}

	after := handlersOf(manager)
	if after["proxy"] == nil || after["proxy"] == before["proxy"] {
		t.Error("the proxy handler was not replaced")
	}
	if after["spare"] == nil || after["spare"] == before["spare"] {
		t.Error("the spare handler was not replaced")
	}
	if after["direct"] != before["direct"] {
		t.Error("the unchanged handler was replaced")
	}
	if after["default"] != after["proxy"] {
		t.Errorf("the default handler is %v, not the first outbound", after["default"])
	}
}

func TestTheSameDocumentWrittenOtherwiseReplacesNothing(t *testing.T) {
	instance, manager := raised(t, runningDocument)
	before := handlersOf(manager)

	swapped, dropped, err := apply(instance, strings.ReplaceAll(runningDocument, " ", ""))
	if err != nil || dropped || swapped != 0 {
		t.Fatalf("swapped %d, dropped %v, %v", swapped, dropped, err)
	}
	assertUnchanged(t, manager, before)
}

func TestAChangeBeyondTheOutboundsIsRefused(t *testing.T) {
	const direct, spare = `{"tag": "direct", "protocol": "freedom"}`,
		`{"tag": "spare", "protocol": "freedom", "settings": {"domainStrategy": "AsIs"}}`
	for name, next := range map[string]string{
		"routing":         strings.Replace(runningDocument, "10.0.0.0/8", "172.16.0.0/12", 1),
		"a tag":           strings.Replace(runningDocument, `"tag": "spare"`, `"tag": "other"`, 1),
		"no tag":          strings.Replace(runningDocument, `"tag": "spare", `, "", 1),
		"the count":       strings.Replace(runningDocument, direct+",", "", 1),
		"the order":       strings.NewReplacer(direct, spare, spare, direct).Replace(runningDocument),
		"not a document":  "outbounds",
		"an empty answer": "",
	} {
		if _, err := Compare([]byte(runningDocument), []byte(next)); !errors.Is(err, ErrBeyondOutbounds) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if _, err := Compare(nil, []byte(runningDocument)); !errors.Is(err, ErrBeyondOutbounds) {
		t.Errorf("no running document: %v", err)
	}
}

func TestAnOutboundThatDoesNotBuildChangesNothing(t *testing.T) {
	instance, manager := raised(t, runningDocument)
	before := handlersOf(manager)

	_, _, err := apply(instance, withStrategy(withStrategy(runningDocument, "proxy", "UseIPv4"), "spare", "Bogus"))

	if err == nil || errors.Is(err, ErrBeyondOutbounds) {
		t.Fatalf("a document that does not build answered %v", err)
	}
	assertUnchanged(t, manager, before)
}

// closing is a handler that counts its closes.
type closing struct {
	outbound.Handler
	tag    string
	closed int
}

func (c *closing) Tag() string { return c.tag }

func (c *closing) Start() error { return nil }

func (c *closing) Close() error {
	c.closed++
	return nil
}

// draining is a closing handler that also counts its retirements.
type draining struct {
	closing
	retired int
}

func (d *draining) Retire() { d.retired++ }

// failingManager fails the handler added in the place failing, counted from
// one, by a panic or an error, and takes every other.
type failingManager struct {
	exchanger
	failing int
	panics  bool
	added   int
}

func (m *failingManager) AddHandler(ctx context.Context, handler outbound.Handler) error {
	m.added++
	if m.added == m.failing {
		if m.panics {
			panic("refused")
		}
		return errors.New("refused")
	}
	return m.exchanger.AddHandler(ctx, handler)
}

func managerOf(t *testing.T, handlers []*closing) exchanger {
	t.Helper()
	manager, err := managers.New(context.Background(), &proxyman.OutboundConfig{})
	if err != nil {
		t.Fatal(err)
	}
	for _, handler := range handlers {
		if err := manager.AddHandler(context.Background(), handler); err != nil {
			t.Fatal(err)
		}
	}
	return manager
}

func asHandlers(handlers []*closing) []outbound.Handler {
	answer := make([]outbound.Handler, len(handlers))
	for index, handler := range handlers {
		answer[index] = handler
	}
	return answer
}

func TestReplacedHandlersAreAnsweredOpenOnceTheNewOnesServe(t *testing.T) {
	previous := []*closing{{tag: "proxy"}, {tag: "spare"}}
	next := []*closing{{tag: "proxy"}, {tag: "spare"}}
	manager := managerOf(t, previous)

	replaced, err := replace(context.Background(), manager, asHandlers(next))
	if err != nil {
		t.Fatal(err)
	}

	for index, handler := range next {
		if manager.GetHandler(handler.tag) != outbound.Handler(handler) {
			t.Errorf("%s does not serve", handler.tag)
		}
		if replaced[index] != outbound.Handler(previous[index]) {
			t.Errorf("%s: %v was answered as replaced", handler.tag, replaced[index])
		}
		if handler.closed != 0 || previous[index].closed != 0 {
			t.Errorf("%s: the new one closed %d times, the old one %d", handler.tag, handler.closed, previous[index].closed)
		}
	}
}

func TestAReplacedHandlerIsDrainedUnlessItsFlowsShareACarrier(t *testing.T) {
	for name, test := range map[string]struct {
		sharesCarrier   bool
		closed, retired int
	}{
		"a connection of their own": {false, 0, 1},
		"a shared carrier":          {true, 1, 0},
	} {
		t.Run(name, func(t *testing.T) {
			handler := &draining{}

			letGo(handler, test.sharesCarrier)

			if handler.closed != test.closed || handler.retired != test.retired {
				t.Errorf("closed %d times, retired %d", handler.closed, handler.retired)
			}
		})
	}
}

func TestAReplacementFailedHalfwayPutsEveryHandlerBackAndClosesTheNewOnes(t *testing.T) {
	for name, panics := range map[string]bool{"an error": false, "a panic": true} {
		t.Run(name, func(t *testing.T) {
			previous := []*closing{{tag: "proxy"}, {tag: "spare"}}
			next := []*closing{{tag: "proxy"}, {tag: "spare"}}
			manager := managerOf(t, previous)

			var err error
			var failure any
			func() {
				defer func() { failure = recover() }()
				_, err = replace(context.Background(),
					&failingManager{exchanger: manager, failing: 2, panics: panics}, asHandlers(next))
			}()

			if panics && failure != "refused" || !panics && (failure != nil || err == nil) {
				t.Errorf("panic %v, error %v", failure, err)
			}
			for index, handler := range previous {
				if manager.GetHandler(handler.tag) != outbound.Handler(handler) {
					t.Errorf("%s was not put back", handler.tag)
				}
				if handler.closed != 0 || next[index].closed != 1 {
					t.Errorf("%s: the old one closed %d times, the new one %d", handler.tag, handler.closed, next[index].closed)
				}
			}
			if manager.GetDefaultHandler() != outbound.Handler(previous[0]) {
				t.Error("the first outbound is not the default again")
			}
		})
	}
}

func TestAReplacedOutboundOverAConnectionOfItsOwnDropsItsFlows(t *testing.T) {
	for name, test := range map[string]struct {
		outbound string
		drops    bool
	}{
		"a flow per connection": {`{"tag": "s", "protocol": "vless", "streamSettings": {"network": "xhttp"}}`, false},
		"multiplex":             {`{"tag": "s", "protocol": "vless", "settings": {"multiplex": {"maxInnerConns": 8}}}`, true},
		"reverse":               {`{"tag": "s", "protocol": "vless", "settings": {"reverse": {"tag": "r"}}}`, true},
		"gRPC":                  {`{"tag": "s", "protocol": "trojan", "streamSettings": {"network": "grpc"}}`, true},
		"MASQUE":                {`{"tag": "s", "protocol": "masque"}`, true},
	} {
		t.Run(name, func(t *testing.T) {
			const replacing = `{"tag": "s", "protocol": "freedom"}`
			document := func(proxy, outbound string) []byte {
				return []byte(`{"outbounds": [{"tag": "proxy", "protocol": "` + proxy + `"}, ` + outbound + `]}`)
			}

			plan, err := Compare(document("freedom", test.outbound), document("freedom", replacing))
			if err != nil || plan.dropsFlows != test.drops {
				t.Errorf("drops flows: %v, want %v, %v", plan.dropsFlows, test.drops, err)
			}
			plan, err = Compare(document("freedom", test.outbound), document("http", test.outbound))
			if err != nil || plan.dropsFlows {
				t.Errorf("an outbound that was not replaced drops flows: %v, %v", plan.dropsFlows, err)
			}
		})
	}
}
