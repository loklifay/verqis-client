module verqis.local/dpi

go 1.27.5

replace (
	verqis.local/dpiprobe => ../dpiprobe
	verqis.local/netkit => ../netkit
)

require (
	golang.org/x/sys v0.51.0
	verqis.local/dpiprobe v0.0.0
	verqis.local/netkit v0.0.0
)

require (
	github.com/klauspost/compress v1.21.0 // indirect
	github.com/molecule-man/go-brrr v1.3.1 // indirect
	github.com/refraction-networking/utls v1.8.3-0.20261118233537-360383f893fb // indirect
	golang.org/x/crypto v0.62.0 // indirect
	golang.org/x/net v0.65.0 // indirect
	golang.org/x/text v0.45.0 // indirect
)
