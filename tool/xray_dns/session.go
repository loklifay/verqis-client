// Copied into app/dns by tool/xray_core_patch.dart.
package dns

import (
	"context"
	"strings"
	"sync"

	"github.com/xtls/xray-core/app/dns/failover"
	dns "github.com/xtls/xray-core/app/dns/types"
	"github.com/xtls/xray-core/common/net"
	"golang.org/x/net/dns/dnsmessage"
)

// sessionServerTag starts the tag the client gives the resolvers of a session.
// Those of an imported document keep the order of the core, their authors count on it.
const sessionServerTag = "amnezia-upstream-"

func isSessionResolver(client *Client) bool {
	return strings.HasPrefix(client.tag, sessionServerTag)
}

type sessionAnswer struct {
	ips []net.IP
	ttl uint32

	// missing is the answer that the name or its record does not exist.
	missing error
}

// askSession asks the resolvers of a session as the other engines do: the next one beside
// a silent one, which then stands last for a while. [clients] are the session's to the end,
// and [errs] are of the resolvers asked before them.
func (s *DNS) askSession(
	ctx context.Context, clients []*Client, domain string, option dns.IPOption, errs []error,
) ([]net.IP, uint32, error) {
	var mutex sync.Mutex
	var declined []*Client
	answer, _, err := failover.Ask(ctx, &s.session, clients, failover.Stagger,
		func(ctx context.Context, client *Client) (sessionAnswer, error) {
			ips, ttl, err := client.QueryIP(ctx, domain, option)
			if err == nil && len(ips) == 0 {
				err = dns.ErrEmptyResponse
			}
			if endsOnAnswer(err) {
				return sessionAnswer{missing: err}, nil
			}
			if _, said := err.(dns.RCodeError); said {
				mutex.Lock()
				declined = append(declined, client)
				mutex.Unlock()
			}
			return sessionAnswer{ips: ips, ttl: ttl}, err
		})
	// One that declined this name is there for the next, only a silent one stands last.
	mutex.Lock()
	for _, client := range declined {
		s.session.Answered(s.session.Generation(), client)
	}
	mutex.Unlock()
	if err != nil {
		if ctx.Err() != nil {
			return nil, 0, ctx.Err()
		}
		return nil, 0, mergeQueryErrors(append(errs, err))
	}
	return answer.ips, answer.ttl, answer.missing
}

// endsOnAnswer answers whether [err] is an answer nobody else is asked after: the name
// is missing or has no such record. A refusal or a failure leaves the next one its turn.
func endsOnAnswer(err error) bool {
	return err == dns.ErrEmptyResponse || err == dns.RCodeError(dnsmessage.RCodeNameError)
}
