package resolve

import (
	"net/http"
	"net/netip"
	"testing"

	"verqis.local/netkit/doh/dohtest"
)

func TestDNSRedirectsStayAtTheEncryptedResolver(t *testing.T) {
	dohtest.RedirectsStayAtTheResolver(t, func(t *testing.T) *http.Client {
		pool := newEncrypted()
		t.Cleanup(pool.close)
		return pool.clientFor(connectionKey{address: netip.MustParseAddrPort("192.0.2.1:443")}, nil)
	})
}
