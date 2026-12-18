package main

import (
	"encoding/json"
	"errors"
	"net"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

type ClashOOProfileItem struct {
	Name   string `json:"name"`
	Source string `json:"source"` // vynbox | clashoo-sub | clashoo-upload | clashoo-custom
	Path   string `json:"path"`
	Size   int64  `json:"size"`
}

type ClashOOBridgeStatus struct {
	Detected       bool                 `json:"detected"`
	RPCDInstalled  bool                 `json:"rpcd_installed"`
	InitInstalled  bool                 `json:"init_installed"`
	DetectedCores  map[string]string    `json:"detected_cores"`
	Profiles       []ClashOOProfileItem `json:"profiles"`
	RouterNotice   string               `json:"router_notice,omitempty"`
}

type DevicePolicy struct {
	MAC    string `json:"mac"`
	IP     string `json:"ip,omitempty"`
	Name   string `json:"name,omitempty"`
	Policy string `json:"policy"` // proxy | direct | reject | custom group
}

type RouterChainRule struct {
	Landing string `json:"landing"`
	Relay   string `json:"relay,omitempty"`
	Front   string `json:"front"`
}

var (
	macPattern    = regexp.MustCompile(`^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$`)
	policyPattern = regexp.MustCompile(`^[A-Za-z0-9._\-\s\p{Han}]{1,64}$`)
)

func firstExistingFile(paths []string) string {
	for _, p := range paths {
		if st, err := os.Stat(p); err == nil && !st.IsDir() {
			return p
		}
	}
	return ""
}

// DetectClashOOBridge inspects real ClashOO & VynBox directories without running shell commands.
func DetectClashOOBridge(workDir string) ClashOOBridgeStatus {
	coreCandidates := map[string][]string{
		"mihomo": {
			"/usr/bin/mihomo",
			"/usr/share/clashoo/bin/mihomo-stable",
			"/usr/libexec/clashoo/mihomo-stable",
			"/usr/share/clashoo/bin/mihomo-alpha",
		},
		"mihomo-smart": {
			"/usr/bin/mihomo-smart",
			"/usr/bin/smart",
		},
		"sing-box": {
			"/usr/bin/sing-box",
			"/usr/share/clashoo/bin/sing-box-stable",
			"/usr/share/clashoo/bin/sing-box-alpha",
		},
		"xray": {
			"/usr/bin/xray",
		},
	}

	detectedCores := map[string]string{}
	for core, list := range coreCandidates {
		if found := firstExistingFile(list); found != "" {
			detectedCores[core] = found
		}
	}

	rpcd := firstExistingFile([]string{"/usr/share/rpcd/ucode/luci.clashoo"}) != ""
	initScript := firstExistingFile([]string{"/etc/init.d/clashoo"}) != ""

	scanDirs := []struct {
		source string
		dir    string
	}{
		{"vynbox", workDir},
		{"clashoo-sub", "/usr/share/clashoo/config/sub"},
		{"clashoo-upload", "/usr/share/clashoo/config/upload"},
		{"clashoo-custom", "/usr/share/clashoo/config/custom"},
	}

	profiles := make([]ClashOOProfileItem, 0)
	for _, item := range scanDirs {
		if item.dir == "" {
			continue
		}
		entries, err := os.ReadDir(item.dir)
		if err != nil {
			continue
		}
		for _, e := range entries {
			if e.IsDir() {
				continue
			}
			ext := strings.ToLower(filepath.Ext(e.Name()))
			if ext != ".yaml" && ext != ".yml" && ext != ".json" {
				continue
			}
			info, err := e.Info()
			if err != nil {
				continue
			}
			profiles = append(profiles, ClashOOProfileItem{
				Name:   e.Name(),
				Source: item.source,
				Path:   filepath.Join(item.dir, e.Name()),
				Size:   info.Size(),
			})
		}
	}
	sort.Slice(profiles, func(i, j int) bool {
		if profiles[i].Source != profiles[j].Source {
			return profiles[i].Source < profiles[j].Source
		}
		return profiles[i].Name < profiles[j].Name
	})

	detected := rpcd || initScript || len(profiles) > 0
	notice := ""
	if !rpcd && !initScript {
		notice = "未检测到本机安装 ClashOO 后端，当前以 VynBox 独立轻量守护模式运行。"
	}
	return ClashOOBridgeStatus{
		Detected:      detected,
		RPCDInstalled: rpcd,
		InitInstalled: initScript,
		DetectedCores: detectedCores,
		Profiles:      profiles,
		RouterNotice:  notice,
	}
}

func validateDevicePolicies(policies []DevicePolicy) ([]DevicePolicy, error) {
	out := make([]DevicePolicy, 0, len(policies))
	seen := map[string]bool{}
	for _, p := range policies {
		mac := strings.ToLower(strings.TrimSpace(p.MAC))
		if !macPattern.MatchString(mac) {
			return nil, errors.New("invalid MAC address: " + p.MAC)
		}
		if seen[mac] {
			return nil, errors.New("duplicate device MAC: " + mac)
		}
		seen[mac] = true
		pol := strings.TrimSpace(p.Policy)
		if !policyPattern.MatchString(pol) {
			return nil, errors.New("invalid device policy for " + mac)
		}
		ip := strings.TrimSpace(p.IP)
		if strings.EqualFold(pol, "reject") {
			if parsed := net.ParseIP(ip); parsed != nil && parsed.IsLoopback() {
				return nil, errors.New("cannot block loopback management address")
			}
		}
		out = append(out, DevicePolicy{
			MAC:    mac,
			IP:     ip,
			Name:   strings.TrimSpace(p.Name),
			Policy: pol,
		})
	}
	return out, nil
}

func loadDevicePolicies(workDir string) ([]DevicePolicy, error) {
	path := filepath.Join(workDir, "device_policies.json")
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return []DevicePolicy{}, nil
	}
	if err != nil {
		return nil, err
	}
	var list []DevicePolicy
	if err := json.Unmarshal(data, &list); err != nil {
		return nil, err
	}
	return list, nil
}

