package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
)

func TestCoreArgsAndValidation(t *testing.T) {
	args, err := CoreArgs(CoreMihomo, "/etc/vynbox/config.yaml", "/etc/vynbox")
	if err != nil || len(args) != 4 || args[0] != "-d" {
		t.Fatalf("unexpected mihomo args: %v %v", args, err)
	}
	if args, err = CoreArgs(CoreSingBox, "/etc/vynbox/config.json", "/etc/vynbox"); err != nil || args[0] != "run" {
		t.Fatalf("unexpected sing-box args: %v %v", args, err)
	}
	if args, err = CoreArgs(CoreXray, "/etc/vynbox/xray.json", "/etc/vynbox"); err != nil || args[0] != "run" {
		t.Fatalf("unexpected xray args: %v %v", args, err)
	}
	if _, err = CoreArgs("unknown", "a", "b"); err == nil {
		t.Fatal("expected unsupported core error")
	}
	if err = ValidateConfigText(CoreMihomo, "mixed-port: 7890\nmode: rule\n"); err != nil {
		t.Fatalf("valid yaml rejected: %v", err)
	}
	if err = ValidateConfigText(CoreSingBox, "mixed-port: 7890"); err == nil {
		t.Fatal("non-json must be rejected for sing-box")
	}
}

func TestConfigSaveBackupRollbackAndAuth(t *testing.T) {
	dir := t.TempDir()
	mgr := NewManager(CoreSpec{
		Type:       CoreMihomo,
		BinaryPath: filepath.Join(dir, "missing-core"),
		ConfigPath: filepath.Join(dir, "config.yaml"),
		WorkDir:    dir,
	})
	h := buildHandler(mgr, "secret-token-123")

	// Unauthorized request must return 401
	req := httptest.NewRequest(http.MethodGet, "/api/status", nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("want 401, got %d", rec.Code)
	}

	// Authorized save v1
	put := func(body string) *httptest.ResponseRecorder {
		p, _ := json.Marshal(map[string]string{"content": body})
		r := httptest.NewRequest(http.MethodPut, "/api/config", bytes.NewReader(p))
		r.Header.Set("Authorization", "Bearer secret-token-123")
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}
	if w := put("mixed-port: 7890\nmode: rule\n"); w.Code != http.StatusOK {
		t.Fatalf("save v1 failed: %d %s", w.Code, w.Body.String())
	}
	if w := put("mixed-port: 7891\nmode: global\n"); w.Code != http.StatusOK {
		t.Fatalf("save v2 failed: %d", w.Code)
	}
	// Invalid empty config must fail and preserve v2
	if w := put("   "); w.Code != http.StatusBadRequest {
		t.Fatalf("empty config must fail, got %d", w.Code)
	}
	got, _ := mgr.ReadConfig()
	if got != "mixed-port: 7891\nmode: global\n" {
		t.Fatalf("v2 corrupted: %q", got)
	}

	// Rollback must restore v1
	rb := httptest.NewRequest(http.MethodPost, "/api/config/rollback", nil)
	rb.Header.Set("Authorization", "Bearer secret-token-123")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, rb)
	if rec.Code != http.StatusOK {
		t.Fatalf("rollback failed: %d", rec.Code)
	}
	got, _ = mgr.ReadConfig()
	if got != "mixed-port: 7890\nmode: rule\n" {
		t.Fatalf("rollback did not restore v1: %q", got)
	}
}

func TestLoopbackDetection(t *testing.T) {
	if !isLoopbackListen("127.0.0.1:9099") || !isLoopbackListen("[::1]:9099") || !isLoopbackListen("localhost:9099") {
		t.Fatal("loopback address misclassified")
	}
	if isLoopbackListen("0.0.0.0:9099") || isLoopbackListen("192.168.1.1:9099") {
		t.Fatal("non-loopback address misclassified")
	}
}
