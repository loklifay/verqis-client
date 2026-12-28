package portmap

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
	"time"
)

func call(t *testing.T, handler http.Handler, from, method, target, body string) (int, map[string]json.RawMessage) {
	t.Helper()
	request := httptest.NewRequest(method, target, strings.NewReader(body))
	request.RemoteAddr = from
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	var decoded map[string]json.RawMessage
	if recorder.Header().Get("Content-Type") == "application/json" {
		if err := json.Unmarshal(recorder.Body.Bytes(), &decoded); err != nil {
			t.Fatalf("%s %s answered %q", method, target, recorder.Body.String())
		}
	}
	return recorder.Code, decoded
}

func TestTheAPIAnswersEveryOutcome(t *testing.T) {
	f := newFixture(t, "20000-20001,25565", "10.8.1.5 2\n10.8.1.6 0\n")
	handler := NewDeviceHandler(f.open())
	const phoneAt, laptopAt = "10.8.1.5:40000", "10.8.1.6:40000"
	for _, step := range []struct {
		name   string
		from   string
		method string
		target string
		body   string
		status int
		error  string
	}{
		{"outside the tunnel network", "192.0.2.10:40000", "GET", "/v1/ports", "", 403, "forbidden"},
		{"the server's own address", "10.8.1.1:40000", "GET", "/v1/ports", "", 403, "forbidden"},
		{"not in the policy", "10.8.1.7:40000", "POST", "/v1/ports", `{"protocol":"tcp","port":20000}`, 403, "forbidden"},
		{"outside the pool", phoneAt, "POST", "/v1/ports", `{"protocol":"tcp","port":30000}`, 422, "outside-pool"},
		{"granted", phoneAt, "POST", "/v1/ports", `{"protocol":"both","port":25565,"name":"minecraft"}`, 201, ""},
		{"renewed", phoneAt, "POST", "/v1/ports", `{"protocol":"tcp","port":25565,"lifetime":999999}`, 200, ""},
		{"taken", laptopAt, "POST", "/v1/ports", `{"protocol":"udp","port":25565}`, 409, "taken"},
		{"any port", phoneAt, "POST", "/v1/ports", `{"protocol":"tcp","port":0}`, 201, ""},
		{"over the limit", phoneAt, "POST", "/v1/ports", `{"protocol":"tcp","port":0}`, 429, "limit"},
		{"the pool is used up", laptopAt, "POST", "/v1/ports", `{"protocol":"tcp","port":20001}`, 201, ""},
		{"exhausted", laptopAt, "POST", "/v1/ports", `{"protocol":"tcp","port":0}`, 503, "exhausted"},
		{"unknown protocol", phoneAt, "POST", "/v1/ports", `{"protocol":"sctp","port":0}`, 400, "bad-request"},
		{"port out of range", phoneAt, "POST", "/v1/ports", `{"protocol":"tcp","port":70000}`, 400, "bad-request"},
		{"negative lifetime", phoneAt, "POST", "/v1/ports", `{"protocol":"tcp","lifetime":-1}`, 400, "bad-request"},
		{"control character in the name", phoneAt, "POST", "/v1/ports", `{"protocol":"tcp","name":"a\nb"}`, 400, "bad-request"},
		{"not JSON", phoneAt, "POST", "/v1/ports", `protocol=tcp`, 400, "bad-request"},
		{"too large", phoneAt, "POST", "/v1/ports", `{"protocol":"tcp","name":"` + strings.Repeat("a", 5000) + `"}`, 400, "bad-request"},
		{"delete another's", phoneAt, "DELETE", "/v1/ports?protocol=tcp&port=20001", "", 404, "not-found"},
		{"delete without a port", phoneAt, "DELETE", "/v1/ports?protocol=tcp", "", 400, "bad-request"},
		{"delete", phoneAt, "DELETE", "/v1/ports?protocol=both&port=25565", "", 204, ""},
		{"delete again", phoneAt, "DELETE", "/v1/ports?protocol=both&port=25565", "", 404, "not-found"},
		{"wrong method", phoneAt, "PUT", "/v1/ports", "", 405, ""},
	} {
		status, body := call(t, handler, step.from, step.method, step.target, step.body)
		if status != step.status {
			t.Fatalf("%s: status %d, want %d (%s)", step.name, status, step.status, body["error"])
		}
		if step.error != "" && string(body["error"]) != `"`+step.error+`"` {
			t.Fatalf("%s: error %s, want %s", step.name, body["error"], step.error)
		}
	}
}

func TestTheAPIShowsACallerItsOwnLeasesOnly(t *testing.T) {
	f := newFixture(t, "20000-20009", "10.8.1.5 3\n10.8.1.6 0\n")
	table := f.open()
	handler := NewDeviceHandler(table)
	if status, _ := call(t, handler, "10.8.1.6:1", "POST", "/v1/ports", `{"protocol":"tcp","port":20009}`); status != 201 {
		t.Fatalf("laptop got %d", status)
	}
	status, body := call(t, handler, "10.8.1.5:1", "POST", "/v1/ports", `{"protocol":"both","port":0,"lifetime":90000}`)
	if status != 201 {
		t.Fatalf("phone got %d", status)
	}
	var granted []Lease
	if err := json.Unmarshal(body["leases"], &granted); err != nil || len(granted) != 2 {
		t.Fatalf("leases %s", body["leases"])
	}
	if want := f.now.Add(AppLifetimeCap); !granted[0].Expires.Equal(want) {
		t.Fatalf("lifetime was not capped: %v", granted[0].Expires)
	}

	_, body = call(t, handler, "10.8.1.5:1", "GET", "/v1/ports", "")
	var seen Status
	raw, _ := json.Marshal(body)
	if err := json.Unmarshal(raw, &seen); err != nil {
		t.Fatal(err)
	}
	if !seen.Allowed || seen.Limit != 3 || seen.Used != 1 || seen.Public != "203.0.113.7" ||
		!slices.Equal(seen.Pool, []Range{{20000, 20009}}) {
		t.Fatalf("status = %+v", seen)
	}
	if got := ports(seen.Leases); !slices.Equal(got, []string{"10.8.1.5 tcp 20000>20000", "10.8.1.5 udp 20000>20000"}) {
		t.Fatalf("leases = %v", got)
	}

	_, body = call(t, handler, "10.8.1.9:1", "GET", "/v1/ports", "")
	if string(body["allowed"]) != "false" || string(body["leases"]) != "[]" {
		t.Fatalf("a device outside the policy saw %v", body)
	}
}

func TestTheLeaseJSONHasTheAgreedShape(t *testing.T) {
	expires := time.Date(2026, 12, 8, 10, 0, 0, 0, time.UTC)
	for _, tc := range []struct {
		lease Lease
		want  string
	}{
		{Lease{Address: phone, Protocol: TCP, External: 20017, Internal: 20017, Origin: OriginApp, Created: start},
			`{"address":"10.8.1.5","protocol":"tcp","external":20017,"internal":20017,"name":"","origin":"app",` +
				`"created":"2026-12-07T10:00:00Z","expires":null}`},
		{Lease{Address: phone, Protocol: UDP, External: 20018, Internal: 4500, Name: "x", Origin: OriginNATPMP,
			Created: start, Expires: &expires},
			`{"address":"10.8.1.5","protocol":"udp","external":20018,"internal":4500,"name":"x","origin":"natpmp",` +
				`"created":"2026-12-07T10:00:00Z","expires":"2026-12-08T10:00:00Z"}`},
	} {
		got, err := json.Marshal(tc.lease)
		if err != nil || string(got) != tc.want {
			t.Errorf("got %s, %v", got, err)
		}
	}
}
