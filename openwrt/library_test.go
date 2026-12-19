package main

import (
	"testing"

	"go.yaml.in/yaml/v3"
	"strings"
)

const fixture = "mode: rule\nproxy-groups:\n  - {name: 出口, type: select, proxies: [REJECT]}\nrules: [\"MATCH,出口\"]\n"

func sampleLibrary() proxyLibrary {
	return proxyLibrary{
		Resources: []proxyResource{
			{ID: "a", Name: "A", Protocol: "http", Server: "localhost", Port: 3333, Enabled: true},
			{ID: "b", Name: "B", Protocol: "socks5", Server: "localhost", Port: 3334, Enabled: true},
			{ID: "c", Name: "C", Protocol: "https", Server: "::1", Port: 443, SNI: "test.invalid", Enabled: true},
		},
		Chains: []proxyChain{{ID: "one", Name: "专用", Hops: []string{"a", "b", "c"}, Enabled: true, Group: "出口"}, {ID: "two", Name: "单跳", Hops: []string{"c"}, Enabled: true, Group: "出口"}},
	}
}
func TestImportPreview(t *testing.T) {
	resources, err := previewResources("proxies:\n - {type: http, tls: true, server: example.invalid, port: 443}\n - {type: socks5, udp: true, server: '::1', port: 1234}", "")
	if err != nil || len(resources) != 2 || resources[0].Protocol != "https" || !resources[1].UDP {
		t.Fatal("preview failed", err)
	}
	resources, err = previewResources(`[{"type":"socks5","server":"localhost","port":1080,"username":"demo","password":"0012"}]`, "")
	if err != nil || len(resources) != 1 || resources[0].Secret != "0012" {
		t.Fatal("JSON auth failed")
	}
	for _, bad := range []string{"{server: a, port: 88}", "{type: http, tls: true, skip-cert-verify: true, server: a, port: 88}", "{type: http, server: x, port: 9, dialer-proxy: a}", "{type: https, tls: false, server: x, port: 8}"} {
		if _, err := previewResources(bad, ""); err == nil {
			t.Fatal("unsafe import accepted")
		}
	}
}
func TestSourceReferences(t *testing.T) {
	source := "proxies:\n  - {name: A, type: http, server: localhost, port: 3128}\nproxy-groups:\n  - {name: 入口, type: select, proxies: [A]}\n  - {name: 出口, type: select, proxies: [REJECT]}\n"
	lib := sampleLibrary()
	lib.Chains[0].Hops = []string{"group:入口", "b", "c"}
	lib.Chains[1].Hops = []string{"node:A"}
	raw, err := compileLibrary(CoreMihomo, source, lib)
	if err != nil || !strings.Contains(string(raw), "dialer-proxy: 入口") {
		t.Fatal("source routing failed", err)
	}
	for _, bad := range []string{strings.Replace(source, "[A]", "[A,DIRECT]", 1), strings.Replace(source, "type: http", "type: direct", 1), strings.Replace(source, "type: http", "type: http, dialer-proxy: 入口", 1)} {
		if _, err := compileLibrary(CoreMihomo, bad, lib); err == nil {
			t.Fatal("unsafe front accepted")
		}
	}
	lib.Chains[1].Group = "入口"
	if _, err := compileLibrary(CoreMihomo, source, lib); err == nil {
		t.Fatal("loop possible")
	}
}
func TestCompileLibrary(t *testing.T) {
	lib := sampleLibrary()

	raw, err := compileLibrary(CoreMihomo, fixture, lib)
	if err != nil {
		t.Fatal(err)
	}
	var result struct {
		Proxies []map[string]any             `yaml:"proxies"`
		Groups  []struct{ Proxies []string } `yaml:"proxy-groups"`
		Rules   []string
	}
	if err := yaml.Unmarshal(raw, &result); err != nil {
		t.Fatal(err)
	}
	p := result.Proxies
	if len(p) != 4 || p[2]["dialer-proxy"] != p[1]["name"] || p[1]["dialer-proxy"] != p[0]["name"] || p[2]["tls"] != true || p[2]["sni"] != "test.invalid" || p[3]["dialer-proxy"] != nil || strings.Join(result.Groups[0].Proxies, ",") != "REJECT,专用,单跳" || result.Rules[0] != "MATCH,出口" {
		t.Fatal("chain order, isolation, TLS or rules damaged")
	}
	for _, change := range []func(*proxyLibrary){
		func(l *proxyLibrary) { l.Resources[0].Protocol = "socks5h" },
		func(l *proxyLibrary) { l.Resources[0].Enabled = false },
		func(l *proxyLibrary) { l.Resources[0].ID = "b" },
		func(l *proxyLibrary) { l.Chains[0].Hops = []string{"a", "b", "a"} },
		func(l *proxyLibrary) { l.Chains[0].Hops = []string{"z"} },
		func(l *proxyLibrary) { l.Chains[0].Group = "unknown" },
		func(l *proxyLibrary) { l.Chains[0].Name = "出口" },
		func(l *proxyLibrary) { l.Chains[0].Name = "DIRECT" },
	} {
		bad := sampleLibrary()
		change(&bad)
		if _, err := compileLibrary(CoreMihomoSmart, fixture, bad); err == nil {
			t.Fatal("invalid library accepted")
		}
	}
	if _, err := compileLibrary(CoreXray, fixture, lib); err == nil {
		t.Fatal("unexpected xray support")
	}
}
