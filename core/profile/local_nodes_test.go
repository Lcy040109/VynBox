package profile

import (
	"encoding/base64"
	"github.com/metacubex/mihomo/config"
	"strings"
	"testing"
)

func TestLocalNodeCredentials(t *testing.T) {
	for _, url := range []string{"socks5://alice:p%40ss%3Aword@127.0.0.1:1080", "https://alice:p%40ss%3Aword@127.0.0.1:443", "http://alice:p%40ss%3Aword@127.0.0.1:8888", "socks://YWxpY2U6cEBzczp3b3Jk@127.0.0.1:1080"} {
		nodes, _, err := parseNodes(url)
		if err != nil || len(nodes) != 1 {
			t.Fatal("expected one valid node")
		}
		n := nodes[0]
		if n["username"] != "alice" || n["password"] != "p@ss:word" || n["skip-cert-verify"] == true {
			t.Error("authentication or TLS policy changed")
		}
		if url[:5] == "https" && n["tls"] != true {
			t.Error("missing TLS")
		}
	}
}

func TestLocalNodeRouting(t *testing.T) {
	raw := config.DefaultRawConfig()
	raw.ProxyGroup = []map[string]any{{"name": "pick", "type": "select", "x-vynbox-local": true, "proxies": []any{"REJECT"}}}
	node := PatchNode{Proxy: map[string]any{"name": "exit", "type": "http", "server": "127.0.0.1", "port": 8080}, Groups: []string{"pick"}, Dialer: "front"}
	if _, err := ApplyPatch(raw, &PatchParams{Nodes: []PatchNode{node}}); err == nil {
		t.Fatal("missing front must block startup")
	}
	raw.Proxy = nil
	raw.ProxyGroup[0]["proxies"] = []any{"REJECT"}
	front := PatchNode{Proxy: map[string]any{"name": "front", "type": "socks5", "server": "127.0.0.1", "port": 1080}}
	if _, err := ApplyPatch(raw, &PatchParams{Nodes: []PatchNode{node, front}}); err != nil {
		t.Fatal(err)
	}
	members := groupMembers(raw.ProxyGroup[0])
	if len(members) != 1 || members[0] != "exit" || raw.Proxy[0]["dialer-proxy"] != "front" {
		t.Fatal("local route not selected")
	}
}

func TestLocalLinks(t *testing.T) {
	const id = "12345678-1234-4234-9234-123456789012"
	const host = "@127.0.0.1:443"
	vm := base64.StdEncoding.EncodeToString([]byte(`{"v":"2","ps":"vm","add":"127.0.0.1","port":"443","id":"` + id + `","aid":"0","net":"tcp","type":"none"}`))
	for kind, link := range map[string]string{
		"socks5":    "socks5://127.0.0.1:1080",
		"http":      "http://127.0.0.1:8080",
		"vless":     "vless://" + id + host + "?security=tls&type=tcp#vl",
		"vmess":     "vmess://" + vm,
		"trojan":    "trojan://test" + host + "#tr",
		"ss":        "ss://" + base64.StdEncoding.EncodeToString([]byte("aes-128-gcm:test")) + host + "#ss",
		"hysteria2": "hysteria2://test" + host + "?sni=example.invalid#hy",
		"tuic":      "tuic://" + id + ":test" + host + "?sni=example.invalid&congestion_control=bbr&alpn=h3#tuic",
	} {
		nodes, _, err := parseNodes(link)
		if err != nil || len(nodes) != 1 || nodes[0]["type"] != kind {
			t.Errorf("invalid %s node: %v", kind, err)
		} else if (kind == "socks5" || kind == "http") && nodes[0]["username"] != nil {
			t.Error("anonymous node must not require authentication")
		}
	}
}

func TestLocalRuntime(t *testing.T) {
	seed := "mode: rule\nproxies: []\nproxy-groups:\n  - {name: 默认代理, type: select, proxies: [手动选择]}\n  - {name: 手动选择, type: select, x-vynbox-local: true, proxies: [REJECT]}\nrules: [\"MATCH,默认代理\"]\n"
	nodes, _, err := parseNodes("socks5://127.0.0.1:1080#front\nhttps://alice:test@127.0.0.1:443#exit")
	if err != nil || len(nodes) != 2 {
		t.Fatal("invalid links")
	}
	patch := &PatchParams{Nodes: []PatchNode{{Proxy: nodes[0], Groups: []string{"手动选择"}}, {Proxy: nodes[1], Dialer: "front", Landing: true, Groups: []string{"手动选择", "默认代理"}}}}
	out := runtimeConfigFor(t, "local.yaml", seed, patch)
	if strings.Contains(out, "REJECT") || !strings.Contains(out, "dialer-proxy: front") {
		t.Fatal("missing route")
	}
	if _, err := config.Parse([]byte(out)); err != nil {
		t.Fatal(err)
	}
}
