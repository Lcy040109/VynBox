//go:build vynapple && with_gvisor

package main

import (
	"context"
	"crypto/x509"
	"net/netip"
	"strings"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	C "github.com/metacubex/mihomo/constant"
	SB "github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	h "github.com/sagernet/sing-box/protocol/http"
	"github.com/sagernet/sing-box/protocol/hysteria2"
	"github.com/sagernet/sing-box/protocol/shadowsocks"
	"github.com/sagernet/sing-box/protocol/socks"
	"github.com/sagernet/sing-box/protocol/trojan"
	"github.com/sagernet/sing-box/protocol/tuic"
	"github.com/sagernet/sing-box/protocol/vless"
	"github.com/sagernet/sing-box/protocol/vmess"
	"github.com/sagernet/sing/common/json/badoption"
	M "github.com/sagernet/sing/common/metadata"
	"github.com/sagernet/sing/service"
)

// The Apple packet stack owns both routes. Only the selected outbound dials.
type appleSing struct {
	*outbound.Base
	client SB.Outbound
}

func (a *appleSing) DialContext(ctx context.Context, m *C.Metadata) (C.Conn, error) {
	c, err := a.client.DialContext(ctx, "tcp", M.ParseSocksaddr(m.RemoteAddress()))
	if err != nil {
		return nil, err
	}
	return outbound.NewConn(c, a), nil
}

func (a *appleSing) ListenPacketContext(ctx context.Context, m *C.Metadata) (C.PacketConn, error) {
	if !a.SupportUDP() || !m.DstIP.IsValid() {
		return nil, invalid
	}
	c, err := a.client.ListenPacket(ctx, M.Socksaddr{Addr: m.DstIP, Port: m.DstPort})
	if err != nil {
		return nil, err
	}
	return outbound.NewPacketConn(c, a), nil
}

type appleOutboundManager struct {
	items map[string]SB.Outbound
	order []SB.Outbound
}

func (m *appleOutboundManager) Start(SB.StartStage, *SB.Scope) error { return nil }
func (m *appleOutboundManager) Outbounds() []SB.Outbound             { return m.order }
func (m *appleOutboundManager) Outbound(tag string) (SB.Outbound, bool) {
	o, ok := m.items[tag]
	return o, ok
}
func (m *appleOutboundManager) Default() SB.Outbound {
	if len(m.order) == 0 {
		return nil
	}
	return m.order[0]
}
func (m *appleOutboundManager) Create(context.Context, SB.Router, log.ContextLogger, string, string, any) error {
	return invalid
}

type appleCertStore struct {
	pool *x509.CertPool
}

func (s appleCertStore) Name() string                               { return "apple-test-certs" }
func (s appleCertStore) Start(SB.StartStage, *SB.Scope) error       { return nil }
func (s appleCertStore) Pool() *x509.CertPool                       { return s.pool }
func (s appleCertStore) ExclusiveAnchors() bool                     { return false }

func buildAppleSingProxies(raw map[string]map[string]any, next map[string]string, roots *x509.CertPool) (map[string]C.Proxy, func(), error) {
	mgr := &appleOutboundManager{items: make(map[string]SB.Outbound, len(raw))}
	logger := log.NewNOPFactory().Logger()
	ctx := service.ContextWith[SB.OutboundManager](context.Background(), mgr)
	if roots != nil {
		ctx = service.ContextWith[SB.CertificateStore](ctx, appleCertStore{pool: roots})
	}
	scope := SB.NewScope(ctx, logger)
	proxies := make(map[string]C.Proxy, len(raw)+1)
	var build func(name string) error
	build = func(name string) error {
		if proxies[name] != nil {
			return nil
		}
		if detour := next[name]; detour != "" {
			if err := build(detour); err != nil {
				return err
			}
		}
		p := raw[name]
		server, _ := p["server"].(string)
		port, ok := parseApplePort(p["port"])
		if !ok {
			return invalid
		}
		client, proxy, err := appleSingProxy(ctx, p, name, server, port, next[name])
		if err != nil || proxy.Name() != name {
			return invalid
		}
		if lc, ok := client.(SB.Lifecycle); ok {
			if err := lc.Start(SB.StartStateInitialize, scope); err != nil {
				return invalid
			}
		}
		mgr.items[name] = client
		mgr.order = append(mgr.order, client)
		proxies[name] = proxy
		return nil
	}
	for name := range raw {
		if err := build(name); err != nil {
			_ = scope.Close()
			return nil, func() {}, invalid
		}
	}
	return proxies, func() { _ = scope.Close() }, nil
}

