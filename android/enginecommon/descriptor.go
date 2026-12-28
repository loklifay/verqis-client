package enginecommon

import "os"

// CloseDescriptor closes the interface the caller detached. Kotlin no longer holds it,
// so an unclosed one blackholes every packet until the process dies.
// It uses `os.NewFile` so the same line builds on the test host.
func CloseDescriptor(descriptor int32) {
	if descriptor < 0 {
		return
	}
	_ = os.NewFile(uintptr(descriptor), "tun").Close()
}
