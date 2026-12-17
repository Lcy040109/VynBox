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
	CoreMihomo  CoreType = "mihomo"
	CoreSingBox CoreType = "sing-box"
	CoreXray    CoreType = "xray"
)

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
	case CoreMihomo:
		return []string{"-d", workDir, "-f", configPath}, nil
	case CoreSingBox:
		return []string{"run", "-c", configPath}, nil
	case CoreXray:
		return []string{"run", "-c", configPath}, nil
	default:
		return nil, fmt.Errorf("unsupported core type: %s", coreType)
	}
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
	case CoreMihomo:
		if !strings.Contains(trimmed, ":") {
			return errors.New("mihomo requires valid YAML key-value config")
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
	args, err := CoreArgs(m.spec.Type, m.spec.ConfigPath, m.spec.WorkDir)
	if err != nil {
		m.lastError = err.Error()
		m.mu.Unlock()
		return err
	}
	cmd := exec.Command(m.spec.BinaryPath, args...)
	stdout, _ := cmd.StdoutPipe()
	stderr, _ := cmd.StderrPipe()
	if err := cmd.Start(); err != nil {
		m.lastError = err.Error()
		m.mu.Unlock()
		return err
	}
	m.cmd = cmd
	m.startedAt = time.Now()
	m.lastError = ""
	m.mu.Unlock()

	m.appendLog(fmt.Sprintf("started %s (pid=%d)", m.spec.Type, cmd.Process.Pid))
	go m.pipeLogs(stdout)
	go m.pipeLogs(stderr)
	go func() {
		err := cmd.Wait()
		m.mu.Lock()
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

func (m *Manager) pipeLogs(r io.Reader) {
	if r == nil {
		return
	}
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		m.appendLog(sc.Text())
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