func saveDevicePolicies(workDir string, policies []DevicePolicy) ([]DevicePolicy, error) {
	clean, err := validateDevicePolicies(policies)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(workDir, 0o755); err != nil {
		return nil, err
	}
	raw, err := json.MarshalIndent(clean, "", "  ")
	if err != nil {
		return nil, err
	}
	target := filepath.Join(workDir, "device_policies.json")
	tmp := target + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return nil, err
	}
	if err := os.Rename(tmp, target); err != nil {
		return nil, err
	}
	return clean, nil
}

// DetectChainCycle detects any cycle in router dialer-proxy rules using DFS.
func DetectChainCycle(rules []RouterChainRule) []string {
	edges := map[string]string{}
	for _, r := range rules {
		landing := strings.TrimSpace(r.Landing)
		relay := strings.TrimSpace(r.Relay)
		front := strings.TrimSpace(r.Front)
		if landing == "" {
			continue
		}
		if relay != "" {
			edges[landing] = relay
			if front != "" {
				edges[relay] = front
			}
		} else if front != "" {
			edges[landing] = front
		}
	}
	state := map[string]int{} // 0=unvisited, 1=visiting, 2=visited
	stack := make([]string, 0, len(edges))
	var dfs func(string) []string
	dfs = func(node string) []string {
		state[node] = 1
		stack = append(stack, node)
		if next, ok := edges[node]; ok && next != "" {
			if state[next] == 1 {
				for i, s := range stack {
					if s == next {
						cycle := append([]string{}, stack[i:]...)
						return append(cycle, next)
					}
				}
			}
			if state[next] == 0 {
				if c := dfs(next); c != nil {
					return c
				}
			}
		}
		stack = stack[:len(stack)-1]
		state[node] = 2
		return nil
	}
	keys := make([]string, 0, len(edges))
	for k := range edges {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		if state[k] == 0 {
			if c := dfs(k); c != nil {
				return c
			}
		}
	}
	return nil
}

func validateRouterChains(rules []RouterChainRule) ([]RouterChainRule, error) {
	out := make([]RouterChainRule, 0, len(rules))
	seenLanding := map[string]bool{}
	seenEdges := map[string]string{}
	addEdge := func(from, to string) error {
		if prev, ok := seenEdges[from]; ok && prev != to {
			return errors.New("conflicting next hop for node: " + from)
		}
		seenEdges[from] = to
		return nil
	}
	for _, r := range rules {
		landing := strings.TrimSpace(r.Landing)
		relay := strings.TrimSpace(r.Relay)
		front := strings.TrimSpace(r.Front)
		if landing == "" || (front == "" && relay == "") {
			return nil, errors.New("chain rule requires landing and front/relay node")
		}
		if landing == front || landing == relay || (relay != "" && relay == front) {
			return nil, errors.New("self-loop or duplicate hop in chain rule")
		}
		if seenLanding[landing] {
			return nil, errors.New("duplicate chain rule for landing node: " + landing)
		}
		seenLanding[landing] = true
		if relay != "" {
			if err := addEdge(landing, relay); err != nil {
				return nil, err
			}
			if front != "" {
				if err := addEdge(relay, front); err != nil {
					return nil, err
				}
			}
		} else if front != "" {
			if err := addEdge(landing, front); err != nil {
				return nil, err
			}
		}
		out = append(out, RouterChainRule{Landing: landing, Relay: relay, Front: front})
	}
	if cycle := DetectChainCycle(out); cycle != nil {
		return nil, errors.New("cycle detected: " + strings.Join(cycle, " -> "))
	}
	return out, nil
}

func loadRouterChains(workDir string) ([]RouterChainRule, error) {
	path := filepath.Join(workDir, "chains.json")
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return []RouterChainRule{}, nil
	}
	if err != nil {
		return nil, err
	}
	var list []RouterChainRule
	if err := json.Unmarshal(data, &list); err != nil {
		return nil, err
	}
	return list, nil
}

func saveRouterChains(workDir string, rules []RouterChainRule) ([]RouterChainRule, error) {
	clean, err := validateRouterChains(rules)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(workDir, 0o755); err != nil {
		return nil, err
	}
	raw, err := json.MarshalIndent(clean, "", "  ")
	if err != nil {
		return nil, err
	}
	target := filepath.Join(workDir, "chains.json")
	tmp := target + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return nil, err
	}
	if err := os.Rename(tmp, target); err != nil {
		return nil, err
	}
	return clean, nil
}
