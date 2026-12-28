// Package exchange puts one question and reads its answer over a connection
// that ends with a context. A context bounds a dial but not the reads after it,
// so a resolver that said nothing would hold the read until the socket's deadline.
package exchange

import (
	"context"
	"io"
	"time"
)

// Resend is how long a datagram question waits before it is sent again: one
// lost packet must not decide the answer.
const Resend = time.Second

// Resending writes [packet] again every [Resend] until [ctx] ends or a write
// fails. Run beside the read, after the first write.
func Resending(ctx context.Context, connection io.Writer, packet []byte) {
	ticker := time.NewTicker(Resend)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if _, err := connection.Write(packet); err != nil {
				return
			}
		}
	}
}

// Over runs [exchange] on [connection] and closes the connection the moment
// [ctx] ends, answering the context's cause then. A connection a cancellation
// closed is spent and must not go back to a pool.
func Over[C io.Closer, T any](ctx context.Context, connection C, exchange func(C) (T, error)) (T, error) {
	stop := context.AfterFunc(ctx, func() { _ = connection.Close() })
	answer, err := exchange(connection)
	if !stop() {
		var none T
		return none, context.Cause(ctx)
	}
	return answer, err
}
