package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
	"unicode"

	"go.yaml.in/yaml/v3"
)

type proxyResource struct {
	UDP          bool     `json:"udp"`
	ID           string   `json:"id"`
	Name         string   `json:"name"`
	Protocol     string   `json:"protocol"`
	Server       string   `json:"server"`
	Username     string   `json:"username"`
	Secret       string   `json:"secret"`
	SNI          string   `json:"sni"`
	Country      string   `json:"country"`
	ASN          string   `json:"asn"`
	OperatorName string   `json:"operatorName"`
	Category     string   `json:"category"`
	Notes        string   `json:"notes"`
	ExpiresAt    string   `json:"expiresAt"`
	Tags         []string `json:"tags"`
	Enabled      bool     `json:"enabled"`
	Port         int      `json:"port"`
}

type proxyChain struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Group   string   `json:"group"`
	Hops    []string `json:"hops"`
	Enabled bool     `json:"enabled"`
}

type proxyLibrary struct {
	Resources []proxyResource `json:"resources"`
	Chains    []proxyChain    `json:"chains"`
}

// Compile an isolated runtime copy without writing credentials into user YAML.
func compileLibrary(core CoreType, before string, lib proxyLibrary) ([]byte, error) {
	if core != CoreMihomo && core != CoreMihomoSmart {
		return nil, errors.New("路由器代理链仅支持 Mihomo 和 Mihomo Smart")
	}
	if len(lib.Resources) > 512 || len(lib.Chains) > 64 {
		return nil, errors.New("最多保存 512 个资源和 64 条代理链")
	}
	var root yaml.Node
	src := yaml.NewDecoder(strings.NewReader(before))
	if src.Decode(&root) != nil || src.Decode(new(yaml.Node)) != io.EOF || len(root.Content) != 1 || root.Content[0].Kind != yaml.MappingNode {
		return nil, errors.New("需要单份有效的 Mihomo YAML 配置，请先加载基础配置")
	}
	cfg := root.Content[0]
	if err := lib.attach(cfg); err != nil {
		return nil, err
	}
	body, err := yaml.Marshal(cfg)
	if err != nil || len(body) > 4*1024*1024 {
		return nil, errors.New("生成配置失败或超出 4 MiB 上限")
	}
	return body, nil
}

func getField(node *yaml.Node, key string) *yaml.Node {
	if node == nil || node.Kind != yaml.MappingNode {
		return nil
	}
	for i := 0; i < len(node.Content); i += 2 {
		if node.Content[i].Value == key {
			return node.Content[i+1]
		}
	}
	return nil
}

func value(node *yaml.Node, key string) string {
	if field := getField(node, key); field != nil {
		return field.Value
	}
	return ""
}

func (lib proxyLibrary) attach(cfg *yaml.Node) error {
	src := configSources(cfg)
	for _, c := range lib.Chains {
		if c.Enabled {
			delete(src.Groups, c.Group)
		}
	}
	resources := map[string]proxyResource{}
	for _, r := range lib.Resources {
		if isSource(r.ID) {
			return errors.New("保留的资源标识")
		}
		if r.ID == "" || resources[r.ID].ID != "" || strings.TrimSpace(r.Name) == "" || r.Port < 1 || r.Port > 65535 || r.Server == "" || strings.ContainsAny(r.Server, " \t\n\r/@?#") || strings.Contains(r.Server, ":") && net.ParseIP(r.Server) == nil {
			return errors.New("请核对资源标识、名称、服务器和端口")
		}
		resources[r.ID] = r
	}
	proxies := getField(cfg, "proxies")
	if proxies == nil {
		proxies = &yaml.Node{Kind: yaml.SequenceNode}
		cfg.Content = append(cfg.Content, &yaml.Node{Kind: yaml.ScalarNode, Value: "proxies"}, proxies)
	}
	groups := getField(cfg, "proxy-groups")
	names := map[string]bool{"DIRECT": true, "REJECT": true, "REJECT-DROP": true, "PASS": true, "GLOBAL": true, "COMPATIBLE": true}
	selectors := map[string]*yaml.Node{}
	for _, list := range []*yaml.Node{proxies, groups} {
		if list == nil {
			continue
		}
		if list.Kind != yaml.SequenceNode {
			return errors.New("节点与策略组须使用列表")
		}
		for _, item := range list.Content {
			name := value(item, "name")
			names[name] = true
			if list == groups && value(item, "type") == "select" {
				selectors[name] = getField(item, "proxies")
			}
		}
	}
	ids := map[string]bool{}
	for _, chain := range lib.Chains {
		if chain.ID == "" || ids[chain.ID] || !policyPattern.MatchString(chain.ID) || strings.TrimSpace(chain.Name) == "" || len(chain.Hops) == 0 || len(chain.Hops) > 16 {
			return errors.New("请检查链名与标识，每条链需有 1 至 16 个节点")
		}
		ids[chain.ID] = true
		if err := chain.attach(resources, names, selectors[chain.Group], proxies, src); err != nil {
			return err
		}
	}
	return nil
}

