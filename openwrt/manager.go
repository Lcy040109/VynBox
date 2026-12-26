package main

import (
	"bufio"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type CoreType string

const (
	CoreMihomo      CoreType = "mihomo"
	CoreMihomoSmart CoreType = "mihomo-smart"
	CoreSingBox     CoreType = "sing-box"
	CoreXray        CoreType = "xray"
	CoreConcord     CoreType = "concord"
)

type CoreInventoryItem struct {
	ID         CoreType `json:"id"`
	Name       string   `json:"name"`
	License    string   `json:"license"`
	Selectable bool     `json:"selectable"`
	Installed  bool     `json:"installed"`
	Active     bool     `json:"active"`
	BinaryPath string   `json:"binary_path"`
	SHA256     string   `json:"sha256,omitempty"`
}

type CoreSpec struct {
	Type       CoreType `json:"type"`
	BinaryPath string   `json:"binary_path"`
	ConfigPath string   `json:"config_path"`
	WorkDir    string   `json:"work_dir"`
}

type StatusSnapshot struct {
	Running    bool     `json:"running"`
	CoreType   CoreType `json:"core_type"`
	BinaryPath string   `json:"binary_path"`
	BinaryHash string   `json:"binary_sha256"`
	ConfigPath string   `json:"config_path"`
	PID        int      `json:"pid"`
	StartedAt  string   `json:"started_at,omitempty"`
	LastError  string   `json:"last_error,omitempty"`
	HasBackup  bool     `json:"has_backup"`
}

type Manager struct {
	live      *runtimeSnapshot
	mu        sync.Mutex
	spec      CoreSpec
	cmd       *exec.Cmd
	startedAt time.Time
	lastError string
	logs      []string
	maxLogs   int
}

func NewManager(spec CoreSpec) *Manager {
	if spec.Type == "" {
		spec.Type = CoreMihomo
	}
	return &Manager{spec: spec, maxLogs: 200}
}

func CoreArgs(coreType CoreType, configPath, workDir string) ([]string, error) {
	switch coreType {
	case CoreMihomo, CoreMihomoSmart:
		return []string{"-d", workDir, "-f", configPath}, nil
	case CoreSingBox:
		return []string{"run", "-c", configPath}, nil
	case CoreXray:
		return []string{"run", "-c", configPath}, nil
	case CoreConcord:
		return []string{"run", "-c", configPath, "-d", workDir}, nil
	default:
		return nil, fmt.Errorf("unsupported core type: %s", coreType)
	}
}

func DefaultBinaryPath(coreType CoreType) string {
	switch coreType {
	case CoreMihomo:
		return "/usr/bin/mihomo"
	case CoreMihomoSmart:
		return "/usr/bin/mihomo-smart"
	case CoreSingBox:
		return "/usr/bin/sing-box"
	case CoreXray:
		return "/usr/bin/xray"
	case CoreConcord:
		return "/usr/bin/concord"
	default:
		return ""
	}
}

func (m *Manager) ListCores() []CoreInventoryItem {
	m.mu.Lock()
	active := m.spec.Type
	activeBin := m.spec.BinaryPath
	m.mu.Unlock()

	defs := []struct {
		id         CoreType
		name       string
		license    string
		selectable bool
	}{
		{CoreMihomo, "Mihomo", "GPL-3.0", true},
		{CoreMihomoSmart, "Mihomo Smart", "GPL-3.0", true},
		{CoreSingBox, "sing-box", "GPL-3.0-or-later", true},
		{CoreXray, "Xray-core", "MPL-2.0", true},
		{CoreConcord, "Concord", "GPL-3.0-or-later", true},
	}

	out := make([]CoreInventoryItem, 0, len(defs))
	for _, d := range defs {
		bin := DefaultBinaryPath(d.id)
		if d.id == active && activeBin != "" {
			bin = activeBin
		}
		item := CoreInventoryItem{
			ID:         d.id,
			Name:       d.name,
			License:    d.license,
			Selectable: d.selectable,
			Active:     d.id == active,
			BinaryPath: bin,
		}
		if bin != "" {
			if st, err := os.Stat(bin); err == nil && !st.IsDir() {
				item.Installed = true
				if h, err := FileSHA256(bin); err == nil {
					item.SHA256 = h
				}
			}
		}
		out = append(out, item)
	}
	return out
}

func (m *Manager) SelectCore(target CoreType) error {
	bin := DefaultBinaryPath(target)
	if bin == "" {
		return fmt.Errorf("unsupported core type: %s", target)
	}
	if _, err := os.Stat(bin); err != nil {
		return fmt.Errorf("core binary not installed: %s", bin)
	}
	if err := m.Stop(); err != nil {
		return err
	}
	m.mu.Lock()
	m.spec.Type = target
	m.spec.BinaryPath = bin
	m.lastError = ""
	m.mu.Unlock()
	m.appendLog(fmt.Sprintf("selected core %s (%s)", target, bin))
	return nil
}

func FileSHA256(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

func (m *Manager) appendLog(line string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.logs = append(m.logs, fmt.Sprintf("%s %s", time.Now().Format("15:04:05"), line))
	if len(m.logs) > m.maxLogs {
		m.logs = m.logs[len(m.logs)-m.maxLogs:]
	}
}

func (m *Manager) backupPath() string {
	return m.spec.ConfigPath + ".bak"
}

func (m *Manager) Status() StatusSnapshot {
	m.mu.Lock()
	defer m.mu.Unlock()
	snap := StatusSnapshot{
		Running:    m.cmd != nil && m.cmd.Process != nil,
		CoreType:   m.spec.Type,
		BinaryPath: m.spec.BinaryPath,
		ConfigPath: m.spec.ConfigPath,
		LastError:  m.lastError,
	}
	if snap.Running {
		snap.PID = m.cmd.Process.Pid
		snap.StartedAt = m.startedAt.Format(time.RFC3339)
	}
	if h, err := FileSHA256(m.spec.BinaryPath); err == nil {
		snap.BinaryHash = h
	}
	if _, err := os.Stat(m.backupPath()); err == nil {
		snap.HasBackup = true
	}
	return snap
}

func (m *Manager) Logs() []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]string, len(m.logs))
	copy(out, m.logs)
	return out
}

