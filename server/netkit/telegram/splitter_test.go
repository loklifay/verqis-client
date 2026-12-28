package telegram

import (
	"bufio"
	"bytes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"sync"
	"testing"
	"time"
)

// A packet that arrives in two chunks is framed once, whole, when the second
// chunk completes it — never split across two frames, which the endpoint would
// read as one packet and a dropped tail.
func TestASplitPacketIsHeldUntilItIsWhole(t *testing.T) {
	relayHeader, ctx, err := relayContext(tagIntermediate, 2)
	if err != nil {
		t.Fatal(err)
	}
	split, err := newSplitter(tagIntermediate, relayHeader)
	if err != nil {
		t.Fatal(err)
	}

	body := bytes.Repeat([]byte{0x5a}, 30)
	var plain []byte
	plain = binary.LittleEndian.AppendUint32(plain, uint32(len(body)))
	plain = append(plain, body...)
	cipherText := encrypt(ctx.encrypt, plain)

	if frames, _ := split.split(cipherText[:10]); len(frames) != 0 {
		t.Errorf("a partial packet was framed into %d pieces", len(frames))
	}
	frames, _ := split.split(cipherText[10:])
	if len(frames) != 1 {
		t.Fatalf("the completed packet came out in %d frames", len(frames))
	}
	if !bytes.Equal(frames[0], cipherText) {
		t.Error("the framed packet is not the whole of what went in")
	}
}

// Two packets in one chunk come out as two frames: the endpoint reads one
// packet per frame and drops the rest, so two in a frame lose the second.
func TestTwoPacketsInAChunkComeOutAsTwoFrames(t *testing.T) {
	relayHeader, ctx, err := relayContext(tagAbridged, 1)
	if err != nil {
		t.Fatal(err)
	}
	split, err := newSplitter(tagAbridged, relayHeader)
	if err != nil {
		t.Fatal(err)
	}

	// Abridged: a one-byte length in units of four, then the body.
	var plain []byte
	for _, words := range []int{4, 6} {
		plain = append(plain, byte(words))
		plain = append(plain, bytes.Repeat([]byte{0x11}, words*4)...)
	}
	frames, _ := split.split(encrypt(ctx.encrypt, plain))
	if len(frames) != 2 {
		t.Fatalf("two packets came out in %d frames", len(frames))
	}
	if len(frames[0]) != 1+16 || len(frames[1]) != 1+24 {
		t.Errorf("the frames are %d and %d bytes", len(frames[0]), len(frames[1]))
	}
}

func TestAPacketDeclaredPastTheLimitIsRefused(t *testing.T) {
	first := []byte{1, 0x11, 0x11, 0x11, 0x11}
	for name, c := range map[string]struct {
		tag     [4]byte
		head    []byte
		refused bool
	}{
		"abridged":                  {tagAbridged, []byte{0x7f, 0x00, 0x00, 0x40}, true},
		"abridged at the limit":     {tagAbridged, []byte{0x7f, 0xff, 0xff, 0x3f}, false},
		"intermediate":              {tagIntermediate, binary.LittleEndian.AppendUint32(nil, maxMessage-3), true},
		"intermediate at the limit": {tagIntermediate, binary.LittleEndian.AppendUint32(nil, maxMessage-4), false},
		"padded":                    {tagPadded, []byte{0xff, 0xff, 0xff, 0x7f}, true},
	} {
		t.Run(name, func(t *testing.T) {
			relayHeader, ctx, err := relayContext(c.tag, 2)
			if err != nil {
				t.Fatal(err)
			}
			split, err := newSplitter(c.tag, relayHeader)
			if err != nil {
				t.Fatal(err)
			}
			packet := first
			if c.tag != tagAbridged {
				packet = append([]byte{4, 0, 0, 0}, first[1:]...)
			}

			frames, err := split.split(encrypt(ctx.encrypt, append(bytes.Clone(packet), c.head...)))

			if len(frames) != 1 || len(frames[0]) != len(packet) {
				t.Errorf("the packet before it came out as %d frames", len(frames))
			}
			if refused := err != nil; refused != c.refused {
				t.Errorf("refused = %v", refused)
			}
		})
	}
}

func encrypt(stream cipher.Stream, plain []byte) []byte {
	out := make([]byte, len(plain))
	stream.XORKeyStream(out, plain)
	return out
}

type packetSource struct {
	net.Conn
	packet  []byte
	encrypt cipher.Stream
	left    int
	offset  int
}

