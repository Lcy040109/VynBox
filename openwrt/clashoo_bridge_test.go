package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestClashOOBridgeAndPoliciesAPI(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "config.yaml")
	if err := os.WriteFile(cfgPath, []byte("mixed-port: 7890\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	mgr := NewManager(CoreSpec{
		Type:       CoreMihomo,
		BinaryPath: "/nonexistent/mihomo",
		ConfigPath: cfgPath,
		WorkDir:    dir,
	})
	h := buildHandler(mgr, "secret-token")

	// 1) Auth enforcement on /api/clashoo
	reqNoAuth := httptest.NewRequest(http.MethodGet, "/api/clashoo", nil)
	recNoAuth := httptest.NewRecorder()
	h.ServeHTTP(recNoAuth, reqNoAuth)
	if recNoAuth.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 without token, got %d", recNoAuth.Code)
	}

	// 2) Authorized /api/clashoo lists vynbox config.yaml
	reqBridge := httptest.NewRequest(http.MethodGet, "/api/clashoo", nil)
	reqBridge.Header.Set("Authorization", "Bearer secret-token")
	recBridge := httptest.NewRecorder()
	h.ServeHTTP(recBridge, reqBridge)
	if recBridge.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", recBridge.Code)
	}
	var bridge ClashOOBridgeStatus
	if err := json.Unmarshal(recBridge.Body.Bytes(), &bridge); err != nil {
		t.Fatal(err)
	}
	if len(bridge.Profiles) == 0 || bridge.Profiles[0].Name != "config.yaml" {
		t.Fatalf("expected config.yaml in bridge profiles, got %+v", bridge.Profiles)
	}

	// 3) Device policy validation rejects malformed MAC and saves valid policy
	badDevBody := bytes.NewBufferString(`{"policies":[{"mac":"invalid-mac","policy":"direct"}]}`)
	reqBadDev := httptest.NewRequest(http.MethodPut, "/api/device-policies", badDevBody)
	reqBadDev.Header.Set("Authorization", "Bearer secret-token")
	recBadDev := httptest.NewRecorder()
	h.ServeHTTP(recBadDev, reqBadDev)
	if recBadDev.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on invalid MAC, got %d", recBadDev.Code)
	}

	goodDevBody := bytes.NewBufferString(`{"policies":[{"mac":"AA:BB:CC:DD:EE:FF","ip":"192.168.1.50","name":"TV","policy":"direct"}]}`)
	reqGoodDev := httptest.NewRequest(http.MethodPut, "/api/device-policies", goodDevBody)
	reqGoodDev.Header.Set("Authorization", "Bearer secret-token")
	recGoodDev := httptest.NewRecorder()
	h.ServeHTTP(recGoodDev, reqGoodDev)
	if recGoodDev.Code != http.StatusOK {
		t.Fatalf("expected 200 on valid device policy, got %d: %s", recGoodDev.Code, recGoodDev.Body.String())
	}

	// 4) Router chain rules reject indirect cycle, duplicate landing bypass, and loopback reject
	loopbackDev := bytes.NewBufferString(`{"policies":[{"mac":"11:22:33:44:55:66","ip":"127.0.0.2","policy":"reject"}]}`)
	reqLoop := httptest.NewRequest(http.MethodPut, "/api/device-policies", loopbackDev)
	reqLoop.Header.Set("Authorization", "Bearer secret-token")
	recLoop := httptest.NewRecorder()
	h.ServeHTTP(recLoop, reqLoop)
	if recLoop.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on 127.0.0.2 loopback reject, got %d", recLoop.Code)
	}

	cyclicBody := bytes.NewBufferString(`{"chains":[{"landing":"A","front":"B"},{"landing":"B","front":"A"}]}`)
	reqCycle := httptest.NewRequest(http.MethodPut, "/api/chains", cyclicBody)
	reqCycle.Header.Set("Authorization", "Bearer secret-token")
	recCycle := httptest.NewRecorder()
	h.ServeHTTP(recCycle, reqCycle)
	if recCycle.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on cyclic chain, got %d", recCycle.Code)
	}

	bypassBody := bytes.NewBufferString(`{"chains":[{"landing":"A","front":"B"},{"landing":"B","front":"A"},{"landing":"A","front":"C"}]}`)
	reqBypass := httptest.NewRequest(http.MethodPut, "/api/chains", bypassBody)
	reqBypass.Header.Set("Authorization", "Bearer secret-token")
	recBypass := httptest.NewRecorder()
	h.ServeHTTP(recBypass, reqBypass)
	if recBypass.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on duplicate landing cycle bypass, got %d", recBypass.Code)
	}

	validChain := bytes.NewBufferString(`{"chains":[{"landing":"US-ISP","relay":"SG-Relay","front":"HK-Front"}]}`)
	reqChain := httptest.NewRequest(http.MethodPut, "/api/chains", validChain)
	reqChain.Header.Set("Authorization", "Bearer secret-token")
	recChain := httptest.NewRecorder()
	h.ServeHTTP(recChain, reqChain)
	if recChain.Code != http.StatusOK {
		t.Fatalf("expected 200 on valid chain, got %d: %s", recChain.Code, recChain.Body.String())
	}
}
