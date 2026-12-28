// Command xray_stand runs the engines' xray-core with one document read from stdin.
package main

import (
	"log"
	"os"
	"os/signal"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

func main() {
	config, err := serial.LoadJSONConfig(os.Stdin)
	if err != nil {
		log.Fatal(err)
	}
	instance, err := core.New(config)
	if err != nil {
		log.Fatal(err)
	}
	if err := instance.Start(); err != nil {
		log.Fatal(err)
	}
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt)
	<-stop
	_ = instance.Close()
}