func validSingServer(server string, chained bool) bool {
	if ip, err := netip.ParseAddr(server); err == nil {
		return ip.Zone() == "" && !ip.IsUnspecified()
	}
	// Direct (non-chained) hops require an IP literal to avoid unproxied local DNS.
	if !chained || len(server) == 0 || len(server) > 253 {
		return false
	}
	if strings.ContainsAny(server, " \t\r\n\x00/:[]@?#\\") {
		return false
	}
	return !strings.HasPrefix(server, ".") && !strings.HasSuffix(server, ".")
}

func singStringSlice(v any) ([]string, bool) {
	if v == nil {
		return nil, true
	}
	list, ok := v.([]any)
	if !ok {
		return nil, false
	}
	out := make([]string, 0, len(list))
	for _, item := range list {
		s, ok := item.(string)
		if !ok || strings.TrimSpace(s) == "" {
			return nil, false
		}
		out = append(out, strings.TrimSpace(s))
	}
	return out, true
}

func singStringMap(v any) (map[string]string, bool) {
	if v == nil {
		return nil, true
	}
	m, ok := v.(map[string]any)
	if !ok {
		return nil, false
	}
	out := make(map[string]string, len(m))
	for k, item := range m {
		s, ok := item.(string)
		if !ok || strings.TrimSpace(k) == "" {
			return nil, false
		}
		out[k] = s
	}
	return out, true
}

func singHTTPHeaders(m map[string]string) badoption.HTTPHeader {
	if len(m) == 0 {
		return nil
	}
	out := make(badoption.HTTPHeader, len(m))
	for k, v := range m {
		out[k] = badoption.Listable[string]{v}
	}
	return out
}

func validSingFingerprint(fp string) bool {
	switch fp {
	case "chrome", "firefox", "edge", "safari", "360", "qq", "ios", "android", "random", "randomized":
		return true
	default:
		return false
	}
}

func parseSingTLS(p map[string]any, forceEnabled, allowReality bool) (*option.OutboundTLSOptions, error) {
	realityRaw, hasReality := p["reality-opts"]
	enabled := forceEnabled || p["tls"] == true || hasReality
	if v, ok := p["tls"]; ok {
		if _, isBool := v.(bool); !isBool {
			return nil, invalid
		}
	}
	fp, hasFP := p["client-fingerprint"].(string)
	if hasFP {
		fp = strings.TrimSpace(strings.ToLower(fp))
	}
	if !enabled {
		for _, k := range []string{"sni", "servername", "alpn", "client-fingerprint", "reality-opts"} {
			if _, has := p[k]; has {
				return nil, invalid
			}
		}
		return nil, nil
	}
	if hasReality && !allowReality {
		return nil, invalid
	}
	if hasFP && fp != "" && !validSingFingerprint(fp) {
		return nil, invalid
	}
	sni, _ := p["sni"].(string)
	if sni == "" {
		sni, _ = p["servername"].(string)
	}
	if strings.ContainsAny(sni, " \t\r\n\x00") {
		return nil, invalid
	}
	alpn, ok := singStringSlice(p["alpn"])
	if !ok {
		return nil, invalid
	}
	opts := &option.OutboundTLSOptions{
		Enabled:    true,
		ServerName: strings.TrimSpace(sni),
		Insecure:   false,
	}
	if len(alpn) > 0 {
		opts.ALPN = badoption.Listable[string](alpn)
	}
	if hasReality {
		rm, ok := realityRaw.(map[string]any)
		if !ok {
			return nil, invalid
		}
		for k := range rm {
			if k != "public-key" && k != "short-id" {
				return nil, invalid
			}
		}
		pubKey, _ := rm["public-key"].(string)
		pubKey = strings.TrimSpace(pubKey)
		if pubKey == "" {
			return nil, invalid
		}
		shortID, _ := rm["short-id"].(string)
		if fp == "" {
			fp = "chrome"
		}
		opts.UTLS = &option.OutboundUTLSOptions{Enabled: true, Fingerprint: fp}
		opts.Reality = &option.OutboundRealityOptions{
			Enabled:   true,
			PublicKey: pubKey,
			ShortID:   strings.TrimSpace(shortID),
		}
	} else if fp != "" {
		opts.UTLS = &option.OutboundUTLSOptions{Enabled: true, Fingerprint: fp}
	}
	return opts, nil
}