func (s *packetSource) Read(buffer []byte) (int, error) {
	if s.left == 0 {
		return 0, io.EOF
	}
	count := copy(buffer, s.packet[s.offset:])
	s.encrypt.XORKeyStream(buffer[:count], buffer[:count])
	if s.offset += count; s.offset == len(s.packet) {
		s.offset = 0
		s.left--
	}
	return count, nil
}

func (s *packetSource) Close() error { return nil }

type discarding struct {
	net.Conn
	closed chan struct{}
	once   sync.Once
}

func (d *discarding) Write(data []byte) (int, error)   { return len(data), nil }
func (d *discarding) SetWriteDeadline(time.Time) error { return nil }

func (d *discarding) Read([]byte) (int, error) {
	<-d.closed
	return 0, net.ErrClosed
}

func (d *discarding) Close() error {
	d.once.Do(func() { close(d.closed) })
	return nil
}

func BenchmarkPacketsToTheEndpoint(b *testing.B) {
	for _, size := range []int{1 << 10, 32 << 10} {
		b.Run(fmt.Sprintf("%dKiB", size>>10), func(b *testing.B) {
			header := make([]byte, headerLen)
			if _, err := rand.Read(header); err != nil {
				b.Fatal(err)
			}
			encrypt, err := newStream(header[keyOffset:keyOffset+keyLen], header[keyOffset+keyLen:keyIVEnd])
			if err != nil {
				b.Fatal(err)
			}
			decrypt, _ := newStream(header[keyOffset:keyOffset+keyLen], header[keyOffset+keyLen:keyIVEnd])
			relayHeader, datacenter, err := relayContext(tagIntermediate, 2)
			if err != nil {
				b.Fatal(err)
			}
			split, err := newSplitter(tagIntermediate, relayHeader)
			if err != nil {
				b.Fatal(err)
			}
			packet := make([]byte, size)
			binary.LittleEndian.PutUint32(packet, uint32(size-4))
			client := &packetSource{packet: packet, encrypt: encrypt, left: b.N}
			connection := &discarding{closed: make(chan struct{})}
			ws := &webSocket{connection: connection, reader: bufio.NewReader(connection)}
			b.SetBytes(int64(size))
			b.ReportAllocs()

			r().bridge(b.Context(), client, ws, relayHeader, keystreams{decrypt: decrypt}, datacenter, split)
		})
	}
}

func TestPacketsLeaveWholeHoweverTheStreamIsRead(t *testing.T) {
	sizes := []int{4, 124, 128, 1024, 65536, 70000, 8}
	for _, tag := range [][4]byte{tagAbridged, tagIntermediate} {
		for _, read := range []int{1, 7, 1000, relayBuffer, 1 << 20} {
			t.Run(fmt.Sprintf("%x by %d", tag[0], read), func(t *testing.T) {
				relayHeader, ctx, err := relayContext(tag, 2)
				if err != nil {
					t.Fatal(err)
				}
				split, err := newSplitter(tag, relayHeader)
				if err != nil {
					t.Fatal(err)
				}
				var plain []byte
				var ends []int
				for index, size := range sizes {
					switch {
					case tag == tagIntermediate:
						plain = binary.LittleEndian.AppendUint32(plain, uint32(size))
					case size/4 < 0x7f:
						plain = append(plain, byte(size/4))
					default:
						plain = append(plain, 0x7f, byte(size/4), byte(size/4>>8), byte(size/4>>16))
					}
					plain = append(plain, bytes.Repeat([]byte{byte(index + 1)}, size)...)
					ends = append(ends, len(plain))
				}
				cipherText := encrypt(ctx.encrypt, plain)

				var wire bytes.Buffer
				ws := &webSocket{connection: &recording{to: &wire}}
				buffer := make([]byte, read)
				for source := bytes.NewReader(cipherText); source.Len() > 0; {
					count, _ := source.Read(buffer)
					packets, err := split.split(buffer[:count])
					if err != nil {
						t.Fatal(err)
					}
					for _, packet := range packets {
						if err := ws.sendBinary(packet); err != nil {
							t.Fatal(err)
						}
					}
				}

				reader, start := bufio.NewReader(&wire), 0
				for _, end := range ends {
					if _, frame, err := readMaskedFrame(reader); err != nil || !bytes.Equal(frame, cipherText[start:end]) {
						t.Fatalf("the packet ending at %d came out as %d bytes, %v", end, len(frame), err)
					}
					start = end
				}
				if reader.Buffered() != 0 || len(split.flush()) != 0 {
					t.Error("something followed the last packet")
				}
			})
		}
	}
}

type recording struct {
	net.Conn
	to *bytes.Buffer
}

func (r *recording) Write(data []byte) (int, error) { return r.to.Write(data) }
