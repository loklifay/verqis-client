package dpiprobe

import (
	"bytes"
	"context"
	"fmt"
	"net"

	"golang.org/x/net/http2"
	"golang.org/x/net/http2/hpack"
)

const (
	// paddingFrame is a frame type nobody defined: a peer drops it unread, while the freeze counts its bytes.
	paddingFrame = http2.FrameType(0xfa)

	// The default largest frame, which holds before the server's settings come.
	paddingPerFrame = 16384

	// Room for the whole answer up to [Threshold] without a window update.
	receiveWindow = 1 << 24
)

// readPastFreezeH2 is [ReadPastFreeze] over HTTP/2: padding in frames of an
// unknown type rather than in headers, which servers cap well below it.
func readPastFreezeH2(ctx context.Context, connection net.Conn, name string) (Reply, error) {
	if err := connection.SetWriteDeadline(cappedBy(ctx, StallTimeout)); err != nil {
		return Reply{}, err
	}
	wire := &wireReader{ctx: ctx, connection: connection}
	framer := http2.NewFramer(connection, wire)
	framer.ReadMetaHeaders = hpack.NewDecoder(4096, nil)
	if err := askH2(connection, framer, name); err != nil {
		if timedOut(err) {
			return Reply{}, fmt.Errorf("%w: the request stalled", ErrFrozen)
		}
		return Reply{}, err
	}
	var reply Reply
	err := answerH2(framer, &reply)
	return reply, wire.judge(err)
}

func askH2(connection net.Conn, framer *http2.Framer, name string) error {
	if _, err := connection.Write([]byte(http2.ClientPreface)); err != nil {
		return err
	}
	if err := framer.WriteSettings(
		http2.Setting{ID: http2.SettingEnablePush, Val: 0},
		http2.Setting{ID: http2.SettingInitialWindowSize, Val: receiveWindow},
	); err != nil {
		return err
	}
	if err := framer.WriteWindowUpdate(0, receiveWindow); err != nil {
		return err
	}
	for left := requestPadding; left > 0; left -= paddingPerFrame {
		if err := framer.WriteRawFrame(paddingFrame, 0, 0, make([]byte, min(left, paddingPerFrame))); err != nil {
			return err
		}
	}

	var block bytes.Buffer
	encoder := hpack.NewEncoder(&block)
	for _, field := range []hpack.HeaderField{
		{Name: ":method", Value: "GET"},
		{Name: ":scheme", Value: "https"},
		{Name: ":authority", Value: name},
		{Name: ":path", Value: "/"},
		{Name: "user-agent", Value: "Mozilla/5.0"},
		{Name: "accept", Value: "*/*"},
		{Name: "range", Value: fmt.Sprintf("bytes=0-%d", Threshold-1)},
	} {
		if err := encoder.WriteField(field); err != nil {
			return err
		}
	}
	return framer.WriteHeaders(http2.HeadersFrameParam{
		StreamID:      1,
		BlockFragment: block.Bytes(),
		EndStream:     true,
		EndHeaders:    true,
	})
}

// answerH2 reads until the answer's stream ends, noting into [reply] what its
// head says. The server's own settings and pings are answered on the way.
func answerH2(framer *http2.Framer, reply *Reply) error {
	for {
		frame, err := framer.ReadFrame()
		if err != nil {
			return err
		}
		switch frame := frame.(type) {
		case *http2.SettingsFrame:
			if !frame.IsAck() {
				if err := framer.WriteSettingsAck(); err != nil {
					return err
				}
			}
		case *http2.PingFrame:
			if !frame.IsAck() {
				if err := framer.WritePing(true, frame.Data); err != nil {
					return err
				}
			}
		case *http2.MetaHeadersFrame:
			if frame.StreamID != 1 {
				continue
			}
			for _, field := range frame.Fields {
				if field.Name == "alt-svc" && offersHTTP3([]string{field.Value}) {
					reply.HTTP3 = true
				}
			}
			if frame.StreamEnded() {
				return nil
			}
		case *http2.DataFrame:
			if frame.StreamID == 1 && frame.StreamEnded() {
				return nil
			}
		case *http2.RSTStreamFrame:
			return fmt.Errorf("the stream was reset: %v", frame.ErrCode)
		case *http2.GoAwayFrame:
			return fmt.Errorf("the server went away: %v", frame.ErrCode)
		}
	}
}
