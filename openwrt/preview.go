package main

import (
	"errors"
	"fmt"
	"io"
	"strconv"
	"strings"

	"go.yaml.in/yaml/v3"
)

// Parse a bounded administrator-supplied document without saving it or
// returning parser diagnostics that might include authentication fields.
func previewResources(raw string, fallback string) ([]proxyResource, error) {
	var doc yaml.Node
	decoder := yaml.NewDecoder(strings.NewReader(raw))
	if len(raw) > 128*1024 || decoder.Decode(&doc) != nil || decoder.Decode(new(yaml.Node)) != io.EOF || len(doc.Content) != 1 {
		return nil, errors.New("需要一份 128 KiB 以内的 YAML 或 JSON 文件")
	}
	list := doc.Content[0]
	if nodes := getField(list, "proxies"); nodes != nil {
		list = nodes
	}
	entries := list.Content
	if list.Kind == yaml.MappingNode {
		entries = []*yaml.Node{list}
	}
	if len(entries) == 0 || len(entries) > 128 {
		return nil, errors.New("需要 1 至 128 个代理对象")
	}
	out := make([]proxyResource, 0, len(entries))
	for i, node := range entries {
		entry, err := readResource(node, fallback)
		if err != nil {
			return nil, fmt.Errorf("第 %d 项 · %w", i+1, err)
		}
		out = append(out, entry)
	}
	lib := proxyLibrary{Resources: out}
	if err := lib.attach(&yaml.Node{Kind: yaml.MappingNode}); err != nil {
		return nil, err
	}
	return out, nil
}

func readResource(node *yaml.Node, fallback string) (proxyResource, error) {
	var r proxyResource
	if node.Kind != yaml.MappingNode {
		return r, errors.New("需要独立节点对象")
	}
	seen := map[string]bool{}
	for i := 0; i < len(node.Content); i += 2 {
		key := node.Content[i].Value
		val := node.Content[i+1]
		if seen[key] || val.Kind != yaml.ScalarNode || val.Tag == "!!null" {
			return r, errors.New("请核对字段类型和重复参数")
		}
		seen[key] = true
		switch key {
		case "name", "type", "server", "port", "username", "password", "sni":
		case "tls", "skip-cert-verify", "udp":
			if val.Tag != "!!bool" || (val.Value != "true" && val.Value != "false") {
				return r, errors.New("TLS、证书验证和 UDP 需布尔值")
			}
		default:
			return r, errors.New("含依赖或暂不支持的参数，请改用当前配置节点")
		}
	}
	r.Protocol = value(node, "type")
	if r.Protocol == "" {
		r.Protocol = fallback
	}
	switch r.Protocol {
	case "http", "https", "socks5", "socks5h", "socks4", "socks4a":
	default:
		return r, errors.New("请选择完整的代理协议")
	}
	if value(node, "skip-cert-verify") == "true" {
		return r, errors.New("不允许关闭 TLS 验证")
	}
	if value(node, "tls") == "true" {
		if r.Protocol != "http" && r.Protocol != "https" {
			return r, errors.New("此协议暂不支持启用 TLS")
		}
		r.Protocol = "https"
	}
	r.SNI = value(node, "sni")
	r.UDP = value(node, "udp") == "true"
	if (r.UDP && r.Protocol != "socks5") || (r.SNI != "" && r.Protocol != "https") || (r.Protocol == "https" && value(node, "tls") == "false") {
		return r, errors.New("协议与 TLS、SNI 或 UDP 不匹配")
	}
	r.Username = value(node, "username")
	r.Secret = value(node, "password")
	if (r.Username == "") != (r.Secret == "") {
		return r, errors.New("用户名与密码需同时提供")
	}
	r.Server = value(node, "server")
	r.Port, _ = strconv.Atoi(value(node, "port"))
	r.Name = value(node, "name")
	if r.Name == "" {
		r.Name = r.Server + ":" + strconv.Itoa(r.Port)
	}
	r.Category = "unknown"
	r.Enabled = true
	r.ID = strconv.Itoa(node.Line) + "-" + strconv.Itoa(node.Column)
	return r, nil
}
