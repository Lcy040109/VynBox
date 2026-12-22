//go:build vynapple && with_gvisor

// Built as a separate static archive. No external process, listener or private
// Apple file descriptor is involved. The only ingress is NEPacketTunnelFlow.
package main

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/netip"
	"runtime/debug"
	"strconv"
	"strings"
	"time"

	"github.com/metacubex/gvisor/pkg/buffer"
	"github.com/metacubex/gvisor/pkg/tcpip/header"
	"github.com/metacubex/gvisor/pkg/tcpip/link/channel"
	"github.com/metacubex/gvisor/pkg/tcpip/stack"
	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/component/process"
	"github.com/metacubex/mihomo/component/proxydialer"
	"github.com/metacubex/mihomo/component/resolver"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/listener/sing"
	st "github.com/metacubex/mihomo/listener/sing_tun"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
	tun "github.com/metacubex/sing-tun"
	"github.com/metacubex/sing/common/buf"
	M "github.com/metacubex/sing/common/metadata"
	N "github.com/metacubex/sing/common/network"
)

func init() {
	log.SetLevel(log.SILENT)
	// This archive owns both default routes. Mihomo otherwise rejects public
	// IPv6 datagrams on TUN before they reach the selected proxy.
	resolver.DisableIPv6 = false
}

var invalid = errors.New("invalid local route")

type selection struct {
	Engine   string           `json:"engine,omitempty"`
	Selected string           `json:"selected"`
	Proxies  []map[string]any `json:"proxies"`
}

// Only accept a bounded chain. Never run arbitrary listeners, scripts,
// external controllers, providers or rules from imported content.
func prepare(data []byte) (map[string]C.Proxy, error) {
	proxies, cleanup, err := parseSelectionWithCleanup(data, tunnel.Tunnel, nil)
	if err == nil {
		cleanup()
	}
	return proxies, err
}

// Probing must not replace the active tunnel or install a global route.
type probeRoute struct {
	C.Tunnel
	entries map[string]C.Proxy
}

func (r *probeRoute) Proxies() map[string]C.Proxy { return r.entries }

func checkPath(data []byte, url string, roots *tls.Config) (int, error) {
	route := &probeRoute{Tunnel: tunnel.Tunnel}
	entries, cleanup, err := parseSelectionWithCleanup(data, route, nil)
	if err != nil {
		return 0, invalid
	}
	defer cleanup()
	route.entries = entries
	transport := &http.Transport{
		DialContext:     proxydialer.New(entries["GLOBAL"], false).DialContext,
		TLSClientConfig: roots, DisableKeepAlives: true, DisableCompression: true,
		MaxResponseHeaderBytes: 16384,
	}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport, Timeout: 12 * time.Second,
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse }}
	begin := time.Now()
	response, err := client.Get(url)
	if err != nil {
		return 0, invalid
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusNoContent {
		return 0, invalid
	}
	return max(1, int(time.Since(begin).Milliseconds())), nil
}

func parseSelection(data []byte, route C.Tunnel) (map[string]C.Proxy, error) {
	proxies, _, err := parseSelectionWithCleanup(data, route, nil)
	return proxies, err
}

func parseSelectionWithPool(data []byte, route C.Tunnel, roots *x509.CertPool) (map[string]C.Proxy, error) {
	proxies, _, err := parseSelectionWithCleanup(data, route, roots)
	return proxies, err
}

func parseApplePort(raw any) (uint16, bool) {
	port, ok := raw.(float64)
	if !ok {
		text, _ := raw.(string)
		value, err := strconv.ParseUint(text, 10, 16)
		if err != nil {
			return 0, false
		}
		port = float64(value)
	}
	if port < 1 || port > 65535 || port != float64(int(port)) {
		return 0, false
	}
	return uint16(port), true
}

