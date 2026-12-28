package telegram

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"sync"
	"time"
)

const (
	// How long a datacenter has to answer once the WebSocket is up, far above one round trip.
	answerTimeout = 10 * time.Second

	// How long a whole check takes at most, short of the 90 seconds its callers wait at least.
	checkTimeout = 75 * time.Second

	reqPQMulti = 0xbe7e8ef1
	resPQ      = 0x05162463

	// An unencrypted message: auth_key_id, msg_id, its length, then the body.
	plainHeaderLen = 8 + 8 + 4
	nonceLen       = 16
)

// Datacenters are those [Relay.Check] asks: the production ones a client may
// be sent to.
var Datacenters = []int{1, 2, 3, 4, 5}

// The ways a datacenter was not reached through any endpoint.
const (
	// No endpoint connected and upgraded.
	FailureUnreached = "unreached"
	// Some upgraded, and none carried an answer from the datacenter.
	FailureSilent = "silent"
	// The check ran out of time before every endpoint was asked.
	FailureUnfinished = "unfinished"
)

// The kinds of endpoint, in the order [Relay.candidates] asks them.
const (
	KindFronting  = "fronting"
	KindWorker    = "worker"
	KindCommunity = "community"
	KindDirect    = "direct"
)

// Reach is what [Relay.Check] found for one datacenter: the endpoint that
// carried its answer, or why none did.
type Reach struct {
	DC       int    `json:"dc"`
	Endpoint string `json:"endpoint,omitempty"`
	Kind     string `json:"kind,omitempty"`
	Millis   int64  `json:"millis,omitempty"`
	Failure  string `json:"failure,omitempty"`
}

// Check asks every datacenter for a key exchange's first answer through the
// endpoints a flow would take, in the same order, and stops at the first that
// carries one. An upgrade is no proof, as a front for something else upgrades too. It changes no state of the flows.
func (r *Relay) Check(ctx context.Context) []Reach {
	ctx, cancel := context.WithTimeout(ctx, checkTimeout)
	defer cancel()
	reaches := make([]Reach, len(Datacenters))
	var group sync.WaitGroup
	for index, dc := range Datacenters {
		group.Go(func() { reaches[index] = r.checkDatacenter(ctx, dc) })
	}
	group.Wait()
	return reaches
}

func (r *Relay) checkDatacenter(ctx context.Context, dc int) Reach {
	reach := Reach{DC: dc, Failure: FailureUnreached}
	address := workerAddresses[dc]
	for _, domain := range r.ordered(dc) {
		started := time.Now()
		attempt, cancel := context.WithTimeout(ctx, dialTimeout)
		ws, err := r.connectTo(attempt, domain, r.pathTo(domain, dc, address))
		cancel()
		if err != nil {
			if ctx.Err() != nil {
				reach.Failure = FailureUnfinished
				return reach
			}
			continue
		}
		err = ask(ctx, ws, dc, answerTimeout)
		ws.close()
		if err == nil {
			return Reach{DC: dc, Endpoint: domain, Kind: r.kindOf(domain, dc), Millis: time.Since(started).Milliseconds()}
		}
		if ctx.Err() != nil {
			reach.Failure = FailureUnfinished
			return reach
		}
		reach.Failure = FailureSilent
	}
	return reach
}

// ordered are the endpoints of [dc] in the configured order, none set aside.
func (r *Relay) ordered(dc int) []string {
	probe := New(r.dialer, r.endpoints, nil)
	domains, _ := probe.candidates(dc)
	return domains
}

func (r *Relay) kindOf(domain string, dc int) string {
	kind, _ := r.endpointOf(domain, dc)
	return kind
}

// ask sends a handshake and `req_pq_multi` in the intermediate transport and
// waits for the `resPQ` that echoes its nonce. A datacenter that is not the one
// named answers a transport error instead, which is not reaching it either.
func ask(ctx context.Context, ws *webSocket, dc int, timeout time.Duration) error {
	header, streams, err := relayContext(tagIntermediate, dc)
	if err != nil {
		return err
	}
	nonce := make([]byte, nonceLen)
	if _, err := rand.Read(nonce); err != nil {
		return err
	}
	_ = ws.connection.SetDeadline(time.Now().Add(timeout))
	stop := context.AfterFunc(ctx, func() { _ = ws.connection.SetDeadline(time.Now()) })
	defer stop()
	if err := ws.sendBinary(header); err != nil {
		return err
	}
	request := reqPQMultiPacket(nonce, time.Now())
	streams.encrypt.XORKeyStream(request, request)
	if err := ws.sendBinary(request); err != nil {
		return err
	}

	var answer []byte
	for {
		message, err := ws.receive()
		if err != nil {
			return err
		}
		if message == nil {
			return errNoAnswer
		}
		streams.decrypt.XORKeyStream(message, message)
		answer = append(answer, message...)
		if body, complete := intermediatePacket(answer); complete {
			return readResPQ(body, nonce)
		}
		if len(answer) > maxMessage {
			return errNoAnswer
		}
	}
}

var (
	errNoAnswer   = errors.New("the endpoint closed without an answer from the datacenter")
	errNotResPQ   = errors.New("the datacenter answered something other than resPQ")
	errWrongNonce = errors.New("the answer echoed another nonce")
)

// reqPQMultiPacket is `req_pq_multi` in an unencrypted message, framed for the
// intermediate transport: a little-endian length, then the packet.
func reqPQMultiPacket(nonce []byte, now time.Time) []byte {
	body := make([]byte, 4+plainHeaderLen+4+nonceLen)
	packet := body[4:]
	binary.LittleEndian.PutUint32(body, uint32(len(packet)))
	// A client's message id is the time in 2^-32 seconds, divisible by four.
	messageID := uint64(now.Unix())<<32 | uint64(now.Nanosecond())<<2&0xfffffffc
	binary.LittleEndian.PutUint64(packet[8:], messageID)
	binary.LittleEndian.PutUint32(packet[16:], 4+nonceLen)
	binary.LittleEndian.PutUint32(packet[20:], reqPQMulti)
	copy(packet[24:], nonce)
	return body
}

// intermediatePacket answers the first packet of [stream] once all of it is in.
// The top bit of the length is the quick-ack flag, not part of the length.
func intermediatePacket(stream []byte) ([]byte, bool) {
	if len(stream) < 4 {
		return nil, false
	}
	length := int(binary.LittleEndian.Uint32(stream) & 0x7fffffff)
	if len(stream) < 4+length {
		return nil, false
	}
	return stream[4 : 4+length], true
}

func readResPQ(packet, nonce []byte) error {
	if len(packet) < plainHeaderLen+4+nonceLen {
		return errNotResPQ
	}
	if binary.LittleEndian.Uint32(packet[plainHeaderLen:]) != resPQ {
		return errNotResPQ
	}
	if !bytes.Equal(packet[plainHeaderLen+4:plainHeaderLen+4+nonceLen], nonce) {
		return errWrongNonce
	}
	return nil
}
