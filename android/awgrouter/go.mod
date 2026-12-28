module verqis-awg-router

go 1.27.5

require (
	github.com/amnezia-vpn/amnezia-tun2socks/v2 v2.6.2
	github.com/amnezia-vpn/amneziawg-go/v3 v3.1.20261221
	golang.org/x/net v0.65.0
	golang.org/x/sys v0.51.0
	gvisor.dev/gvisor v0.0.0-20261207190725-21561587f515
	verqis.local/dpi v0.0.0
	verqis.local/dpiprobe v0.0.0
	verqis.local/enginecommon v0.0.0
	verqis.local/netkit v0.0.0
	verqis.local/pqpsk v0.0.0
	verqis.local/wgextras v0.0.0
)

require (
	github.com/google/btree v1.1.3 // indirect
	github.com/klauspost/compress v1.21.0 // indirect
	github.com/molecule-man/go-brrr v1.3.1 // indirect
	github.com/refraction-networking/utls v1.8.3-0.20261118233537-360383f893fb // indirect
	golang.org/x/crypto v0.62.0 // indirect
	golang.org/x/exp v0.0.0-20260212183809-81e46e3db34a // indirect
	golang.org/x/mobile v0.0.0-20261210021432-8278c22f72ca // indirect
	golang.org/x/mod v0.44.0 // indirect
	golang.org/x/sync v0.25.0 // indirect
	golang.org/x/text v0.45.0 // indirect
	golang.org/x/time v0.15.0 // indirect
	golang.org/x/tools v0.54.0 // indirect
	golang.zx2c4.com/wintun v0.0.0-20230126152724-0fa3db229ce2 // indirect
)

tool (
	golang.org/x/mobile/cmd/gobind
	golang.org/x/mobile/cmd/gomobile
)

replace verqis.local/dpiprobe => ../../server/dpiprobe

replace verqis.local/enginecommon => ../enginecommon

replace verqis.local/pqpsk => ../../server/pqpsk

replace verqis.local/wgextras => ../../server/wgextras

replace verqis.local/netkit => ../../server/netkit

replace verqis.local/dpi => ../../server/dpi
