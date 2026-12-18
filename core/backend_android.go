//go:build android && cgo

package main

import "C"
import (
	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/tunnel"
)

//export setAppBackend
func setAppBackend(port C.int, key *C.char) bool {
	tunLock.Lock()
	defer tunLock.Unlock()
	if port <= 0 {
		tunnel.SetAppBackend(port < 0, nil)
		closeConnections()
		return true
	}
	if port > 65535 || key == nil || len(C.GoString(key)) < 24 {
		return false
	}
	proxy, err := outbound.NewSocks5(outbound.Socks5Option{
		Name: "VynBox VPN", Server: "127.0.0.1", Port: int(port),
		UserName: "vyn", Password: C.GoString(key), UDP: true,
	})
	if err != nil {
		return false
	}
	tunnel.SetAppBackend(true, adapter.NewProxy(proxy))
	closeConnections()
	return true
}
