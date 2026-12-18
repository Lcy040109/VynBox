package tunnel

import (
	C "github.com/metacubex/mihomo/constant"
	stdatomic "sync/atomic"
)

type backendRoute struct{ proxy C.Proxy }

var appBackend stdatomic.Pointer[backendRoute]

// SetAppBackend bypasses policy evaluation in the TUN frontend.
// A nil proxy with enabled=true is a closed gate, including during rollback.
func SetAppBackend(enabled bool, proxy C.Proxy) {
	if !enabled {
		appBackend.Store(nil)
		return
	}
	appBackend.Store(&backendRoute{proxy: proxy})
}
