package awgrouter

import (
	"verqis-awg-router/awg"
	"verqis.local/netkit/loopbind"
)

// The same hold as in the tests of awg: a session started here opens its sockets too.
func init() { awg.DefaultBind = loopbind.New }
