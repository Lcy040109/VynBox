package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"go.yaml.in/yaml/v3"
)

const maxLibrary = 512 * 1024

type librarySnapshot struct {
	Sources  []sourceLabel `json:"sources,omitempty"`
	Apply    bool          `json:"apply,omitempty"`
	Library  proxyLibrary  `json:"library"`
	Revision string        `json:"revision"`
	Groups   []string      `json:"groups,omitempty"`
}

func (l proxyLibrary) active() bool {
	for _, chain := range l.Chains {
		if chain.Enabled {
			return true
		}
	}
	return false
}

// Persist a per-installation key separately from the ciphertext. Changing the API token
// does not lose saved resources. Root access can still read both files.
func (s CoreSpec) vaultCipher(create bool) (cipher.AEAD, error) {
	file := filepath.Join(s.WorkDir, ".isp.key")
	key, err := os.ReadFile(file)
	if create && errors.Is(err, os.ErrNotExist) {
		key = make([]byte, 32)
		if _, err = rand.Read(key); err != nil {
			return nil, err
		}
		f, err := os.OpenFile(file, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if err != nil {
			return nil, err
		}
		_, err = f.Write(key)
		closeErr := f.Close()
		if err != nil || closeErr != nil {
			return nil, errors.New("密钥保存失败")
		}
	} else if err != nil {
		return nil, err
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCMWithRandomNonce(block)
}

func (s CoreSpec) loadLibrary() (librarySnapshot, error) {
	snap := librarySnapshot{Revision: "empty", Library: proxyLibrary{Resources: []proxyResource{}, Chains: []proxyChain{}}}
	raw, err := os.ReadFile(filepath.Join(s.WorkDir, ".isp.bin"))
	if errors.Is(err, os.ErrNotExist) {
		if _, statErr := os.Stat(filepath.Join(s.WorkDir, ".isp.key")); !errors.Is(statErr, os.ErrNotExist) {
			return snap, errors.New("代理库丢失，已阻止启动")
		}
		return snap, nil
	}
	if err != nil {
		return snap, err
	}
	c, err := s.vaultCipher(false)
	if err != nil {
		return snap, err
	}
	body, err := c.Open(nil, nil, raw, nil)
	if err != nil {
		return snap, errors.New("代理库认证失败，已阻止启动")
	}
	digest := sha256.Sum256(raw)
	snap.Revision = hex.EncodeToString(digest[:])
	err = json.Unmarshal(body, &snap.Library)
	return snap, err
}

func (s CoreSpec) storeLibrary(lib proxyLibrary) error {
	body, err := json.Marshal(lib)
	if err != nil || len(body) > maxLibrary {
		return errors.New("代理库超出 512 KiB 上限")
	}
	if err := os.MkdirAll(s.WorkDir, 0700); err != nil {
		return err
	}
	c, err := s.vaultCipher(true)
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(s.WorkDir, ".isp-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(c.Seal(nil, nil, body, nil))
	closeErr := tmp.Close()
	if err != nil || closeErr != nil {
		return errors.New("代理库写入失败")
	}
	return os.Rename(tmp.Name(), filepath.Join(s.WorkDir, ".isp.bin"))
}

func (m *Manager) updateLibrary(snap librarySnapshot, r *http.Request) error {
	var next librarySnapshot
	dec := json.NewDecoder(io.LimitReader(r.Body, maxLibrary+1))
	dec.DisallowUnknownFields()
	if dec.Decode(&next) != nil || dec.Decode(new(any)) != io.EOF || next.Library.Resources == nil || next.Library.Chains == nil {
		return errors.New("提交格式错误或超出 512 KiB 上限")
	}
	if snap.Revision != next.Revision {
		return errors.New("其他窗口已修改代理库，请重新载入")
	}
	lib := next.Library
	if len(lib.Resources) > 512 || len(lib.Chains) > 64 {
		return errors.New("最多保存 512 个资源和 64 条代理链")
	}
	if lib.active() || next.Apply {
		cfg, err := m.ReadConfig()
		if err != nil {
			return err
		}
		path, err := m.spec.prepare(cfg, lib)
		if err != nil {
			return err
		}
		if next.Apply {
			return m.hotApply(cfg, path, lib)
		}
		defer os.Remove(path)
	} else if err := lib.attach(&yaml.Node{Kind: yaml.MappingNode}); err != nil {
		return err
	}
	return m.spec.storeLibrary(lib)
}

func (m *Manager) libraryAPI(hasToken bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		deny := func(code int, reason string) {
			w.WriteHeader(code)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": reason})
		}
		host, _, _ := net.SplitHostPort(r.RemoteAddr)
		if !hasToken || !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") || r.TLS == nil && !net.ParseIP(host).IsLoopback() {
			deny(403, "需要设置管理令牌，并经本机回环或 HTTPS 反向代理连接")
			return
		}
		if r.Method == http.MethodPost {
			var params struct {
				Content  string `json:"content"`
				Protocol string `json:"protocol"`
			}
			if json.NewDecoder(http.MaxBytesReader(w, r.Body, maxLibrary)).Decode(&params) != nil {
				deny(400, "无法解析提交内容")
				return
			}
			res, err := previewResources(params.Content, params.Protocol)
			if err != nil {
				deny(400, err.Error())
				return
			}
			_ = json.NewEncoder(w).Encode(res)
			return
		}
		if r.Method != http.MethodGet && r.Method != http.MethodPut {
			deny(405, "不支持的操作")
			return
		}
		m.mu.Lock()
		defer m.mu.Unlock()
		snap, err := m.spec.loadLibrary()
		if err != nil {
			deny(500, "无法解密代理库，原数据未覆盖")
			return
		}
		if r.Method == http.MethodPut {
			if err := m.updateLibrary(snap, r); err != nil {
				deny(400, err.Error())
				return
			}
			snap, err = m.spec.loadLibrary()
			if err != nil {
				deny(500, "代理库回读失败")
				return
			}
		}
		if cfg, err := m.ReadConfig(); err == nil && len(cfg) <= 4*1024*1024 {
			var root yaml.Node
			if yaml.Unmarshal([]byte(cfg), &root) == nil && len(root.Content) > 0 {
				snap.Groups = selectGroups(root.Content[0])
				snap.Sources = configSources(root.Content[0]).labels()
			}
		}
		_ = json.NewEncoder(w).Encode(snap)
	}
}

func selectGroups(cfg *yaml.Node) []string {
	var names []string
	if seq := getField(cfg, "proxy-groups"); seq != nil {
		for _, node := range seq.Content {
			members := getField(node, "proxies")
			if value(node, "type") == "select" && members != nil && len(members.Content) > 0 {
				names = append(names, value(node, "name"))
			}
		}
	}
	return names
}

func (s CoreSpec) runtimeConfig() (*runtimeSnapshot, error) {
	snap, err := s.loadLibrary()
	if err != nil {
		return nil, err
	}
	source, err := os.ReadFile(s.ConfigPath)
	if err != nil {
		return nil, err
	}
	live := &runtimeSnapshot{path: s.ConfigPath, base: sha256.Sum256(source), private: snap.Library.active()}
	if live.private {
		live.library = snap.Library
		live.path, err = s.prepare(string(source), snap.Library)
	}
	return live, err
}
