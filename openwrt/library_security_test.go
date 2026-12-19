package main

import (
	"strings"
	"testing"
)

func TestOnlyNumericControllerPorts(t *testing.T) {
	for _, addr := range []string{"127.0.0.1:", "127.0.0.1:0", "127.0.0.1:70000", "127.0.0.1:80@example.invalid", "127.0.0.1:80/extra"} {
		if _, err := controllerFor("external-controller: '" + addr + "'\nsecret: fixture\n"); err == nil {
			t.Errorf("accepted malformed controller address %q", addr)
		}
	}
	if _, err := controllerFor("external-controller: '[::1]:9090'\nsecret: fixture\n"); err != nil {
		t.Error(err)
	}
}

func TestRejectFilteredFrontAndUnsafeLogin(t *testing.T) {
	source := "proxies:\n - {name: A, type: http, server: localhost, port: 3128}\nproxy-groups:\n - {name: entry, type: select, proxies: [A], exclude-type: http}\n - {name: 出口, type: select, proxies: [REJECT]}\n"
	lib := sampleLibrary()
	lib.Chains[0].Hops = []string{"group:entry", "b"}
	if _, err := compileLibrary(CoreMihomo, source, lib); err == nil {
		t.Error("filtered entry accepted")
	}
	for _, login := range []string{"a:b", "a\nb", "a\x00b"} {
		lib := sampleLibrary()
		lib.Resources[0].Username = login
		lib.Resources[0].Secret = "fixture-password"
		if _, err := compileLibrary(CoreMihomo, fixture, lib); err == nil || strings.Contains(err.Error(), "fixture-password") {
			t.Error("invalid HTTP login or unsafe error")
		}
	}
}

func TestSelectedIntermediateAndPrivateLogs(t *testing.T) {
	lib := sampleLibrary()
	prior := map[string]liveProxy{"GLOBAL": {Type: "Selector", Now: "VynBox-one-1"}}
	if !preservesSelected(lib, lib, prior) {
		t.Fatal("unchanged selection rejected")
	}
	next := sampleLibrary()
	next.Chains[0].Hops = []string{"b", "c"}
	if preservesSelected(lib, next, prior) {
		t.Fatal("selected intermediate silently changed")
	}
	next.Chains[0].Hops = []string{"c"}
	if preservesSelected(lib, next, prior) {
		t.Fatal("selected intermediate silently removed")
	}
	prior["GLOBAL"] = liveProxy{Type: "Selector", Now: "专用"}
	next.Chains[0].ID = "replacement"
	if preservesSelected(lib, next, prior) {
		t.Fatal("selected exit silently replaced")
	}
	m := NewManager(CoreSpec{})
	m.live = &runtimeSnapshot{}
	m.pipeLogs(strings.NewReader("fixture-private\n"), &runtimeSnapshot{private: true})
	if len(m.Logs()) != 0 {
		t.Fatal("private logs from previous process")
	}
	m.pipeLogs(strings.NewReader("fixture-public\n"), m.live)
	if len(m.Logs()) != 1 {
		t.Fatal("public logs missing")
	}
}