func (m *Manager) ReadConfig() (string, error) {
	data, err := os.ReadFile(m.spec.ConfigPath)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return "", nil
		}
		return "", err
	}
	return string(data), nil
}

func ValidateConfigText(coreType CoreType, content string) error {
	trimmed := strings.TrimSpace(content)
	if trimmed == "" {
		return errors.New("configuration cannot be empty")
	}
	if len(trimmed) > 4*1024*1024 {
		return errors.New("configuration exceeds 4 MiB limit")
	}
	switch coreType {
	case CoreSingBox, CoreXray:
		if !strings.HasPrefix(trimmed, "{") || !strings.HasSuffix(trimmed, "}") {
			return fmt.Errorf("%s requires valid JSON object config", coreType)
		}
	case CoreMihomo, CoreMihomoSmart, CoreConcord:
		if !strings.Contains(trimmed, ":") {
			return fmt.Errorf("%s requires valid YAML key-value config", coreType)
		}
	default:
		return fmt.Errorf("unsupported core type: %s", coreType)
	}
	return nil
}

func (m *Manager) SaveConfig(content string) error {
	if err := ValidateConfigText(m.spec.Type, content); err != nil {
		return err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := os.MkdirAll(filepath.Dir(m.spec.ConfigPath), 0o755); err != nil {
		return err
	}
	if prev, err := os.ReadFile(m.spec.ConfigPath); err == nil && len(prev) > 0 {
		_ = os.WriteFile(m.backupPath(), prev, 0o600)
	}
	tmp := m.spec.ConfigPath + ".tmp"
	if err := os.WriteFile(tmp, []byte(content), 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, m.spec.ConfigPath)
}

func (m *Manager) RollbackConfig() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	bak, err := os.ReadFile(m.backupPath())
	if err != nil {
		return fmt.Errorf("no backup available: %w", err)
	}
	tmp := m.spec.ConfigPath + ".tmp"
	if err := os.WriteFile(tmp, bak, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, m.spec.ConfigPath)
}

func (m *Manager) Start() error {
	m.mu.Lock()
	if m.cmd != nil && m.cmd.Process != nil {
		m.mu.Unlock()
		return nil
	}
	if _, err := os.Stat(m.spec.BinaryPath); err != nil {
		m.lastError = fmt.Sprintf("core binary missing: %v", err)
		m.mu.Unlock()
		return errors.New(m.lastError)
	}
	if _, err := os.Stat(m.spec.ConfigPath); err != nil {
		m.lastError = fmt.Sprintf("config file missing: %v", err)
		m.mu.Unlock()
		return errors.New(m.lastError)
	}
	live, err := m.spec.runtimeConfig()
	if err != nil {
		m.lastError = err.Error()
		m.mu.Unlock()
		return err
	}
	path := live.path
	private := path != m.spec.ConfigPath
	args, err := CoreArgs(m.spec.Type, path, m.spec.WorkDir)
	if err != nil {
		m.lastError = err.Error()
		m.mu.Unlock()
		return err
	}
	cmd := exec.Command(m.spec.BinaryPath, args...)
	var stdout, stderr io.ReadCloser
	// A native error can include full authentication fields. Never stream it for private chains.
	if !private {
		stdout, _ = cmd.StdoutPipe()
		stderr, _ = cmd.StderrPipe()
	}
	if err := cmd.Start(); err != nil {
		if private {
			os.Remove(path)
		}
		m.lastError = err.Error()
		m.mu.Unlock()
		return err
	}
	m.cmd = cmd
	m.live = live
	m.startedAt = time.Now()
	m.lastError = ""
	m.mu.Unlock()

	m.appendLog(fmt.Sprintf("started %s (pid=%d)", m.spec.Type, cmd.Process.Pid))
	go m.pipeLogs(stdout, live)
	go m.pipeLogs(stderr, live)
	go func() {
		err := cmd.Wait()
		m.mu.Lock()
		if live.path != m.spec.ConfigPath {
			os.Remove(live.path)
		}
		if m.cmd == cmd {
			m.cmd = nil
			if err != nil {
				m.lastError = err.Error()
			}
		}
		m.mu.Unlock()
		m.appendLog(fmt.Sprintf("core exited: %v", err))
	}()
	return nil
}

func (m *Manager) pipeLogs(r io.Reader, source *runtimeSnapshot) {
	if r == nil {
		return
	}
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		m.mu.Lock()
		hidden := source == nil || source.private || source != m.live
		m.mu.Unlock()
		if !hidden {
			m.appendLog(sc.Text())
		}
	}
}

func (m *Manager) Stop() error {
	m.mu.Lock()
	cmd := m.cmd
	if cmd == nil || cmd.Process == nil {
		m.mu.Unlock()
		return nil
	}
	err := cmd.Process.Kill()
	m.cmd = nil
	m.mu.Unlock()
	m.appendLog("stopped core")
	return err
}
