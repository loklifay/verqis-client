package portmap

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/netip"
	"strconv"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	// APIPort is where devices reach the API on the tunnel address.
	APIPort       = 8454
	requestLimit  = 4 << 10
	nameRuneLimit = 64
)

// NewDeviceServer is the API devices call over the tunnel.
func NewDeviceServer(table *Table) *http.Server {
	return &http.Server{
		Handler:           NewDeviceHandler(table),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    8 << 10,
	}
}

// NewDeviceHandler answers a device about its own leases only: the caller is
// the source address of the connection, which the tunnel does not let a
// device forge.
func NewDeviceHandler(table *Table) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/ports", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, table.Status(callerOf(r)))
	})
	mux.HandleFunc("POST /v1/ports", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Protocol string `json:"protocol"`
			Port     int    `json:"port"`
			Name     string `json:"name"`
			Lifetime int64  `json:"lifetime"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, requestLimit)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, "bad-request")
			return
		}
		protocols, ok := protocolsOf(body.Protocol)
		if !ok || body.Port < 0 || body.Port > 65535 || body.Lifetime < 0 || !validName(body.Name) {
			writeError(w, http.StatusBadRequest, "bad-request")
			return
		}
		lifetime := time.Duration(min(body.Lifetime, int64(AppLifetimeCap/time.Second))) * time.Second
		leases, created, err := table.Request(callerOf(r), Request{
			Protocols: protocols, Port: uint16(body.Port), Name: body.Name, Lifetime: lifetime,
		})
		if err != nil {
			writeFailure(w, err)
			return
		}
		status := http.StatusOK
		if created {
			status = http.StatusCreated
		}
		writeJSON(w, status, map[string][]Lease{"leases": leases})
	})
	mux.HandleFunc("DELETE /v1/ports", func(w http.ResponseWriter, r *http.Request) {
		query := r.URL.Query()
		protocols, ok := protocolsOf(query.Get("protocol"))
		port, err := strconv.ParseUint(query.Get("port"), 10, 16)
		if !ok || err != nil || port == 0 {
			writeError(w, http.StatusBadRequest, "bad-request")
			return
		}
		if err := table.Release(callerOf(r), protocols, uint16(port)); err != nil {
			writeFailure(w, err)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		caller, err := netip.ParseAddrPort(r.RemoteAddr)
		if err != nil || !table.isDevice(caller.Addr()) {
			writeError(w, http.StatusForbidden, "forbidden")
			return
		}
		mux.ServeHTTP(w, r)
	})
}

// callerOf runs behind the check that RemoteAddr parses.
func callerOf(r *http.Request) netip.Addr {
	caller, _ := netip.ParseAddrPort(r.RemoteAddr)
	return caller.Addr().Unmap()
}

func protocolsOf(text string) ([]Protocol, bool) {
	switch text {
	case "tcp":
		return []Protocol{TCP}, true
	case "udp":
		return []Protocol{UDP}, true
	case "both":
		return []Protocol{TCP, UDP}, true
	}
	return nil, false
}

func validName(name string) bool {
	if !utf8.ValidString(name) || utf8.RuneCountInString(name) > nameRuneLimit {
		return false
	}
	for _, character := range name {
		if unicode.IsControl(character) {
			return false
		}
	}
	return true
}

func writeFailure(w http.ResponseWriter, err error) {
	for _, known := range []struct {
		err    error
		status int
	}{
		{ErrForbidden, http.StatusForbidden},
		{ErrLimit, http.StatusTooManyRequests},
		{ErrOutsidePool, http.StatusUnprocessableEntity},
		{ErrTaken, http.StatusConflict},
		{ErrExhausted, http.StatusServiceUnavailable},
		{ErrNotFound, http.StatusNotFound},
	} {
		if errors.Is(err, known.err) {
			writeError(w, known.status, known.err.Error())
			return
		}
	}
	writeError(w, http.StatusInternalServerError, "internal")
}

func writeError(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, map[string]string{"error": code})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}
