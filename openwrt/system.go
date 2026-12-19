package main

import (
	"bufio"
	"net"
	"os"
	"runtime"
	"strconv"
	"strings"
)

// Package builders set this from pubspec.yaml using -X main.releaseVersion.
var releaseVersion = "dev"

type MemoryMetrics struct {
	TotalKB     uint64 `json:"total_kb"`
	AvailableKB uint64 `json:"available_kb"`
	UsedKB      uint64 `json:"used_kb"`
	GoAllocKB   uint64 `json:"go_alloc_kb"`
}

type SystemMetrics struct {
	Version    string        `json:"version"`
	GOOS       string        `json:"goos"`
	GOARCH     string        `json:"goarch"`
	NumCPU     int           `json:"num_cpu"`
	UptimeSec  int64         `json:"uptime_sec"`
	LoadAvg    []string      `json:"loadavg"`
	Memory     MemoryMetrics `json:"memory"`
	Interfaces []string      `json:"interfaces"`
	FW4Ready   bool          `json:"fw4_ready"`
	ClashOORPC bool          `json:"clashoo_rpc"`
}

type LanDevice struct {
	IP       string `json:"ip"`
	MAC      string `json:"mac"`
	Hostname string `json:"hostname"`
	Iface    string `json:"iface"`
	Online   bool   `json:"online"`
}

type DevicesSnapshot struct {
	Supported bool        `json:"supported"`
	Note      string      `json:"note,omitempty"`
	Devices   []LanDevice `json:"devices"`
}

// ParseLinuxMeminfo extracts MemTotal and MemAvailable (in KiB) from /proc/meminfo text.
func ParseLinuxMeminfo(raw string) (totalKB, availKB uint64) {
	sc := bufio.NewScanner(strings.NewReader(raw))
	for sc.Scan() {
		fields := strings.Fields(sc.Text())
		if len(fields) < 2 {
			continue
		}
		v, err := strconv.ParseUint(fields[1], 10, 64)
		if err != nil {
			continue
		}
		switch fields[0] {
		case "MemTotal:":
			totalKB = v
		case "MemAvailable:":
			availKB = v
		}
	}
	return totalKB, availKB
}

// ParseDHCPLeases extracts MAC -> hostname from dnsmasq /tmp/dhcp.leases lines.
func ParseDHCPLeases(raw string) map[string]string {
	out := map[string]string{}
	sc := bufio.NewScanner(strings.NewReader(raw))
	for sc.Scan() {
		f := strings.Fields(sc.Text())
		if len(f) < 4 {
			continue
		}
		mac := strings.ToLower(f[1])
		host := f[3]
		if host == "*" {
			host = ""
		}
		out[mac] = host
	}
	return out
}

// ParseLinuxARP parses /proc/net/arp rows and enriches hostnames from DHCP leases.
func ParseLinuxARP(raw string, leases map[string]string) []LanDevice {
	devices := make([]LanDevice, 0)
	sc := bufio.NewScanner(strings.NewReader(raw))
	first := true
	for sc.Scan() {
		if first {
			first = false
			continue
		}
		f := strings.Fields(sc.Text())
		if len(f) < 6 {
			continue
		}
		mac := strings.ToLower(f[3])
		if mac == "00:00:00:00:00:00" {
			continue
		}
		devices = append(devices, LanDevice{
			IP:       f[0],
			MAC:      mac,
			Hostname: leases[mac],
			Iface:    f[5],
			Online:   f[2] != "0x0",
		})
	}
	return devices
}

func CollectSystemMetrics() SystemMetrics {
	var ms runtime.MemStats
	runtime.ReadMemStats(&ms)

	metrics := SystemMetrics{
		Version: releaseVersion,
		GOOS:    runtime.GOOS,
		GOARCH:  runtime.GOARCH,
		NumCPU:  runtime.NumCPU(),
		LoadAvg: []string{},
		Memory: MemoryMetrics{
			GoAllocKB: ms.Alloc / 1024,
		},
		Interfaces: []string{},
	}

	if ifaces, err := net.Interfaces(); err == nil {
		for _, iface := range ifaces {
			if iface.Flags&net.FlagLoopback != 0 {
				continue
			}
			metrics.Interfaces = append(metrics.Interfaces, iface.Name)
		}
	}

	if raw, err := os.ReadFile("/proc/meminfo"); err == nil {
		total, avail := ParseLinuxMeminfo(string(raw))
		metrics.Memory.TotalKB = total
		metrics.Memory.AvailableKB = avail
		if total > avail {
			metrics.Memory.UsedKB = total - avail
		}
	}
	if raw, err := os.ReadFile("/proc/uptime"); err == nil {
		f := strings.Fields(string(raw))
		if len(f) > 0 {
			if sec, err := strconv.ParseFloat(f[0], 64); err == nil && sec >= 0 {
				metrics.UptimeSec = int64(sec)
			}
		}
	}
	if raw, err := os.ReadFile("/proc/loadavg"); err == nil {
		f := strings.Fields(string(raw))
		if len(f) >= 3 {
			metrics.LoadAvg = f[:3]
		}
	}
	if _, err := os.Stat("/sbin/fw4"); err == nil {
		metrics.FW4Ready = true
	} else if _, err := os.Stat("/usr/sbin/nft"); err == nil {
		metrics.FW4Ready = true
	}
	if _, err := os.Stat("/usr/share/rpcd/ucode/luci.clashoo"); err == nil {
		metrics.ClashOORPC = true
	}
	return metrics
}

func CollectLanDevices() DevicesSnapshot {
	arpBytes, err := os.ReadFile("/proc/net/arp")
	if err != nil {
		return DevicesSnapshot{
			Supported: false,
			Note:      "LAN ARP table (/proc/net/arp) is available on Linux/OpenWrt routers.",
			Devices:   []LanDevice{},
		}
	}
	leases := map[string]string{}
	if leaseBytes, err := os.ReadFile("/tmp/dhcp.leases"); err == nil {
		leases = ParseDHCPLeases(string(leaseBytes))
	}
	return DevicesSnapshot{
		Supported: true,
		Devices:   ParseLinuxARP(string(arpBytes), leases),
	}
}