func parseSelectionWithCleanup(data []byte, route C.Tunnel, roots *x509.CertPool) (map[string]C.Proxy, func(), error) {
	noop := func() {}
	var cfg selection
	if len(data) > 512*1024 || json.Unmarshal(data, &cfg) != nil || len(cfg.Proxies) == 0 || len(cfg.Proxies) > 256 || cfg.Selected == "" {
		return nil, noop, invalid
	}
	if cfg.Engine != "" && cfg.Engine != "mihomo" && cfg.Engine != "sing-box" {
		return nil, noop, invalid
	}
	proxies := make(map[string]C.Proxy)
	raw := make(map[string]map[string]any, len(cfg.Proxies))
	next := make(map[string]string)
	for _, p := range cfg.Proxies {
		name, _ := p["name"].(string)
		if strings.TrimSpace(name) == "" || raw[name] != nil {
			return nil, noop, invalid
		}
		switch strings.ToUpper(name) {
		case "DIRECT", "REJECT", "GLOBAL", "PASS", "COMPATIBLE":
			return nil, noop, invalid
		}
		server, _ := p["server"].(string)
		if _, ok := parseApplePort(p["port"]); !ok || strings.TrimSpace(server) == "" || strings.ContainsAny(server, "\r\n\x00") {
			return nil, noop, invalid
		}
		switch p["type"] {
		case "http", "socks5", "ss", "ssr", "vmess", "vless", "trojan", "tuic", "hysteria", "hysteria2":
		default:
			return nil, noop, invalid
		}
		if val, ok := p["dialer-proxy"]; ok {
			target, ok := val.(string)
			if !ok || target == "" {
				return nil, noop, invalid
			}
			next[name] = target
		}
		if !safeFields(p) {
			return nil, noop, invalid
		}
		raw[name] = p
		if cfg.Engine != "sing-box" {
			proxy, err := adapter.ParseProxy(p, adapter.WithTunnelForAPI(route))
			if err != nil || proxy.Name() != name {
				return nil, noop, invalid
			}
			proxies[name] = proxy
		}
	}
	for start := range raw {
		for name, depth := start, 0; name != ""; name, depth = next[name], depth+1 {
			if depth >= 8 || raw[name] == nil {
				return nil, noop, invalid
			}
		}
	}
	if raw[cfg.Selected] == nil {
		return nil, noop, invalid
	}
	cleanup := noop
	if cfg.Engine == "sing-box" {
		var err error
		proxies, cleanup, err = buildAppleSingProxies(raw, next, roots)
		if err != nil {
			return nil, noop, invalid
		}
	}
	proxies["GLOBAL"] = proxies[cfg.Selected]
	return proxies, cleanup, nil
}

func safeFields(v any) bool {
	switch x := v.(type) {
	case map[string]any:
		for k, v := range x {
			switch strings.ToLower(strings.ReplaceAll(k, "_", "-")) {
			case "skip-cert-verify", "allow-insecure", "insecure":
				if v != false {
					return false
				}
			case "interface-name", "routing-mark", "private-key-path", "certificate", "private-key", "ca", "ca-str", "dialerproxy":
				return false
			}
			if !safeFields(v) {
				return false
			}
		}
	case []any:
		for _, v := range x {
			if !safeFields(v) {
				return false
			}
		}
	}
	return true
}

type appleDevice struct {
	ep      *channel.Endpoint
	ctx     context.Context
	cancel  context.CancelFunc
	network tun.Stack
	cleanup func()
}

func (d *appleDevice) Read([]byte) (int, error)                     { return 0, io.ErrClosedPipe }
func (d *appleDevice) Write(data []byte) (int, error)               { return 0, io.ErrClosedPipe }
func (d *appleDevice) WritePacket(*stack.PacketBuffer) (int, error) { return 0, io.ErrClosedPipe }
func (d *appleDevice) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	return d.ep, stack.NICOptions{}, nil
}
func (d *appleDevice) Close() error {
	tunnel.OnSuspend()
	d.cancel()
	if d.network != nil {
		_ = d.network.Close()
	}
	d.ep.Close()
	statistic.DefaultManager.Range(func(t statistic.Tracker) bool { _ = t.Close(); return true })
	if d.cleanup != nil {
		d.cleanup()
		d.cleanup = nil
	}
	return nil
}

