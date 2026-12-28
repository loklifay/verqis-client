package xrayprobe

import xlog "github.com/xtls/xray-core/common/log"

// Until a core brings a log of its own, the library prints to the standard
// output, every server it dials included.
func init() { xlog.RegisterHandler(quiet{}) }

type quiet struct{}

func (quiet) Handle(xlog.Message) {}

func (quiet) Severity() xlog.Severity { return xlog.Severity_Unknown }
