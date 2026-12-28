package main

import (
	"fmt"
	"log"
	"os"
	"strings"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/tuntest"

	"verqis.local/netkit/loopbind"
)

// Prints its listening port, then serves the UAPI file given as the argument until killed.
func main() {
	uapi, err := os.ReadFile(os.Args[1])
	if err != nil {
		panic(err)
	}
	tun := tuntest.NewChannelTUN()
	logger := &device.Logger{
		Verbosef: log.New(os.Stderr, "peer ", 0).Printf,
		Errorf:   log.New(os.Stderr, "peer ERR ", 0).Printf,
	}
	dev := device.NewDevice(tun.TUN(), loopbind.New(), logger)
	if err := dev.IpcSet(string(uapi)); err != nil {
		panic(err)
	}
	if err := dev.Up(); err != nil {
		panic(err)
	}
	state, err := dev.IpcGet()
	if err != nil {
		panic(err)
	}
	for _, line := range strings.Split(state, "\n") {
		if strings.HasPrefix(line, "listen_port=") {
			fmt.Println(line)
		}
	}
	fmt.Println("ready")
	os.Stdout.Sync()
	select {}
}