func openFlow(data []byte) (*appleDevice, error) {
	proxies, cleanup, err := parseSelectionWithCleanup(data, tunnel.Tunnel, nil)
	if err != nil {
		return nil, err
	}
	debug.SetMemoryLimit(28 << 20)
	ctx, cancel := context.WithCancel(context.Background())
	d := &appleDevice{ctx: ctx, cancel: cancel, ep: channel.New(96, 1280, ""), cleanup: cleanup}
	h, err := sing.NewListenerHandler(sing.ListenerConfig{Tunnel: tunnel.Tunnel, Type: C.TUN})
	if err != nil {
		cancel()
		return nil, err
	}
	v4 := []netip.Prefix{netip.MustParsePrefix("198.18.0.1/30")}
	v6 := []netip.Prefix{netip.MustParsePrefix("fd00:76:79::1/126")}
	handler := &appleHandler{ListenerHandler: &st.ListenerHandler{ListenerHandler: h, Inet4Address: v4, Inet6Address: v6, DisableICMPForwarding: true}, proxy: proxies["GLOBAL"], slots: make(chan struct{}, 12)}
	d.network, err = tun.NewStack("gvisor", tun.StackOptions{
		Context: ctx, Tun: d, TunOptions: tun.Options{MTU: 1280, Inet4Address: v4, Inet6Address: v6},
		Handler: handler, Logger: log.SingLogger, UDPTimeout: 30 * time.Second, ICMPTimeout: 5 * time.Second})
	if err == nil {
		err = d.network.Start()
	}
	if err != nil {
		d.Close()
		return nil, err
	}
	tunnel.SetFindProcessMode(process.FindProcessOff)
	tunnel.UpdateProxies(proxies, nil)
	tunnel.SetMode(tunnel.Global)
	tunnel.OnRunning()
	return d, nil
}

func (d *appleDevice) input(data []byte) bool {
	if len(data) < 20 || len(data) > 1280 {
		return false
	}
	proto := header.IPv4ProtocolNumber
	switch data[0] >> 4 {
	case 4:
	case 6:
		if len(data) < 40 {
			return false
		}
		proto = header.IPv6ProtocolNumber
	default:
		return false
	}
	p := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(data)})
	defer p.DecRef()
	d.ep.InjectInbound(proto, p)
	return true
}

func (d *appleDevice) output() []byte {
	p := d.ep.ReadContext(d.ctx)
	if p == nil {
		return nil
	}
	defer p.DecRef()
	b := p.ToView()
	defer b.Release()
	return append([]byte(nil), b.AsSlice()...)
}

type appleHandler struct {
	*st.ListenerHandler
	proxy C.Proxy
	slots chan struct{}
}

// Send the configured DNS server's UDP queries as DNS-over-TCP through
// the same selected outbound. TCP-only front proxies cannot leak to local DNS.
func (h *appleHandler) NewPacket(ctx context.Context, key netip.AddrPort, b *buf.Buffer, m M.Metadata, init func(N.PacketConn) N.PacketWriter) {
	if m.Destination.AddrPort() != netip.MustParseAddrPort("1.1.1.1:53") {
		h.ListenerHandler.NewPacket(ctx, key, b, m, init)
		return
	}
	defer b.Release()
	if b.Len() < 12 || b.Len() > 1232 {
		return
	}
	select {
	case h.slots <- struct{}{}:
	default:
		return
	}
	query := append([]byte(nil), b.Bytes()...)
	w := init(nil)
	go func() {
		defer func() { <-h.slots }()
		answer := dnsTCP(ctx, h.proxy, query)
		if answer == nil {
			return
		}
		out := buf.NewSize(len(answer) + N.CalculateFrontHeadroom(w) + N.CalculateRearHeadroom(w))
		out.Resize(N.CalculateFrontHeadroom(w), 0)
		_, _ = out.Write(answer)
		if err := w.WritePacket(out, m.Destination); err != nil {
			out.Release()
		}
	}()
}

func dnsTCP(ctx context.Context, proxy C.Proxy, query []byte) []byte {
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	conn, err := proxydialer.New(proxy, false).DialContext(ctx, "tcp", "1.1.1.1:53")
	if err != nil {
		return nil
	}
	defer conn.Close()
	deadline, _ := ctx.Deadline()
	_ = conn.SetDeadline(deadline)
	hdr := make([]byte, 2)
	binary.BigEndian.PutUint16(hdr, uint16(len(query)))
	if _, err = conn.Write(append(hdr, query...)); err != nil {
		return nil
	}
	if _, err = io.ReadFull(conn, hdr); err != nil {
		return nil
	}
	n := int(binary.BigEndian.Uint16(hdr))
	if n < 12 {
		return nil
	}
	if n > 1232 {
		query[2] |= 0x82
		return query
	}
	answer := make([]byte, n)
	if _, err = io.ReadFull(conn, answer); err != nil || answer[0] != query[0] || answer[1] != query[1] || answer[2]&0x80 == 0 {
		return nil
	}
	return answer
}
