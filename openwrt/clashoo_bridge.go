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
	Detected      bool                 `json:"detected"`
	RPCDInstalled bool                 `json:"rpcd_installed"`
	InitInstalled bool                 `json:"init_installed"`
	DetectedCores map[string]string    `json:"detected_cores"`
	Profiles      []ClashOOProfileItem `json:"profiles"`
	RouterNotice  string               `json:"router_notice,omitempty"`
}

type DevicePolicy struct {
	MAC    string `json:"mac"`
	IP     string `json:"ip,omitempty"`
	Name   string `json:"name,omitempty"`
	Policy string `json:"policy"` // proxy | direct | reject | custom group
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
