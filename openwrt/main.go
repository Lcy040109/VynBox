package main

import (
	"crypto/subtle"
	"embed"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
)

//go:embed web/index.html web/tokens.css web/app.css web/app.js web/library.js
var webFS embed.FS

var allowedStaticAssets = map[string]string{
	"tokens.css": "text/css; charset=utf-8",
	"app.css":    "text/css; charset=utf-8",
	"app.js":     "application/javascript; charset=utf-8",
	"library.js": "application/javascript; charset=utf-8",
}

func isLoopbackListen(addr string) bool {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return false
	}
	if host == "localhost" {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

func buildHandler(mgr *Manager, authToken string) http.Handler {
	mux := http.NewServeMux()

	requireAuth := func(next http.HandlerFunc) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			if authToken != "" {
				got := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
				if subtle.ConstantTimeCompare([]byte(got), []byte(authToken)) != 1 {
					http.Error(w, `{"error":"unauthorized"}`, http.StatusUnauthorized)
					return
				}
			}
			next(w, r)
		}
	}

	writeJSON := func(w http.ResponseWriter, code int, v any) {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(code)
		_ = json.NewEncoder(w).Encode(v)
	}

	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		data, err := webFS.ReadFile("web/index.html")
		if err != nil {
			http.Error(w, "ui missing", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Cache-Control", "no-cache")
		_, _ = w.Write(data)
	})

	mux.HandleFunc("/assets/", func(w http.ResponseWriter, r *http.Request) {
		name := strings.TrimPrefix(r.URL.Path, "/assets/")
		contentType, ok := allowedStaticAssets[name]
		if !ok {
			http.NotFound(w, r)
			return
		}
		data, err := webFS.ReadFile("web/" + name)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", contentType)
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Cache-Control", "public, max-age=3600")
		_, _ = w.Write(data)
	})

	mux.HandleFunc("/api/status", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, mgr.Status())
	}))

	mux.HandleFunc("/api/system", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, CollectSystemMetrics())
	}))

	mux.HandleFunc("/api/cores", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{"cores": mgr.ListCores()})
	}))

	mux.HandleFunc("/api/cores/select", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		var body struct {
			Core string `json:"core"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid json"})
			return
		}
		if err := mgr.SelectCore(CoreType(strings.TrimSpace(body.Core))); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, mgr.Status())
	}))

	mux.HandleFunc("/api/devices", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, CollectLanDevices())
	}))

	mux.HandleFunc("/api/clashoo", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, DetectClashOOBridge(mgr.spec.WorkDir))
	}))

	mux.HandleFunc("/api/device-policies", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case http.MethodGet:
			list, err := loadDevicePolicies(mgr.spec.WorkDir)
			if err != nil {
				writeJSON(w, http.StatusInternalServerError, map[string]string{"error": err.Error()})
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"policies": list})
		case http.MethodPut:
			var body struct {
				Policies []DevicePolicy `json:"policies"`
			}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid json"})
				return
			}
			saved, err := saveDevicePolicies(mgr.spec.WorkDir, body.Policies)
			if err != nil {
				writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"policies": saved})
		default:
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		}
	}))

	mux.HandleFunc("/api/library", requireAuth(mgr.libraryAPI(authToken != "")))
	mux.HandleFunc("/api/chains", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case http.MethodGet:
			list, err := loadRouterChains(mgr.spec.WorkDir)
			if err != nil {
				writeJSON(w, http.StatusInternalServerError, map[string]string{"error": err.Error()})
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"chains": list})
		case http.MethodPut:
			var body struct {
				Chains []RouterChainRule `json:"chains"`
			}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid json"})
				return
			}
			saved, err := saveRouterChains(mgr.spec.WorkDir, body.Chains)
			if err != nil {
				writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"chains": saved})
		default:
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		}
	}))

	mux.HandleFunc("/api/logs", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{"logs": mgr.Logs()})
	}))

	mux.HandleFunc("/api/core/start", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		if err := mgr.Start(); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, mgr.Status())
	}))

	mux.HandleFunc("/api/core/stop", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		if err := mgr.Stop(); err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, mgr.Status())
	}))

	mux.HandleFunc("/api/config", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case http.MethodGet:
			text, err := mgr.ReadConfig()
			if err != nil {
				writeJSON(w, http.StatusInternalServerError, map[string]string{"error": err.Error()})
				return
			}
			writeJSON(w, http.StatusOK, map[string]string{"content": text})
		case http.MethodPut:
			var body struct {
				Content string `json:"content"`
			}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid json"})
				return
			}
			if err := mgr.SaveConfig(body.Content); err != nil {
				writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
				return
			}
			writeJSON(w, http.StatusOK, map[string]bool{"saved": true})
		default:
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		}
	}))

	mux.HandleFunc("/api/config/rollback", requireAuth(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		if err := mgr.RollbackConfig(); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, map[string]bool{"rolled_back": true})
	}))

	return mux
}

func main() {
	listen := flag.String("listen", "127.0.0.1:9099", "HTTP management listen address")
	coreType := flag.String("core", string(CoreMihomo), "Proxy core type: mihomo | sing-box | xray")
	coreBin := flag.String("core-bin", "/usr/bin/mihomo", "Path to proxy core binary")
	configPath := flag.String("config", "/etc/vynbox/config.yaml", "Path to proxy config file")
	workDir := flag.String("workdir", "/etc/vynbox", "Core working directory")
	token := flag.String("token", os.Getenv("VYNBOX_TOKEN"), "Bearer token (required for non-loopback listen)")
	flag.Parse()

	if !isLoopbackListen(*listen) && strings.TrimSpace(*token) == "" {
		log.Fatal("security error: -token (or VYNBOX_TOKEN) is required when listening on non-loopback interface")
	}

	mgr := NewManager(CoreSpec{
		Type:       CoreType(*coreType),
		BinaryPath: *coreBin,
		ConfigPath: *configPath,
		WorkDir:    *workDir,
	})
	fmt.Printf("VynBox Router Daemon listening on http://%s (core=%s)\n", *listen, *coreType)
	log.Fatal(http.ListenAndServe(*listen, buildHandler(mgr, strings.TrimSpace(*token))))
}
