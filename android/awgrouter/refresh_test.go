package awgrouter

import "testing"

// A network change can arrive before a session is up or after it is down, and then refreshing does nothing.
func TestRefreshReachIsSafeWithoutASession(t *testing.T) {
	NewRouter(nil, nil, nil).RefreshReach()
}