func parseSingTransport(p map[string]any) (*option.V2RayTransportOptions, error) {
	netType := "tcp"
	if v, ok := p["network"]; ok {
		s, ok := v.(string)
		if !ok {
			return nil, invalid
		}
		if trimmed := strings.ToLower(strings.TrimSpace(s)); trimmed != "" {
			netType = trimmed
		}
	}
	switch netType {
	case "tcp", "raw":
		if _, has := p["ws-opts"]; has {
			return nil, invalid
		}
		if _, has := p["grpc-opts"]; has {
			return nil, invalid
		}
		return nil, nil
	case "ws":
		if _, has := p["grpc-opts"]; has {
			return nil, invalid
		}
		var rawOpts map[string]any
		if v, ok := p["ws-opts"]; ok {
			m, ok := v.(map[string]any)
			if !ok {
				return nil, invalid
			}
			rawOpts = m
		}
		for k := range rawOpts {
			if k != "path" && k != "headers" {
				return nil, invalid
			}
		}
		path := "/"
		if v, ok := rawOpts["path"]; ok {
			s, ok := v.(string)
			if !ok {
				return nil, invalid
			}
			if s != "" {
				path = s
			}
		}
		hdrs, ok := singStringMap(rawOpts["headers"])
		if !ok {
			return nil, invalid
		}
		return &option.V2RayTransportOptions{
			Type: "ws",
			WebsocketOptions: option.V2RayWebsocketOptions{
				Path:    path,
				Headers: singHTTPHeaders(hdrs),
			},
		}, nil
	case "httpupgrade":
		if _, has := p["grpc-opts"]; has {
			return nil, invalid
		}
		var rawOpts map[string]any
		if v, ok := p["ws-opts"]; ok {
			m, ok := v.(map[string]any)
			if !ok {
				return nil, invalid
			}
			rawOpts = m
		}
		for k := range rawOpts {
			if k != "path" && k != "headers" {
				return nil, invalid
			}
		}
		path := "/"
		if v, ok := rawOpts["path"]; ok {
			s, ok := v.(string)
			if !ok {
				return nil, invalid
			}
			if s != "" {
				path = s
			}
		}
		hdrs, ok := singStringMap(rawOpts["headers"])
		if !ok {
			return nil, invalid
		}
		host := hdrs["Host"]
		if host == "" {
			host = hdrs["host"]
		}
		return &option.V2RayTransportOptions{
			Type: "httpupgrade",
			HTTPUpgradeOptions: option.V2RayHTTPUpgradeOptions{
				Host:    host,
				Path:    path,
				Headers: singHTTPHeaders(hdrs),
			},
		}, nil
	case "grpc":
		if _, has := p["ws-opts"]; has {
			return nil, invalid
		}
		var rawOpts map[string]any
		if v, ok := p["grpc-opts"]; ok {
			m, ok := v.(map[string]any)
			if !ok {
				return nil, invalid
			}
			rawOpts = m
		}
		for k := range rawOpts {
			if k != "grpc-service-name" && k != "service-name" {
				return nil, invalid
			}
		}
		svc, _ := rawOpts["grpc-service-name"].(string)
		if svc == "" {
			svc, _ = rawOpts["service-name"].(string)
		}
		return &option.V2RayTransportOptions{
			Type: "grpc",
			GRPCOptions: option.V2RayGRPCOptions{
				ServiceName: strings.TrimSpace(svc),
			},
		}, nil
	default:
		return nil, invalid
	}
}

