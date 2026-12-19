package main

import (
	"errors"
	"strings"

	"go.yaml.in/yaml/v3"
)

type sourceList struct {
	Nodes  map[string]*yaml.Node
	Groups map[string]*yaml.Node
}

type sourceLabel struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Protocol string `json:"protocol"`
}

func configSources(root *yaml.Node) sourceList {
	src := sourceList{Nodes: map[string]*yaml.Node{}, Groups: map[string]*yaml.Node{}}
	if nodes := getField(root, "proxies"); nodes != nil && nodes.Kind == yaml.SequenceNode {
		for _, n := range nodes.Content {
			if compatibleSource(n) {
				src.Nodes[value(n, "name")] = n
			}
		}
	}
	if groups := getField(root, "proxy-groups"); groups != nil && groups.Kind == yaml.SequenceNode {
		for _, g := range groups.Content {
			if safeFront(g, src.Nodes) {
				src.Groups[value(g, "name")] = g
			}
		}
	}
	return src
}

func compatibleSource(node *yaml.Node) bool {
	if node.Anchor != "" || value(node, "name") == "" || getField(node, "dialer-proxy") != nil || getField(node, "<<") != nil {
		return false
	}
	if field := getField(node, "skip-cert-verify"); field != nil && field.Value != "false" {
		return false
	}
	switch value(node, "type") {
	case "socks5", "http", "ss", "ssr", "vmess", "vless", "trojan", "hysteria", "hysteria2", "tuic", "wireguard", "ssh", "anytls":
		return true
	}
	return false
}

// Only explicit, non-nested selectors with no direct or provider-backed choices
// can serve as a first hop. An exit inserted elsewhere must not become a member.
func safeFront(g *yaml.Node, nodes map[string]*yaml.Node) bool {
	members := getField(g, "proxies")
	if value(g, "type") != "select" || members == nil || members.Kind != yaml.SequenceNode || len(members.Content) == 0 {
		return false
	}
	for _, field := range []string{"include-all", "include-all-proxies", "include-all-providers", "use", "<<", "filter", "exclude-filter", "exclude-type"} {
		if getField(g, field) != nil {
			return false
		}
	}
	for _, child := range members.Content {
		if nodes[child.Value] == nil {
			return false
		}
	}
	return true
}

func (s sourceList) labels() []sourceLabel {
	out := []sourceLabel{}
	for name, node := range s.Nodes {
		out = append(out, sourceLabel{"node:" + name, name, value(node, "type")})
	}
	for name := range s.Groups {
		out = append(out, sourceLabel{"group:" + name, name, "策略组入口"})
	}
	return out
}

func (s sourceList) clone(id, name, prev string) (*yaml.Node, error) {
	node := s.Nodes[strings.TrimPrefix(id, "node:")]
	if node == nil {
		return nil, errors.New("配置节点已变更或不支持链式使用")
	}
	copyNode := *node
	copyNode.Content = append([]*yaml.Node(nil), node.Content...)
	scalar := func(v string) *yaml.Node { return &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: v} }
	for i := 0; i < len(copyNode.Content); i += 2 {
		if copyNode.Content[i].Value == "name" {
			copyNode.Content[i+1] = scalar(name)
		}
	}
	if prev != "" {
		copyNode.Content = append(copyNode.Content, scalar("dialer-proxy"), scalar(prev))
	}
	return &copyNode, nil
}

func isSource(id string) bool {
	return strings.HasPrefix(id, "node:") || strings.HasPrefix(id, "group:")
}