func (c proxyChain) alias(i int) string {
	if i == len(c.Hops)-1 {
		return c.Name
	}
	return fmt.Sprintf("VynBox-%s-%d", c.ID, i+1)
}

func (c proxyChain) attach(resources map[string]proxyResource, names map[string]bool, group, proxies *yaml.Node, src sourceList) error {
	seen := map[string]bool{}
	prev := ""
	for i, id := range c.Hops {
		r, ok := resources[id]
		if (!ok && !isSource(id)) || seen[id] {
			return errors.New("代理链重复引用或缺少节点")
		}
		seen[id] = true
		if !c.Enabled {
			continue
		}
		if strings.HasPrefix(id, "group:") {
			prev = strings.TrimPrefix(id, "group:")
			if i != 0 || len(c.Hops) < 2 || src.Groups[prev] == nil {
				return errors.New("入口必须是独立的、无直连的手动选择组，并且不能用作出口组")
			}
			continue
		}
		if ok && !r.Enabled {
			return errors.New("代理链包含停用的资源")
		}
		if r.ExpiresAt != "" {
			expiry, err := time.Parse(time.RFC3339, r.ExpiresAt)
			if err != nil || !expiry.After(time.Now()) {
				return errors.New("资源已过期或到期时间格式错误")
			}
		}
		name := c.alias(i)
		if names[name] || strings.TrimSpace(name) != name || strings.ContainsAny(name, ",\r\n\x00") {
			return errors.New("节点名或链名冲突，请更换名称")
		}
		names[name] = true
		var node *yaml.Node
		var err error
		if ok {
			node, err = r.nativeNode(name, prev)
		} else {
			node, err = src.clone(id, name, prev)
		}
		if err != nil {
			return err
		}
		proxies.Content = append(proxies.Content, node)
		prev = name
	}
	if !c.Enabled {
		return nil
	}
	if group == nil || group.Kind != yaml.SequenceNode || len(group.Content) == 0 {
		return errors.New("请选择已有且非空的 select 策略组")
	}
	group.Content = append(group.Content, &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: c.Name})
	return nil
}

func (r proxyResource) nativeNode(name, prev string) (*yaml.Node, error) {
	data := map[string]any{"name": name, "type": r.Protocol, "server": r.Server, "port": r.Port}
	switch r.Protocol {
	case "http", "socks5":
		if r.SNI != "" {
			return nil, errors.New("仅 HTTPS 支持 SNI")
		}
	case "https":
		data["type"] = "http"
		data["tls"] = true
		if r.SNI != "" {
			data["sni"] = r.SNI
		}
	default:
		return nil, errors.New("此路由器仅支持 SOCKS5、HTTP、HTTPS 组链，未转换其他协议")
	}
	if (r.Username == "") != (r.Secret == "") {
		return nil, errors.New("请同时提供用户名与密码")
	}
	if strings.IndexFunc(r.Username, unicode.IsControl) >= 0 || strings.IndexFunc(r.Secret, unicode.IsControl) >= 0 || strings.IndexFunc(r.SNI, unicode.IsControl) >= 0 {
		return nil, errors.New("代理认证信息和 SNI 不能包含控制字符")
	}
	if r.Protocol == "socks5" && (len(r.Username) > 255 || len(r.Secret) > 255) {
		return nil, errors.New("SOCKS5 用户名及密码不得超过 255 字节")
	}
	if r.Protocol != "socks5" && strings.Contains(r.Username, ":") {
		return nil, errors.New("HTTP 用户名不能包含冒号")
	}
	if r.Username != "" {
		data["username"] = r.Username
		data["password"] = r.Secret
	}
	if r.UDP {
		if r.Protocol != "socks5" {
			return nil, errors.New("仅 SOCKS5 可设置 UDP")
		}
		data["udp"] = true
	}
	if prev != "" {
		data["dialer-proxy"] = prev
	}
	var node yaml.Node
	if err := node.Encode(data); err != nil {
		return nil, errors.New("节点编码失败")
	}
	return &node, nil
}

// Prepare an isolated 0600 snapshot. Never start the source file when compilation fails.
func (s CoreSpec) prepare(content string, lib proxyLibrary) (string, error) {
	raw, err := compileLibrary(s.Type, content, lib)
	if err != nil {
		return "", err
	}
	f, err := os.CreateTemp(filepath.Dir(s.ConfigPath), ".vynbox-*.yaml")
	if err != nil {
		return "", err
	}
	_, err = f.Write(raw)
	closeErr := f.Close()
	if err != nil || closeErr != nil {
		os.Remove(f.Name())
		return "", errors.New("配置快照写入失败")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	err = exec.CommandContext(ctx, s.BinaryPath, "-t", "-d", s.WorkDir, "-f", f.Name()).Run()
	if err != nil {
		os.Remove(f.Name())
		return "", errors.New("Mihomo 预检失败，请检查内核安装、节点参数与策略组引用，原配置未替换")
	}
	return f.Name(), nil
}
