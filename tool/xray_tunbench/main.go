// Command xray_tunbench runs a copy of xray-core with its tun inbound on a descriptor.
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"strconv"
	"syscall"

	"github.com/xtls/xray-core/app/proxyman"
	"github.com/xtls/xray-core/common/platform"
	"github.com/xtls/xray-core/common/serial"
	"github.com/xtls/xray-core/core"
	confserial "github.com/xtls/xray-core/infra/conf/serial"
	"github.com/xtls/xray-core/proxy"
	"github.com/xtls/xray-core/proxy/tun"
	"golang.org/x/sys/unix"
	"google.golang.org/protobuf/proto"
)

// The patched core leaves the tun inbound to whoever reads an interface.
func init() {
	core.ProxyInbounds[serial.GetMessageType((*tun.Config)(nil))] = core.ProxyInboundCreator{
		NewConfig: func() proto.Message { return new(tun.Config) },
		Build: func(ctx context.Context, config proto.Message) (proxy.Inbound, error) {
			built, ok := config.(*tun.Config)
			if !ok {
				return nil, fmt.Errorf("a tun inbound of %T", config)
			}
			return tun.New(ctx, built)
		},
	}
}

func main() {
	document := flag.String("config", "", "the document with the outbounds")
	name := flag.String("tun", "xt0", "an existing tun to attach to")
	mtu := flag.Uint("mtu", 1500, "")
	flag.Parse()

	// No IFF_VNET_HDR, as on Android, so no segment the core reads exceeds the MTU.
	descriptor, err := unix.Open("/dev/net/tun", unix.O_RDWR|unix.O_CLOEXEC, 0)
	if err != nil {
		log.Fatal(err)
	}
	request, err := unix.NewIfreq(*name)
	if err != nil {
		log.Fatal(err)
	}
	request.SetUint16(unix.IFF_TUN | unix.IFF_NO_PI)
	if err := unix.IoctlIfreq(descriptor, unix.TUNSETIFF, request); err != nil {
		log.Fatal(err)
	}
	if err := os.Setenv(platform.TunFdKey, strconv.Itoa(descriptor)); err != nil {
		log.Fatal(err)
	}

	file, err := os.Open(*document)
	if err != nil {
		log.Fatal(err)
	}
	decoded, err := confserial.DecodeJSONConfig(file)
	if err != nil {
		log.Fatal(err)
	}
	config, err := decoded.Build()
	if err != nil {
		log.Fatal(err)
	}
	config.Inbound = append(config.Inbound, &core.InboundHandlerConfig{
		Tag:              "tun-in",
		ReceiverSettings: serial.ToTypedMessage(&proxyman.ReceiverConfig{}),
		ProxySettings:    serial.ToTypedMessage(&tun.Config{Name: *name, MTU: uint32(*mtu)}),
	})
	instance, err := core.New(config)
	if err != nil {
		log.Fatal(err)
	}
	if err := instance.Start(); err != nil {
		log.Fatal(err)
	}
	os.Stdout.WriteString("ready\n")

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGTERM, syscall.SIGINT)
	<-stop
	_ = instance.Close()
}
