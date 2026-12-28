// Copied into xray by tool/xray_sources.dart.
package xray

import (
	"context"
	"crypto/tls"
	"encoding/binary"
	"encoding/json"
	"io"
	"net"
	"strings"
	"testing"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

const verqisBypassDocument = `{
  "log": {"loglevel": "none"},
  "outbounds": [
    {"tag": "direct-dpi", "protocol": "freedom", "verqisDpi": {"tls": {"records": ["midsld"]}}},
    {"tag": "direct", "protocol": "freedom"}
  ]
}`

func verqisRaise(t *testing.T, document string, counted bool) *core.Instance {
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
	release, err := Shape(instance, []byte(document), counted)
	if err != nil {
		t.Fatal(err)
	}
	if err := instance.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		release()
		_ = instance.Close()
	})
	return instance
}

func verqisRecordsOfAHello(t *testing.T, instance *core.Instance, tag string) int {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	counted := make(chan int, 1)
	go func() {
		accepted, err := listener.Accept()
		if err != nil {
			counted <- -1
			return
		}
		defer accepted.Close()
		_ = accepted.SetReadDeadline(time.Now().Add(5 * time.Second))
		records, handshake, length := 0, 0, -1
		header := make([]byte, 5)
		for length < 0 || handshake < length {
			if _, err := io.ReadFull(accepted, header); err != nil || header[0] != 0x16 {
				counted <- -1
				return
			}
			body := make([]byte, binary.BigEndian.Uint16(header[3:]))
			if _, err := io.ReadFull(accepted, body); err != nil {
				counted <- -1
				return
			}
			if length < 0 {
				length = 4 + int(body[1])<<16 | int(body[2])<<8 | int(body[3])
			}
			records++
			handshake += len(body)
		}
		counted <- records
	}()

	address := listener.Addr().(*net.TCPAddr)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	target := xnet.TCPDestination(xnet.IPAddress(address.IP), xnet.Port(address.Port))
	dialled, err := core.Dial(session.SetForcedOutboundTagToContext(ctx, tag), instance, target)
	if err != nil {
		t.Fatal(err)
	}
	defer dialled.Close()
	_ = dialled.SetDeadline(time.Now().Add(5 * time.Second))
	go func() {
		_ = tls.Client(dialled, &tls.Config{ServerName: "www.example.com", CurvePreferences: []tls.CurveID{tls.X25519}}).HandshakeContext(ctx)
	}()
	return <-counted
}

func TestVerqisAnOutboundWithASetWritesTheHandshakeAsTheSetAsks(t *testing.T) {
	ForgetBypassCounts()
	instance := verqisRaise(t, verqisBypassDocument, true)

	if records := verqisRecordsOfAHello(t, instance, "direct-dpi"); records != 2 {
		t.Errorf("the hello arrived in %d records, want the two the set cuts it into", records)
	}

	var counts struct {
		Treated int64 `json:"treated"`
		Stages  []struct {
			Engine string `json:"engine"`
			Path   string `json:"path"`
			Mark   string `json:"mark"`
		} `json:"stages"`
	}
	// The far end has the hello before the write that carried it is counted.
	for deadline := time.Now().Add(5 * time.Second); ; time.Sleep(time.Millisecond) {
		if err := json.Unmarshal([]byte(BypassCounts()), &counts); err != nil {
			t.Fatal(err)
		}
		if counts.Treated > 0 || time.Now().After(deadline) {
			break
		}
	}
	if counts.Treated != 1 || len(counts.Stages) != 1 ||
		counts.Stages[0].Engine != "xray" || counts.Stages[0].Path != "4t" || counts.Stages[0].Mark != markSites {
		t.Errorf("the session counted %s", BypassCounts())
	}
}

func TestVerqisAProbeCoreIsShapedAndCountsNothing(t *testing.T) {
	ForgetBypassCounts()
	instance := verqisRaise(t, verqisBypassDocument, false)

	if records := verqisRecordsOfAHello(t, instance, "direct-dpi"); records != 2 {
		t.Errorf("the hello arrived in %d records, want two", records)
	}
	if !strings.Contains(BypassCounts(), `"treated":0`) {
		t.Errorf("a probe core counted into the session: %s", BypassCounts())
	}
}

func TestVerqisAnOutboundWithoutASetIsLeftAlone(t *testing.T) {
	instance := verqisRaise(t, verqisBypassDocument, true)

	if records := verqisRecordsOfAHello(t, instance, "direct"); records != 1 {
		t.Errorf("the hello arrived in %d records, want it whole", records)
	}
}

func TestVerqisAnUnreadableSetRefusesTheCore(t *testing.T) {
	document := strings.Replace(verqisBypassDocument, `["midsld"]`, `["nowhere"]`, 1)
	if _, err := Shape(nil, []byte(document), true); err == nil {
		t.Error("a set naming no position was taken, which would show the bypass on and do nothing")
	}
}
