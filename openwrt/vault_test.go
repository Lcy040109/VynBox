package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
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
	h := buildHandler(mgr, "test")
	lib := sampleLibrary()
	lib.Resources[0].Secret = "fixture-mask"
	lib.Resources[0].Username = "fixture-name"
	for i := range lib.Chains {
		lib.Chains[i].Enabled = false
	}
	snap := librarySnapshot{Revision: "empty", Library: lib}
	request := func(method, token, ip string, want int) *httptest.ResponseRecorder {
		raw, _ := json.Marshal(snap)
		req := httptest.NewRequest(method, "/api/library", bytes.NewReader(raw))
		req.RemoteAddr = ip + ":8000"
		req.Header.Set("Authorization", "Bearer "+token)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		if w.Code != want {
			t.Fatalf("%s: %d", method, w.Code)
		}
		return w
	}
	const local = "127.0.0.1"
	request("GET", "invalid", local, 401)
	request("GET", "test", "192.0.2.12", 403)
	request("PUT", "test", local, 200)
	request("PUT", "test", local, 400)
	raw, err := os.ReadFile(filepath.Join(dir, ".isp.bin"))
	if err != nil || bytes.Contains(raw, []byte("fixture-mask")) {
		t.Fatal("vault encryption")
	}
	w := request("GET", "test", local, 200)
	if json.Unmarshal(w.Body.Bytes(), &snap) != nil || snap.Library.Resources[0].Secret != "fixture-mask" || len(snap.Groups) != 1 {
		t.Fatal("vault restore")
	}
	snap.Library.Chains[0].Enabled = true
	request("PUT", "test", local, 400)
	restored, err := spec.loadLibrary()
	if err != nil || restored.Library.active() {
		t.Fatal("failed preflight overwrote library")
	}
	raw[0] ^= 0xff
	if err = os.WriteFile(filepath.Join(dir, ".isp.bin"), raw, 0600); err != nil {
		t.Fatal(err)
	}
	request("GET", "test", local, 500)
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
				body, _ := json.Marshal(snap)
				req := httptest.NewRequest("PUT", "/api/library", bytes.NewReader(body))
				req.Header.Set("Authorization", "Bearer test")
				req.RemoteAddr = "127.0.0.1:9000"
				w := httptest.NewRecorder()
				buildHandler(mgr, "test").ServeHTTP(w, req)
				if w.Code != 200 {
					t.Fatalf("hot apply %d %s", w.Code, w.Body)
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

func TestBrowserLibrary(t *testing.T) {
	browser := os.Getenv("VYNBOX_TEST_BROWSER")
	if browser == "" {
		t.Skip("set VYNBOX_TEST_BROWSER to run browser test")
	}
	dir := t.TempDir()
	mgr := NewManager(CoreSpec{Type: CoreMihomo, WorkDir: dir, ConfigPath: filepath.Join(dir, "config.yaml")})
	h := buildHandler(mgr, "test")
	testPage := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/preview" {
			h.ServeHTTP(w, r)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = io.WriteString(w, `<input id="vxToken"><button id="ispLoad"></button><p id="ispStatus"></p><div id="ispBody"></div>
 <script src="/assets/library.js"></script><script>
 const click = label=>[...document.querySelectorAll("button")].find(b=>b.textContent.startsWith(label)).click();
 mountProxyLibrary(async (path,opts={})=>{
 const res = await fetch(path,{...opts,headers:{Authorization:"Bearer test"}});
 return res.json();
 });
 ispLoad.click();
 const tick=setInterval(()=>{
 if(ispLoad.disabled)return;
 clearInterval(tick);
 click("添加代理");
 const input=document.querySelector("input[type=password]");
 const d=new DataTransfer();
 d.setData("text/plain","socks5://name:x%40y@127.0.0.1:1080\nhttps://[::1]:443\nhttp://example.invalid:8080");
 input.dispatchEvent(new ClipboardEvent("paste",{clipboardData:d,cancelable:true}));
 click("确认添加 3");
 click("单跳出口");
 click("添加代理");
 const config=new DataTransfer();
 config.setData("text/plain","proxies:\n - {type: http, tls: true, server: example.invalid, port: 443}");
 document.querySelector("input[type=password]").dispatchEvent(new ClipboardEvent("paste",{clipboardData:config,cancelable:true}));
 const next=setInterval(()=>{
 if(!ispBody.textContent.includes("确认添加 1"))return;
 clearInterval(next);
 click("确认添加 1");
 click("保存资源与链");
 },100);
 },100);
 </script>`)
	}))
	defer testPage.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, browser, "--headless", "--disable-background-networking", "--no-first-run", "--disable-gpu", "--user-data-dir="+filepath.Join(dir, "edge"), "--virtual-time-budget=3500", "--dump-dom", testPage.URL+"/preview")
	out, err := cmd.Output()
	if err != nil {
		t.Fatal(err)
	}
	snap, err := mgr.spec.loadLibrary()
	if err != nil || len(snap.Library.Resources) != 4 || len(snap.Library.Chains) != 1 || len(snap.Library.Chains[0].Hops) != 2 || snap.Library.Resources[0].Secret != "x@y" || bytes.Contains(out, []byte("x@y")) {
		t.Fatal("browser import or persistence failure")
	}
}
