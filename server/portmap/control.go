package portmap

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"time"
)

// ControlSocket is where the owner's tools reach the running daemon.
const ControlSocket = "/run/verqis-portmap.sock"

// NewControlHandler sees every lease of every device, so only the unix socket,
// reachable by root inside the container, serves it.
func NewControlHandler(table *Table) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /leases", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, table.List())
	})
	mux.HandleFunc("DELETE /leases", func(w http.ResponseWriter, r *http.Request) {
		protocol := Protocol(r.URL.Query().Get("protocol"))
		port, err := strconv.ParseUint(r.URL.Query().Get("port"), 10, 16)
		if !protocol.valid() || err != nil || port == 0 {
			writeError(w, http.StatusBadRequest, "bad-request")
			return
		}
		if err := table.Drop(protocol, uint16(port)); err != nil {
			writeFailure(w, err)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	return mux
}

func controlClient(socket string) *http.Client {
	return &http.Client{
		Timeout: 30 * time.Second,
		Transport: &http.Transport{
			DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
				var dialer net.Dialer
				return dialer.DialContext(ctx, "unix", socket)
			},
		},
	}
}

// ControlList asks the daemon behind the socket for every lease.
func ControlList(socket string) ([]Lease, error) {
	response, err := controlClient(socket).Get("http://portmap/leases")
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, controlFailure(response)
	}
	var leases []Lease
	if err := json.NewDecoder(response.Body).Decode(&leases); err != nil {
		return nil, err
	}
	return leases, nil
}

// ControlDrop asks the daemon to remove a lease, ErrNotFound when none holds the port.
func ControlDrop(socket string, protocol Protocol, external uint16) error {
	query := url.Values{"protocol": {string(protocol)}, "port": {strconv.Itoa(int(external))}}
	request, err := http.NewRequest(http.MethodDelete, "http://portmap/leases?"+query.Encode(), nil)
	if err != nil {
		return err
	}
	response, err := controlClient(socket).Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	switch response.StatusCode {
	case http.StatusNoContent:
		return nil
	case http.StatusNotFound:
		return ErrNotFound
	}
	return controlFailure(response)
}

func controlFailure(response *http.Response) error {
	body, _ := io.ReadAll(io.LimitReader(response.Body, 1<<10))
	return fmt.Errorf("the daemon answered %s: %s", response.Status, body)
}