func checkSingKeys(p map[string]any, allowed map[string]bool) bool {
	for key, value := range p {
		switch key {
		case "name", "server", "port", "type", "dialer-proxy":
			continue
		case "skip-cert-verify":
			if value != false {
				return false
			}
			continue
		case "udp":
			if _, ok := value.(bool); !ok {
				return false
			}
			continue
		}
		if !allowed[key] {
			return false
		}
		switch key {
		case "username", "password", "cipher", "uuid", "flow", "sni", "servername", "network", "packet-encoding", "client-fingerprint", "obfs", "obfs-password", "congestion-controller", "udp-relay-mode":
			if _, ok := value.(string); !ok {
				return false
			}
		case "tls", "reduce-rtt":
			if _, ok := value.(bool); !ok {
				return false
			}
		case "alpn":
			if _, ok := singStringSlice(value); !ok {
				return false
			}
		case "alterId":
			n, ok := value.(float64)
			if !ok || n < 0 || n > 65535 || n != float64(int(n)) {
				return false
			}
		case "ws-opts", "grpc-opts", "reality-opts":
			if _, ok := value.(map[string]any); !ok {
				return false
			}
		}
	}
	return true
}

func appleSingProxy(ctx context.Context, p map[string]any, name, server string, port uint16, detour string) (SB.Outbound, C.Proxy, error) {
	if !validSingServer(server, detour != "") {
		return nil, nil, invalid
	}
	address := option.ServerOptions{Server: server, ServerPort: port}
	dialerOpts := option.DialerOptions{Detour: detour}
	logger := log.NewNOPFactory().Logger()
	base := outbound.BaseOption{Name: name, Addr: address.Build().String()}
	var (
		client SB.Outbound
		err    error
	)
	switch p["type"] {
	case "socks5":
		if !checkSingKeys(p, map[string]bool{"username": true, "password": true, "tls": true}) {
			return nil, nil, invalid
		}
		if p["tls"] == true {
			return nil, nil, invalid
		}
		user, _ := p["username"].(string)
		pass, _ := p["password"].(string)
		if (user == "" && pass != "") || len(user) > 255 || len(pass) > 255 {
			return nil, nil, invalid
		}
		base.Type = C.Socks5
		base.UDP = p["udp"] == true
		client, err = socks.NewOutbound(ctx, nil, logger, name, option.SOCKSOutboundOptions{
			DialerOptions: dialerOpts,
			ServerOptions: address,
			Username:      user,
			Password:      pass,
			Version:       "5",
		})
	case "http":
		if !checkSingKeys(p, map[string]bool{"username": true, "password": true, "tls": true, "sni": true, "servername": true, "alpn": true, "client-fingerprint": true}) {
			return nil, nil, invalid
		}
		user, _ := p["username"].(string)
		pass, _ := p["password"].(string)
		if user == "" && pass != "" {
			return nil, nil, invalid
		}
		tlsOpts, tlsErr := parseSingTLS(p, false, false)
		if tlsErr != nil {
			return nil, nil, invalid
		}
		base.Type = C.Http
		client, err = h.NewOutbound(ctx, nil, logger, name, option.HTTPOutboundOptions{
			DialerOptions:               dialerOpts,
			ServerOptions:               address,
			Username:                    user,
			Password:                    pass,
			OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsOpts},
		})
	case "ss":
		if !checkSingKeys(p, map[string]bool{"cipher": true, "password": true}) {
			return nil, nil, invalid
		}
		method, _ := p["cipher"].(string)
		pass, _ := p["password"].(string)
		if strings.TrimSpace(method) == "" || pass == "" {
			return nil, nil, invalid
		}
		base.Type = C.Shadowsocks
		base.UDP = p["udp"] == true
		client, err = shadowsocks.NewOutbound(ctx, nil, logger, name, option.ShadowsocksOutboundOptions{
			DialerOptions: dialerOpts,
			ServerOptions: address,
			Method:        strings.TrimSpace(method),
			Password:      pass,
		})
	case "trojan":
		if !checkSingKeys(p, map[string]bool{"password": true, "tls": true, "sni": true, "servername": true, "alpn": true, "client-fingerprint": true, "reality-opts": true, "network": true, "ws-opts": true, "grpc-opts": true}) {
			return nil, nil, invalid
		}
		if v, exists := p["tls"]; exists && v != true {
			return nil, nil, invalid
		}
		pass, _ := p["password"].(string)
		if pass == "" {
			return nil, nil, invalid
		}
		tlsOpts, tlsErr := parseSingTLS(p, true, true)
		if tlsErr != nil {
			return nil, nil, invalid
		}
		transport, trErr := parseSingTransport(p)
		if trErr != nil {
			return nil, nil, invalid
		}
		base.Type = C.Trojan
		base.UDP = p["udp"] == true
		client, err = trojan.NewOutbound(ctx, nil, logger, name, option.TrojanOutboundOptions{
			DialerOptions:               dialerOpts,
			ServerOptions:               address,
			Password:                    pass,
			OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsOpts},
			Transport:                   transport,
		})
	case "vmess":
		if !checkSingKeys(p, map[string]bool{"uuid": true, "alterId": true, "cipher": true, "tls": true, "sni": true, "servername": true, "alpn": true, "client-fingerprint": true, "reality-opts": true, "network": true, "ws-opts": true, "grpc-opts": true, "packet-encoding": true}) {
			return nil, nil, invalid
		}
		uuid, _ := p["uuid"].(string)
		if strings.TrimSpace(uuid) == "" {
			return nil, nil, invalid
		}
		security, _ := p["cipher"].(string)
		switch security {
		case "", "auto", "none", "zero", "aes-128-gcm", "chacha20-poly1305", "aes-128-cfb":
		default:
			return nil, nil, invalid
		}
		packetEnc, _ := p["packet-encoding"].(string)
		switch packetEnc {
		case "", "xudp", "packetaddr":
		default:
			return nil, nil, invalid
		}
		alterID := 0
		if v, ok := p["alterId"].(float64); ok {
			alterID = int(v)
		}
		tlsOpts, tlsErr := parseSingTLS(p, false, true)
		if tlsErr != nil {
			return nil, nil, invalid
		}
		transport, trErr := parseSingTransport(p)
		if trErr != nil {
			return nil, nil, invalid
		}
		base.Type = C.Vmess
		base.UDP = p["udp"] == true
		client, err = vmess.NewOutbound(ctx, nil, logger, name, option.VMessOutboundOptions{
			DialerOptions:               dialerOpts,
			ServerOptions:               address,
			UUID:                        strings.TrimSpace(uuid),
			Security:                    security,
			AlterId:                     alterID,
			PacketEncoding:              packetEnc,
			OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsOpts},
			Transport:                   transport,
		})
	case "vless":
		if !checkSingKeys(p, map[string]bool{"uuid": true, "flow": true, "tls": true, "sni": true, "servername": true, "alpn": true, "client-fingerprint": true, "reality-opts": true, "network": true, "ws-opts": true, "grpc-opts": true, "packet-encoding": true}) {
			return nil, nil, invalid
		}
		uuid, _ := p["uuid"].(string)
		if strings.TrimSpace(uuid) == "" {
			return nil, nil, invalid
		}
		flow, _ := p["flow"].(string)
		if flow != "" && flow != "xtls-rprx-vision" {
			return nil, nil, invalid
		}
		tlsOpts, tlsErr := parseSingTLS(p, false, true)
		if tlsErr != nil {
			return nil, nil, invalid
		}
		if flow != "" && (tlsOpts == nil || !tlsOpts.Enabled) {
			return nil, nil, invalid
		}
		var packetEncPtr *string
		if pe, ok := p["packet-encoding"].(string); ok {
			switch pe {
			case "", "xudp", "packetaddr":
				packetEncPtr = &pe
			default:
				return nil, nil, invalid
			}
		}
		transport, trErr := parseSingTransport(p)
		if trErr != nil {
			return nil, nil, invalid
		}
		base.Type = C.Vless
		base.UDP = p["udp"] == true
		client, err = vless.NewOutbound(ctx, nil, logger, name, option.VLESSOutboundOptions{
			DialerOptions:               dialerOpts,
			ServerOptions:               address,
			UUID:                        strings.TrimSpace(uuid),
			Flow:                        flow,
			PacketEncoding:              packetEncPtr,
			OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsOpts},
			Transport:                   transport,
		})
	case "hysteria2":
		if !checkSingKeys(p, map[string]bool{"password": true, "tls": true, "sni": true, "servername": true, "alpn": true, "client-fingerprint": true, "obfs": true, "obfs-password": true}) {
			return nil, nil, invalid
		}
		if v, exists := p["tls"]; exists && v != true {
			return nil, nil, invalid
		}
		pass, _ := p["password"].(string)
		if pass == "" {
			return nil, nil, invalid
		}
		tlsOpts, tlsErr := parseSingTLS(p, true, false)
		if tlsErr != nil {
			return nil, nil, invalid
		}
		var obfs *option.Hysteria2Obfs
		if obfsType, ok := p["obfs"].(string); ok && strings.TrimSpace(obfsType) != "" {
			obfsType = strings.ToLower(strings.TrimSpace(obfsType))
			obfsPass, _ := p["obfs-password"].(string)
			if obfsType != "salamander" || obfsPass == "" {
				return nil, nil, invalid
			}
			obfs = &option.Hysteria2Obfs{Type: obfsType, Password: obfsPass}
		} else if _, hasPass := p["obfs-password"]; hasPass {
			return nil, nil, invalid
		}
		udpEnabled := p["udp"] == true
		var nets option.NetworkList
		if !udpEnabled {
			nets = option.NetworkList("tcp")
		}
		base.Type = C.Hysteria2
		base.UDP = udpEnabled
		client, err = hysteria2.NewOutbound(ctx, nil, logger, name, option.Hysteria2OutboundOptions{
			DialerOptions:               dialerOpts,
			ServerOptions:               address,
			Password:                    pass,
			Obfs:                        obfs,
			Network:                     nets,
			OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsOpts},
		})
	case "tuic":
		if !checkSingKeys(p, map[string]bool{"uuid": true, "password": true, "tls": true, "sni": true, "servername": true, "alpn": true, "client-fingerprint": true, "congestion-controller": true, "udp-relay-mode": true, "reduce-rtt": true}) {
			return nil, nil, invalid
		}
		if v, exists := p["tls"]; exists && v != true {
			return nil, nil, invalid
		}
		uuid, _ := p["uuid"].(string)
		if strings.TrimSpace(uuid) == "" {
			return nil, nil, invalid
		}
		pass, _ := p["password"].(string)
		cc, _ := p["congestion-controller"].(string)
		cc = strings.ToLower(strings.TrimSpace(cc))
		switch cc {
		case "", "cubic", "new_reno", "bbr":
		default:
			return nil, nil, invalid
		}
		relayMode, _ := p["udp-relay-mode"].(string)
		relayMode = strings.ToLower(strings.TrimSpace(relayMode))
		switch relayMode {
		case "", "native", "quic":
		default:
			return nil, nil, invalid
		}
		tlsOpts, tlsErr := parseSingTLS(p, true, false)
		if tlsErr != nil {
			return nil, nil, invalid
		}
		udpEnabled := p["udp"] == true
		base.Type = C.Tuic
		base.UDP = udpEnabled
		client, err = tuic.NewOutbound(ctx, nil, logger, name, option.TUICOutboundOptions{
			DialerOptions:               dialerOpts,
			ServerOptions:               address,
			UUID:                        strings.TrimSpace(uuid),
			Password:                    pass,
			CongestionControl:           cc,
			UDPRelayMode:                relayMode,
			ZeroRTTHandshake:            p["reduce-rtt"] == true,
			OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsOpts},
		})
	default:
		return nil, nil, invalid
	}
	if err != nil {
		return nil, nil, invalid
	}
	return client, adapter.NewProxy(&appleSing{outbound.NewBase(base), client}), nil
}
