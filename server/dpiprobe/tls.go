package dpiprobe

import (
	"context"
	"crypto/tls"
	"net"

	utls "github.com/refraction-networking/utls"
)

// HandshakeAsBrowser says hello over [connection] as Chrome does, under
// [config]'s name, roots and verification: the search is for what a browser
// needs, and a filter that reads the hello reads a browser's.
func HandshakeAsBrowser(ctx context.Context, connection net.Conn, config *tls.Config) (*utls.UConn, error) {
	client := utls.UClient(connection, &utls.Config{
		ServerName:         config.ServerName,
		RootCAs:            config.RootCAs,
		InsecureSkipVerify: config.InsecureSkipVerify,
		MinVersion:         config.MinVersion,
	}, utls.HelloChrome_Auto)
	if err := client.HandshakeContext(ctx); err != nil {
		return nil, err
	}
	return client, nil
}

// ReadPastFreezeAsBrowser is [ReadPastFreeze] in the protocol the server
// picked from the browser's offer.
func ReadPastFreezeAsBrowser(ctx context.Context, client *utls.UConn, name string) (Reply, error) {
	if client.ConnectionState().NegotiatedProtocol == "h2" {
		return readPastFreezeH2(ctx, client, name)
	}
	return ReadPastFreeze(ctx, client, name)
}
