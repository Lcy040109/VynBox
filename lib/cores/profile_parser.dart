part of 'config_adapter.dart';

typedef _ParseResult = ({UnifiedProfileConfig? config, List<String> errors});
_ParseResult _invalid(String message) => (config: null, errors: [message]);
bool _builtin(String target) =>
    const ['DIRECT', 'REJECT', 'REJECT-DROP'].contains(target.toUpperCase());

bool _hasRequiredTargets(UnifiedProfileConfig cfg, List<String> translated) {
  final available = translated.toSet();
  if (available.isEmpty) return false;
  if (cfg.rules.isEmpty) return available.contains(cfg.selectedNodeName);
  return cfg.rules.every(
    (r) => _builtin(r.target) || available.contains(r.target),
  );
}

String? _conversionError(UnifiedProfileConfig cfg, CoreKind kind) {
  if (cfg.allowLan || cfg.mode != 'rule') {
    return '统一模式仅支持本机监听和规则模式，请使用原生配置。';
  }
  for (final n in cfg.nodes) {
    if (kind == CoreKind.xray && n.type == 'hysteria2') continue;
    final raw = n.raw;
    final tls = raw['tls'];
    const supported = {
      'name',
      'type',
      'server',
      'port',
      'username',
      'password',
      'uuid',
      'tls',
      'network',
      'sni',
      'servername',
      'skip-cert-verify',
      'cipher',
      'alterId',
      'flow',
    };
    if (raw.keys.any((key) => !supported.contains(key)) ||
        (kind == CoreKind.xray &&
            (raw.containsKey('sni') ||
                raw.containsKey('servername') ||
                raw.containsKey('skip-cert-verify'))) ||
        ((n.type == 'http' || n.type == 'socks5') &&
            (raw.containsKey('username') != raw.containsKey('password')))) {
      return '节点参数无法完整保留，请改用原生配置。';
    }
    final supportsTls =
        kind == CoreKind.singBox &&
        const ['http', 'vmess', 'vless'].contains(n.type);
    if ((tls != null && tls != false && (tls != true || !supportsTls)) ||
        (kind == CoreKind.xray && n.type == 'trojan') ||
        (raw['network'] != null && raw['network'] != 'tcp') ||
        (raw['alterId'] != null && raw['alterId'] is! int) ||
        const [
          'reality-opts',
          'ws-opts',
          'grpc-opts',
          'plugin',
          'obfs',
          'dialer-proxy',
          'client-fingerprint',
          'alpn',
        ].any(raw.containsKey)) {
      return '节点含无法安全转换的传输或加密设置，请使用内核原生配置。';
    }
  }
  return null;
}

