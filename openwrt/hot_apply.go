package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"

	"go.yaml.in/yaml/v3"
)

type runtimeSnapshot struct {
	path    string
	base    [32]byte
	private bool
	library proxyLibrary
}

type mihomoController struct {
	url, secret string
	client      http.Client
}
type liveProxy struct {
	Type string   `json:"type"`
	Now  string   `json:"now"`
	All  []string `json:"all"`
}

func controllerFor(cfg string) (*mihomoController, error) {
	var options struct {
		Address string `yaml:"external-controller"`
		Secret  string `yaml:"secret"`
	}
	if err := yaml.Unmarshal([]byte(cfg), &options); err != nil {
		return nil, errors.New("无法读取控制器配置")
	}
	host, port, err := net.SplitHostPort(options.Address)
	number, parseErr := strconv.ParseUint(port, 10, 16)
	if err != nil || parseErr != nil || number == 0 || !net.ParseIP(host).IsLoopback() || options.Secret == "" {
		return nil, errors.New("热更新要求已配置仅监听回环地址的认证控制器，可改为保存并在下次启动生效")
	}
	return &mihomoController{url: "http://" + net.JoinHostPort(host, strconv.Itoa(int(number))), secret: options.Secret,
		client: http.Client{Transport: &http.Transport{Proxy: nil, DisableKeepAlives: true}, Timeout: 5 * time.Second,
			CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse }}}, nil
}

func (c *mihomoController) request(method, path string, body []byte, target any) error {
	req, err := http.NewRequest(method, c.url+path, bytes.NewReader(body))
	if err != nil {
		return errors.New("控制器地址无效")
	}
	req.Header.Set("Authorization", "Bearer "+c.secret)
	req.Header.Set("Content-Type", "application/json")
	res, err := c.client.Do(req)
	if err != nil {
		return errors.New("连接回环控制器失败")
	}
	defer res.Body.Close()
	if target == nil && res.StatusCode == 204 {
		return nil
	}
	if target != nil && res.StatusCode == 200 && json.NewDecoder(io.LimitReader(res.Body, 4<<20)).Decode(target) == nil {
		return nil
	}
	return errors.New("控制器拒绝了更新或返回内容无效")
}

func (c *mihomoController) proxies() (map[string]liveProxy, error) {
	var result struct {
		Proxies map[string]liveProxy `json:"proxies"`
	}
	if err := c.request("GET", "/proxies", nil, &result); err != nil || len(result.Proxies) == 0 {
		return nil, errors.New("无法核验运行中的代理组")
	}
	return result.Proxies, nil
}

func (c *mihomoController) replace(path string, lib proxyLibrary, prior map[string]liveProxy) error {
	full, err := filepath.Abs(path)
	if err != nil {
		return err
	}
	body, _ := json.Marshal(map[string]string{"path": full})
	if err := c.request("PUT", "/configs", body, nil); err != nil {
		return err
	}
	next, err := c.proxies()
	if err != nil {
		return err
	}
	for k, v := range prior {
		if v.Type == "Selector" && v.Now != "" && next[k].Now != v.Now {
			return errors.New("热更新会改变已有策略组选中项，已阻止")
		}
	}
	for _, chain := range lib.Chains {
		if chain.Enabled && (!inGroup(next[chain.Group], chain.Name) || next[chain.Name].Type == "") {
			return errors.New("找不到启用的链出口")
		}
	}
	return nil
}

func inGroup(p liveProxy, name string) bool {
	for _, item := range p.All {
		if item == name {
			return true
		}
	}
	return false
}

// Caller holds m.mu through preflight, reload and commit. No process restart or
// proxy-environment fallback is allowed for this loopback controller.
func (m *Manager) hotApply(cfg, path string, lib proxyLibrary) error {
	keep := false
	defer func() {
		if !keep {
			os.Remove(path)
		}
	}()
	live := m.live
	if m.cmd == nil || live == nil || sha256.Sum256([]byte(cfg)) != live.base {
		return errors.New("请先启动内核，并保持基础配置不变")
	}
	ctl, err := controllerFor(cfg)
	if err != nil {
		return err
	}
	prior, err := ctl.proxies()
	if err != nil {
		return err
	}
	if !preservesSelected(live.library, lib, prior) {
		return errors.New("正在使用的出口或中间环节无法移除或替换，请先切换出口")
	}
	live.private = true
	err = ctl.replace(path, lib, prior)
	if err == nil {
		err = m.spec.storeLibrary(lib)
	}
	if err != nil {
		if restore := ctl.replace(live.path, live.library, prior); restore != nil {
			return errors.New("热更新失败，无法确认已恢复，请检查控制器和运行中的代理组")
		}
		return errors.New("热更新失败，已恢复前一配置：" + err.Error())
	}
	if live.path != m.spec.ConfigPath {
		os.Remove(live.path)
	}
	live.path = path
	live.library = lib
	keep = true
	return nil
}

func isSelected(proxies map[string]liveProxy, name string) bool {
	for _, v := range proxies {
		if v.Type == "Selector" && v.Now == name {
			return true
		}
	}
	return false
}

// GLOBAL and include-all selectors can select generated intermediate aliases.
// Never reuse such an alias for a different chain prefix during reload.
func preservesSelected(old, next proxyLibrary, prior map[string]liveProxy) bool {
	byID := map[string]proxyChain{}
	for _, c := range next.Chains {
		if c.Enabled {
			byID[c.ID] = c
		}
	}
	for _, c := range old.Chains {
		if !c.Enabled {
			continue
		}
		candidate := byID[c.ID]
		for i, ref := range c.Hops {
			if strings.HasPrefix(ref, "group:") || !isSelected(prior, c.alias(i)) {
				continue
			}
			if !candidate.Enabled || candidate.Group != c.Group || candidate.Name != c.Name {
				return false
			}
			if i < len(c.Hops)-1 && (i >= len(candidate.Hops)-1 || !slices.Equal(candidate.Hops[:i+1], c.Hops[:i+1])) {
				return false
			}
		}
	}
	return true
}
