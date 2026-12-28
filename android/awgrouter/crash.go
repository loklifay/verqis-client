package awgrouter

import "verqis.local/netkit/crashes"

// KeepCrashes makes path the file a fatal error of this process goes to, for
// either engine, and answers the tail of what the process before left there.
func KeepCrashes(path string) (_ string, failure error) {
	defer crashes.Caught(&failure)
	return crashes.Keep(path)
}