_ParseResult _parseProfile(String yamlContent) {
  final trimmed = yamlContent.trim();
  if (trimmed.isEmpty) {
    return (config: null, errors: const ['Profile content is empty.']);
  }
  Object? doc;
  try {
    doc = loadYaml(trimmed);
  } catch (e) {
    return (config: null, errors: const ['YAML 解析失败，请检查订阅格式。']);
  }
  if (doc is! YamlMap) {
    return (
      config: null,
      errors: const ['Top-level YAML must be a key-value mapping.'],
    );
  }

  if (const [
    'dns',
    'hosts',
    'rule-providers',
    'sub-rules',
    'listeners',
    'tun',
    'authentication',
    'sniffer',
    'script',
    'tunnels',
  ].any(doc.containsKey)) {
    return _invalid('配置含 DNS、规则集、监听或高级策略，无法安全转换，请使用原生配置。');
  }
  final mixedPort =
      doc['mixed-port'] ?? doc['port'] ?? UnifiedConfigAdapter.defaultMixedPort;
  if (mixedPort is! int || mixedPort < 1 || mixedPort > 65535) {
    return _invalid('本地端口无效。');
  }
  final allowLan = doc['allow-lan'] == true;
  final mode = doc['mode']?.toString().trim().toLowerCase() ?? 'rule';

  final names = <String>{};
  final nodes = <UnifiedProxyNode>[];
  final rawProxies = doc['proxies'];
  if (rawProxies is YamlList) {
    for (final entry in rawProxies) {
      if (entry is! YamlMap) return _invalid('节点格式错误。');
      final name = entry['name']?.toString().trim() ?? '';
      final type = entry['type']?.toString().trim().toLowerCase() ?? '';
      final server = entry['server']?.toString().trim() ?? '';
      final port = entry['port'];
      if (name.isEmpty ||
          type.isEmpty ||
          server.isEmpty ||
          port is! int ||
          port <= 0 ||
          port > 65535 ||
          _builtin(name) ||
          name.toLowerCase() == 'block' ||
          !names.add(name)) {
        return _invalid('节点字段不完整、端口无效或名称冲突。');
      }
      nodes.add(
        UnifiedProxyNode(
          name: name,
          type: type,
          server: server,
          port: port,
          raw: _yamlMapToPlainMap(entry),
        ),
      );
    }
  }

  if (nodes.isEmpty || doc.containsKey('proxy-providers')) {
    return _invalid('统一转换需要明确的内联节点，无法展开订阅提供器，请使用原生配置。');
  }
  final groups = <String, String>{};
  final rawGroups = doc['proxy-groups'] ?? const [];
  if (rawGroups is! List) return _invalid('策略组格式错误。');
  for (final g in rawGroups) {
    if (g is! Map ||
        g['type'] != 'select' ||
        g['proxies'] is! List ||
        (g['proxies'] as List).isEmpty ||
        g.containsKey('use') ||
        g.containsKey('dialer-proxy')) {
      return _invalid('统一转换仅支持静态选择组，请使用原生配置。');
    }
    final name = g['name'];
    if (name is! String ||
        name.isEmpty ||
        _builtin(name) ||
        names.contains(name) ||
        groups.containsKey(name)) {
      return _invalid('策略组名称无效或重复。');
    }
    groups[name] = (g['proxies'] as List).first.toString();
  }
  String? resolve(String target) {
    final visited = <String>{};
    while (groups.containsKey(target)) {
      if (!visited.add(target)) return null;
      target = groups[target]!;
    }
    return names.contains(target) || _builtin(target) ? target : null;
  }

  final selectedNode = groups.isEmpty
      ? nodes.first.name
      : resolve(groups.keys.first);
  if (selectedNode == null) return _invalid('策略组循环或出口不存在。');
  final rules = <UnifiedRoutingRule>[];
  final unsupportedRules = <String>[];
  final rawRules = doc['rules'];
  if (rawRules != null && rawRules is! List) return _invalid('规则列表格式错误。');
  if (rawRules is YamlList) {
    for (final entry in rawRules) {
      final line = entry?.toString().trim() ?? '';
      if (line.isEmpty) continue;
      final parts = line.split(',').map((e) => e.trim()).toList();
      if (parts.isEmpty) continue;
      final kind = parts[0].toUpperCase();
      if (rules.isNotEmpty && rules.last.kind == 'MATCH') {
        return _invalid('MATCH 必须是末条规则。');
      }
      if (const ['IP-CIDR','IP-CIDR6'].contains(kind) &&
          (parts.length != 4 || parts.last != 'no-resolve')) {
        return _invalid('IP 规则需要域名解析，无法等价转换，请使用原生配置。');
      }
      if (kind == 'MATCH' && parts.length == 2) {
        final target = resolve(parts[1]);
        if (target == null) return _invalid('兜底出口不存在或存在循环。');
        rules.add(
          UnifiedRoutingRule(
            kind: 'MATCH',
            pattern: '',
            target: target,
            rawLine: line,
          ),
        );
      } else if (const {
            'DOMAIN',
            'DOMAIN-SUFFIX',
            'DOMAIN-KEYWORD',
            'IP-CIDR',
            'IP-CIDR6',
          }.contains(kind) &&
          (parts.length == 3 ||
              (parts.length == 4 &&
                  kind.startsWith('IP-CIDR') &&
                  parts.last == 'no-resolve'))) {
        final target = resolve(parts[2]);
        if (target == null || parts[1].isEmpty) {
          return _invalid('分流规则无效或出口不存在。');
        }
        rules.add(
          UnifiedRoutingRule(
            kind: kind,
            pattern: parts[1],
            target: target,
            rawLine: line,
          ),
        );
      } else {
        unsupportedRules.add(line);
      }
    }
  }

  if ((rules.isNotEmpty && rules.last.kind != 'MATCH') ||
      (rules.isEmpty && (_builtin(selectedNode) || nodes.length > 1))) {
    return _invalid('无法确定默认出口，请在末尾指定 MATCH 规则。');
  }
  return (
    config: UnifiedProfileConfig(
      mixedPort: mixedPort,
      allowLan: allowLan,
      mode: mode,
      nodes: List.unmodifiable(nodes),
      selectedNodeName: selectedNode,
      rules: List.unmodifiable(rules),
      unsupportedRules: List.unmodifiable(unsupportedRules),
    ),
    errors: const [],
  );
}
