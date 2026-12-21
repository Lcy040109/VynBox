//go:build vynapple && with_gvisor

package main

import (
	"context"
	"net/netip"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	C "github.com/metacubex/mihomo/constant"
	SB "github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	h "github.com/sagernet/sing-box/protocol/http"
	"github.com/sagernet/sing-box/protocol/socks"
	M "github.com/sagernet/sing/common/metadata"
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

func appleSingProxy(p map[string]any, name, server string, port uint16) (C.Proxy, error) {
	ip, err := netip.ParseAddr(server)
	if err != nil || ip.Zone() != "" || ip.IsUnspecified() {
		return nil, invalid
	}
	for key, value := range p {
		switch key {
		case "name", "server", "port", "type":
		case "username", "password":
			if _, ok := value.(string); !ok {
				return nil, invalid
			}
		case "udp":
			if _, ok := value.(bool); !ok {
				return nil, invalid
			}
		case "tls", "skip-cert-verify":
			if value != false {
				return nil, invalid
			}
		default:
			return nil, invalid
		}
	}
	user, _ := p["username"].(string)
	pass, _ := p["password"].(string)
	if user == "" && pass != "" {
		return nil, invalid
	}
	address := option.ServerOptions{Server: server, ServerPort: port}
	ctx := context.Background()
	logger := log.NewNOPFactory().Logger()
	base := outbound.BaseOption{Name: name, Addr: address.Build().String()}
	var client SB.Outbound
	switch p["type"] {
	case "socks5":
		if len(user) > 255 || len(pass) > 255 {
			return nil, invalid
		}
		base.Type = C.Socks5
		base.UDP = p["udp"] == true
		client, err = socks.NewOutbound(ctx, nil, logger, name, option.SOCKSOutboundOptions{ServerOptions: address, Username: user, Password: pass, Version: "5"})
	case "http":
		base.Type = C.Http
		client, err = h.NewOutbound(ctx, nil, logger, name, option.HTTPOutboundOptions{ServerOptions: address, Username: user, Password: pass})
	default:
		return nil, invalid
	}
	if err != nil {
		return nil, invalid
	}
	return adapter.NewProxy(&appleSing{outbound.NewBase(base), client}), nil
}
