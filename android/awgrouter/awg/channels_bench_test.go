package awg

import (
	"fmt"
	"net"
	"testing"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

// The second copy leaves only once the first link's Send has returned, so what
// it waits for is exactly this: one batch through a real socket of the device.
func BenchmarkOneLinkSend(b *testing.B) {
	for _, batch := range []int{1, 8, 32} {
		b.Run(fmt.Sprintf("batch-%d", batch), func(b *testing.B) {
			sink, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
			if err != nil {
				b.Fatal(err)
			}
			defer sink.Close()
			go func() {
				buffer := make([]byte, 65536)
				for {
					if _, _, err := sink.ReadFromUDP(buffer); err != nil {
						return
					}
				}
			}()

			bind := conn.NewStdNetBind()
			if _, _, err = bind.Open(0); err != nil {
				b.Fatal(err)
			}
			defer bind.Close()
			endpoint, err := bind.ParseEndpoint(sink.LocalAddr().String())
			if err != nil {
				b.Fatal(err)
			}
			buffers := make([][]byte, batch)
			for i := range buffers {
				buffers[i] = make([]byte, 1280)
			}
			b.SetBytes(int64(batch * 1280))
			b.ResetTimer()
			for b.Loop() {
				if err := bind.Send(buffers, endpoint); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}
