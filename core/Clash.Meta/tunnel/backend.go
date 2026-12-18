package tunnel

import (
	"github.com/metacubex/mihomo/component/resolver"
	C "github.com/metacubex/mihomo/constant"
	stdatomic "sync/atomic"
)

type backendRoute struct{ proxy C.Proxy }

var appBackend stdatomic.Pointer[backendRoute]

// SetAppBackend bypasses policy evaluation in the TUN frontend.
// A nil proxy with enabled=true is a closed gate, including during rollback.
func SetAppBackend(enabled bool, proxy C.Proxy) {
	if enabled && proxy == nil {
		resolver.PauseAppDNS(true)
	}
	if !enabled {
		appBackend.Store(nil)
		resolver.PauseAppDNS(false)
		return
	}
	appBackend.Store(&backendRoute{proxy: proxy})
	if proxy != nil {
		resolver.PauseAppDNS(false)
	}
}

// SOCKS packetSender only writes IP addresses. Never erase a domain policy.
func rejectAppDatagram(meta *C.Metadata) bool {
	route := appBackend.Load()
	return route != nil && (route.proxy == nil || meta.Host != "" || resolver.IsFakeIP(meta.DstIP))
}
