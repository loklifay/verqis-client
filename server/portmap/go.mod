module verqis.local/portmap

go 1.26

toolchain go1.27.5

// Go 1.24+ listens with MPTCP by default. An IPv4 MPTCP listener is a remote root on unpatched kernels (CVE-2026-98432).
godebug multipathtcp=0
