package main

import (
	"bytes"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestPrivateLibrary(t *testing.T) {
	dir := t.TempDir()
	spec := CoreSpec{Type: CoreMihomo, BinaryPath: filepath.Join(dir, "missing"), WorkDir: dir, ConfigPath: filepath.Join(dir, "cfg.yaml")}
	mgr := NewManager(spec)
	if err := mgr.SaveConfig(fixture); err != nil {
		t.Fatal(err)
	}
	lib := sampleLibrary()
	lib.Resources[0].Secret = "fixture-mask"
	lib.Resources[0].Username = "fixture-name"
	for i := range lib.Chains {
		lib.Chains[i].Enabled = false
	}
	if err := spec.storeLibrary(lib); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(filepath.Join(dir, ".isp.bin"))
	if err != nil || bytes.Contains(raw, []byte("fixture-mask")) {
		t.Fatal("vault encryption")
	}
    snap, err:=spec.loadLibrary()
    if err!=nil || snap.Library.Resources[0].Secret!="fixture-mask" || snap.Library.active() {t.Fatal("legacy vault restore")}
	raw[0] ^= 0xff
	if err = os.WriteFile(filepath.Join(dir, ".isp.bin"), raw, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err = spec.runtimeConfig(); err == nil {
		t.Fatal("corrupt library bypassed")
	}
}

func listenProxy(t *testing.T, target string, calls *atomic.Int32) *httptest.Server {
	t.Helper()
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "CONNECT" || r.Host != target {
			http.Error(w, "unexpected destination", 403)
			return
		}
		remote, err := net.DialTimeout("tcp", target, time.Second)
		if err != nil {
			http.Error(w, "unavailable", 502)
			return
		}
		defer remote.Close()
		conn, _, err := w.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		defer conn.Close()
		calls.Add(1)
		_, _ = fmt.Fprint(conn, "HTTP/1.1 200 OK\r\n\r\n")
		go func() { _, _ = io.Copy(remote, conn) }()
		_, _ = io.Copy(conn, remote)
	}))
	t.Cleanup(s.Close)
	return s
}

// Use the actual Mihomo executable only on explicit opt-in. All HTTP peers run on loopback.
func TestNativeRouterPath(t *testing.T) {
	bin := os.Getenv("VYNBOX_TEST_MIHOMO")
	if bin == "" {
		t.Skip("set VYNBOX_TEST_MIHOMO to test a real binary")
	}
	dir := t.TempDir()
	var calls [3]atomic.Int32
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls[2].Add(1)
		_, _ = io.WriteString(w, "vynbox-path-ok")
	}))
	defer target.Close()
	exit := listenProxy(t, target.Listener.Addr().String(), &calls[1])
	first := listenProxy(t, exit.Listener.Addr().String(), &calls[0])
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	ln.Close()
	control, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := control.Addr().String()
	control.Close()
	mgr := NewManager(CoreSpec{Type: CoreMihomo, BinaryPath: bin, ConfigPath: filepath.Join(dir, "config.yaml"), WorkDir: dir})
	source := fmt.Sprintf("mixed-port: %d\nprofile:\n  store-selected: false\n", port) + strings.Replace(fixture, "MATCH,出口", "MATCH,专用", 1)
	source = "external-controller: " + addr + "\nsecret: fixture-controller\n" + source
	if err := mgr.SaveConfig(source); err != nil {
		t.Fatal(err)
	}
	lib := sampleLibrary()
	lib.Chains = lib.Chains[:1]
	lib.Chains[0].Hops = []string{"a", "b"}
	for i, s := range []*httptest.Server{first, exit} {
		r := &lib.Resources[i]
		r.Server = "127.0.0.1"
		r.Protocol = "http"
		r.Port = s.Listener.Addr().(*net.TCPAddr).Port
	}
	if err := mgr.spec.storeLibrary(lib); err != nil {
		t.Fatal(err)
	}
	if err := mgr.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		_ = mgr.Stop()
		for i := 0; i < 50; i++ {
			files, _ := filepath.Glob(filepath.Join(dir, ".vynbox-*.yaml"))
			if len(files) == 0 {
				return
			}
			time.Sleep(20 * time.Millisecond)
		}
		t.Error("snapshot not cleaned")
	}()
	proxy, _ := url.Parse("http://127.0.0.1:" + strconv.Itoa(port))
	client := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}, Timeout: time.Second}
	updated := false
	rolledBack := false
	for i := 0; i < 50; i++ {
		time.Sleep(100 * time.Millisecond)
		res, err := client.Get(target.URL)
		if err != nil {
			continue
		}
		body, _ := io.ReadAll(res.Body)
		res.Body.Close()
		if string(body) == "vynbox-path-ok" && calls[0].Load() > 0 && calls[1].Load() > 0 && calls[2].Load() > 0 {
			if !updated {
				snap, err := mgr.spec.loadLibrary()
				if err != nil {
					t.Fatal(err)
				}
				snap.Apply = true
				snap.Library.Chains = append(snap.Library.Chains, proxyChain{ID: "new", Name: "新增出口", Hops: []string{"a"}, Group: "出口", Enabled: true})
				path, err := mgr.spec.prepare(source, snap.Library)
				if err != nil {
					t.Fatal(err)
				}
				mgr.mu.Lock()
				err = mgr.hotApply(source, path, snap.Library)
				mgr.mu.Unlock()
				if err != nil {
					t.Fatal(err)
				}
				updated = true
				continue
			}
			if !rolledBack {
				// Inject a verification mismatch after a real controller reload.
				// The original exit must remain visible and the next request must
				// traverse both proxies again.
				bad, err := mgr.spec.prepare(source, lib)
				if err != nil {
					t.Fatal(err)
				}
				snap, err := mgr.spec.loadLibrary()
				if err != nil {
					t.Fatal(err)
				}
				mgr.mu.Lock()
				err = mgr.hotApply(source, bad, snap.Library)
				mgr.mu.Unlock()
				if err == nil || !strings.Contains(err.Error(), "已恢复前一配置") {
					t.Fatalf("rollback %v", err)
				}
				ctl, err := controllerFor(source)
				if err != nil {
					t.Fatal(err)
				}
				table, err := ctl.proxies()
				if err != nil || !inGroup(table["出口"], "新增出口") {
					t.Fatal("missing restored exit")
				}
				rolledBack = true
				continue
			}
			if calls[0].Load() < 3 || calls[1].Load() < 3 {
				t.Fatal("request skipped a hop after reload")
			}
			return
		}
	}
	t.Fatalf("request missed path: %d / %d / %d", calls[0].Load(), calls[1].Load(), calls[2].Load())
}
