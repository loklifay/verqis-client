module verqis.local/dpiprobe

go 1.27.5

require (
	github.com/refraction-networking/utls v1.8.3-0.20261118233537-360383f893fb
	golang.org/x/net v0.65.0
	verqis.local/netkit v0.0.0
)

require (
	github.com/klauspost/compress v1.21.0 // indirect
	github.com/molecule-man/go-brrr v1.3.1 // indirect
	golang.org/x/crypto v0.62.0 // indirect
	golang.org/x/sys v0.51.0 // indirect
	golang.org/x/text v0.45.0 // indirect
)

replace verqis.local/netkit => ../netkit
