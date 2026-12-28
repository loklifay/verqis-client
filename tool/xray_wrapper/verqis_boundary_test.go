// Copied beside the wrapper by tool/xray_sources.dart.
package libXray

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const verqisAnswer = 50_000

// verqisSession is a proxy session as the Kotlin module raises one.
type verqisSession struct {
	directory string
	path      string
	document  string
	port      int
	page      string
}

func verqisNewSession(t *testing.T) *verqisSession {
	t.Helper()
	page := httptest.NewServer(http.HandlerFunc(func(answer http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(answer, strings.Repeat("x", verqisAnswer))
	}))
	t.Cleanup(page.Close)
	free, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := free.Addr().(*net.TCPAddr).Port
	_ = free.Close()
	session := &verqisSession{directory: t.TempDir(), port: port, page: page.URL}
	session.path = filepath.Join(session.directory, "config.json")
	session.document = fmt.Sprintf(`{
  "log": {"loglevel": "none"},
  "stats": {},
  "policy": {"system": {"statsInboundUplink": true, "statsOutboundUplink": true, "statsOutboundDownlink": true}},
  "inbounds": [{"tag": "socks-in", "listen": "127.0.0.1", "port": %d, "protocol": "socks"}],
  "outbounds": [
    {"tag": "proxy", "protocol": "freedom", "settings": {"firewall": [{"action": "allow"}]}},
    {"tag": "direct", "protocol": "freedom"}
  ],
  "routing": {"rules": [{"ruleTag": "ruled", "domain": ["full:ruled.example"], "outboundTag": "direct"}]}
}`, port)
	if err := os.WriteFile(session.path, []byte(session.document), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = StopXray() })
	return session
}

func (s *verqisSession) raise() string { return RunXray(s.directory, s.path, 64<<20) }

func (s *verqisSession) fetch() error {
	proxy, err := url.Parse(fmt.Sprintf("socks5://127.0.0.1:%d", s.port))
	if err != nil {
		return err
	}
	client := http.Client{
		Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true},
		Timeout:   5 * time.Second,
	}
	answer, err := client.Get(s.page)
	if err != nil {
		return err
	}
	defer answer.Body.Close()
	body, err := io.ReadAll(answer.Body)
	if err == nil && len(body) != verqisAnswer {
		return fmt.Errorf("%d bytes came back", len(body))
	}
	return err
}

func TestVerqisASessionCarriesTrafficAndCountsItAcrossASwap(t *testing.T) {
	session := verqisNewSession(t)
	if refused := session.raise(); refused != "" {
		t.Fatal(refused)
	}
	if err := session.fetch(); err != nil {
		t.Fatal(err)
	}
	counted := XrayDownlink("proxy")
	if counted < verqisAnswer || XrayUplink("proxy") == 0 || XrayInboundUplink("socks-in") == 0 {
		t.Errorf("counted %d down, %d up, %d offered", counted, XrayUplink("proxy"), XrayInboundUplink("socks-in"))
	}

	next := strings.Replace(session.document, `"settings": {`, `"settings": {"domainStrategy": "UseIPv4", `, 1)
	if answer := SwapOutbounds([]byte(next)); answer != "" {
		t.Fatalf("the swap answered %q", answer)
	}
	if err := session.fetch(); err != nil {
		t.Fatal(err)
	}
	if after := XrayDownlink("proxy"); after < counted+verqisAnswer {
		t.Errorf("the counter went from %d to %d over the swap", counted, after)
	}
	if answer := SwapOutbounds([]byte(strings.Replace(next, "ruled.example", "other.example", 1))); answer != OutboundsDiffer {
		t.Errorf("a changed rule answered %q", answer)
	}

	if answer := StopXray(); answer != "" {
		t.Errorf("the stop answered %q", answer)
	}
	if session.fetch() == nil || XrayUplink("proxy") != 0 {
		t.Error("a stopped session still carries or counts")
	}
}

func TestVerqisARunningSessionExplainsItsRoutes(t *testing.T) {
	session := verqisNewSession(t)
	if refused := session.raise(); refused != "" {
		t.Fatal(refused)
	}
	for name, want := range map[string]string{
		"ruled.example": `"outbound":"direct","ruleTag":"ruled","matched":true`,
		"other.example": `"outbound":"proxy","matched":false`,
	} {
		if answer, err := ExplainRoute(name, "203.0.113.5"); err != nil || !strings.Contains(answer, want) {
			t.Errorf("%s: %s, %v", name, answer, err)
		}
	}
}

func TestVerqisATakenPortIsToldFromAnyOtherRefusal(t *testing.T) {
	session := verqisNewSession(t)
	held, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", session.port))
	if err != nil {
		t.Fatal(err)
	}
	if session.raise() == "" || !XrayListenRefused() {
		t.Error("a taken port was not told")
	}
	_ = held.Close()

	if refused := session.raise(); refused != "" || XrayListenRefused() {
		t.Fatalf("the freed port answered %q", refused)
	}
	_ = StopXray()

	if err := os.WriteFile(session.path, []byte(`{"outbounds": [{"protocol": "teapot"}]}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if session.raise() == "" || XrayListenRefused() {
		t.Error("a document the core refuses reads as a taken port")
	}
}

func TestVerqisAProbeAnswersEachDocumentAsJSON(t *testing.T) {
	answer, err := ProbeXray(OpenXrayProbe(), `["{\"outbounds\": []}"]`, 1000, 1, "")
	if err != nil {
		t.Fatal(err)
	}
	var answers []struct {
		Unaskable string `json:"unaskable"`
	}
	if err := json.Unmarshal([]byte(answer), &answers); err != nil || len(answers) != 1 || answers[0].Unaskable != "document" {
		t.Errorf("the probe answered %s, %v", answer, err)
	}
}
