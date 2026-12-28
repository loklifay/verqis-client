// Package swap replaces the outbounds of a running XRay core in place, its
// inbounds and the flows they relay left running.
package swap

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"reflect"
	"strings"

	"github.com/xtls/xray-core/app/outbound"
	managers "github.com/xtls/xray-core/app/proxyman/outbound"
	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

// ErrBeyondOutbounds is a document that differs from the running one outside
// its outbounds, or in their count, order or tags: only a restart takes it.
var ErrBeyondOutbounds = errors.New("the documents differ beyond their outbounds")

// Plan is the outbounds a document changes of the running one.
type Plan struct {
	document   []byte
	places     []int
	carriers   []bool
	dropsFlows bool
}

// Compare answers what next changes against running, or [ErrBeyondOutbounds].
func Compare(running, next []byte) (Plan, error) {
	var was, now map[string]any
	if json.Unmarshal(running, &was) != nil || json.Unmarshal(next, &now) != nil {
		return Plan{}, ErrBeyondOutbounds
	}
	before, _ := was["outbounds"].([]any)
	after, _ := now["outbounds"].([]any)
	delete(was, "outbounds")
	delete(now, "outbounds")
	if len(before) != len(after) || !reflect.DeepEqual(was, now) {
		return Plan{}, ErrBeyondOutbounds
	}
	plan := Plan{document: next}
	for at := range after {
		if reflect.DeepEqual(before[at], after[at]) {
			continue
		}
		replaced, _ := before[at].(map[string]any)
		replacing, _ := after[at].(map[string]any)
		// The manager removes a handler by its tag only.
		tag := textOf(replaced, "tag")
		if tag == "" || tag != textOf(replacing, "tag") {
			return Plan{}, ErrBeyondOutbounds
		}
		carrier := sharesCarrier(replaced)
		plan.places = append(plan.places, at)
		plan.carriers = append(plan.carriers, carrier)
		plan.dropsFlows = plan.dropsFlows || carrier
	}
	return plan, nil
}

// Apply puts every outbound of the plan in place of its namesake in instance,
// all or none. It counts them and answers whether flows ended with a replaced one.
func (p Plan) Apply(instance *core.Instance) (swapped int, dropped bool, err error) {
	if len(p.places) == 0 {
		return 0, false, nil
	}
	handlers, err := p.build(instance)
	if err != nil {
		return 0, false, err
	}
	replaced, err := replace(context.Background(), instance.Outbound, handlers)
	if err != nil {
		return 0, false, err
	}
	for at, previous := range replaced {
		letGo(previous, p.carriers[at])
	}
	return len(handlers), p.dropsFlows, nil
}

// build makes the handlers of the plan on instance, whose dials they are
// counted under, adding none to its manager.
func (p Plan) build(instance *core.Instance) (handlers []outbound.Handler, err error) {
	config, err := serial.DecodeJSONConfig(bytes.NewReader(p.document))
	if err != nil {
		return nil, err
	}
	defer func() {
		if err != nil {
			closeAll(handlers)
			handlers = nil
		}
	}()
	for _, at := range p.places {
		if at >= len(config.OutboundConfigs) {
			return handlers, fmt.Errorf("the document has no outbound %d", at)
		}
		detour := config.OutboundConfigs[at]
		built, err := detour.Build()
		if err != nil {
			return handlers, fmt.Errorf("the outbound %s: %w", detour.Tag, err)
		}
		handler, err := managers.NewHandler(instance.Ctx, built, instance.Policy, instance.Stats, core.NewOutboundProxy)
		if err != nil {
			return handlers, fmt.Errorf("the outbound %s: %w", detour.Tag, err)
		}
		handlers = append(handlers, handler)
	}
	return handlers, nil
}

// exchanger is the core's manager: RemoveHandler would close the handler and
// end the flows it still carries.
type exchanger interface {
	outbound.Manager
	RemoveHandlerIfCurrent(handler outbound.Handler)
}

// replace puts each handler in place of its namesake in order, so a
// replaced first outbound is the default again, and a failure or panic puts back every one.
// It answers the handlers it took out, still open.
func replace(ctx context.Context, manager exchanger, handlers []outbound.Handler) (replaced []outbound.Handler, err error) {
	defer func() {
		failure := recover()
		if err == nil && failure == nil {
			return
		}
		for at, previous := range replaced {
			manager.RemoveHandlerIfCurrent(handlers[at])
			if putBack := manager.AddHandler(ctx, previous); putBack != nil && err != nil {
				err = errors.Join(err, putBack)
			}
		}
		closeAll(handlers)
		replaced = nil
		if failure != nil {
			panic(failure)
		}
	}()
	for _, handler := range handlers {
		tag := handler.Tag()
		previous := manager.GetHandler(tag)
		if previous == nil {
			return replaced, fmt.Errorf("the running core has no outbound %s", tag)
		}
		replaced = append(replaced, previous)
		manager.RemoveHandlerIfCurrent(previous)
		if err := manager.AddHandler(ctx, handler); err != nil {
			return replaced, err
		}
	}
	return replaced, nil
}

// letGo closes a replaced handler, with its last flow unless the flows share a
// carrier. Only the patched core tells when that is.
func letGo(handler outbound.Handler, sharesCarrier bool) {
	if draining, ok := handler.(interface{ Retire() }); ok && !sharesCarrier {
		draining.Retire()
		return
	}
	_ = common.Close(handler)
}

func closeAll(handlers []outbound.Handler) {
	for _, handler := range handlers {
		_ = common.Close(handler)
	}
}

// sharesCarrier answers whether entry relays flows over a connection its close
// ends: multiplex, a reverse tunnel, gRPC and MASQUE. Any other flow dials its own.
func sharesCarrier(entry map[string]any) bool {
	if strings.EqualFold(textOf(entry, "protocol"), "masque") {
		return true
	}
	settings, _ := entry["settings"].(map[string]any)
	if settings["multiplex"] != nil || settings["reverse"] != nil {
		return true
	}
	stream, _ := entry["streamSettings"].(map[string]any)
	return strings.EqualFold(textOf(stream, "network"), "grpc")
}

func textOf(entry map[string]any, key string) string {
	text, _ := entry[key].(string)
	return text
}
