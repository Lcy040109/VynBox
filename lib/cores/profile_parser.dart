part of 'config_adapter.dart';

typedef _ParseResult = ({UnifiedProfileConfig? config, List<String> errors});
_ParseResult _invalid(String message) => (config: null, errors: [message]);

bool _builtin(String target) =>
    const ['DIRECT', 'REJECT', 'REJECT-DROP'].contains(target.toUpperCase());

bool _isRejectTarget(String target) =>
    const ['REJECT', 'REJECT-DROP'].contains(target.toUpperCase());

bool _isDirectTarget(String target) => target.toUpperCase() == 'DIRECT';

Object? _yamlToJsonSafe(Object? value) {
  if (value is YamlMap) {
    return {
      for (final entry in value.entries)
        entry.key.toString(): _yamlToJsonSafe(entry.value),
    };
  }
  if (value is Map) {
    return {
      for (final entry in value.entries)
        entry.key.toString(): _yamlToJsonSafe(entry.value),
    };
  }
  if (value is Iterable) {
    return value.map(_yamlToJsonSafe).toList();
  }
  return value;
}

Map<String, Object?> _yamlMapToPlainMap(YamlMap map) =>
    (_yamlToJsonSafe(map) as Map).cast<String, Object?>();

/// Resolves a group or node name to a concrete target (builtin or translated node).
/// Walks nested groups cleanly, skips unsupported nodes inside a group when
/// [allowedNodes] is provided, and returns null on cycles or missing targets.
String? _resolveTargetForCore(
  String rawTarget,
  Map<String, List<String>> groups,
  Set<String> allKnownNodes,
  Set<String> allowedNodes, [
  Set<String>? visiting,
]) {
  if (_builtin(rawTarget)) return rawTarget.toUpperCase();
  if (allowedNodes.contains(rawTarget)) return rawTarget;
  final members = groups[rawTarget];
  if (members == null) {
    return allKnownNodes.contains(rawTarget) ? null : null;
  }
  final seen = visiting ?? <String>{};
  if (!seen.add(rawTarget)) return null;
  for (final member in members) {
    final resolved = _resolveTargetForCore(
      member,
      groups,
      allKnownNodes,
      allowedNodes,
      seen,
    );
    if (resolved != null) {
      seen.remove(rawTarget);
      return resolved;
    }
  }
  seen.remove(rawTarget);
  return null;
}

bool _hasValidReference(
  String rawTarget,
  Map<String, List<String>> groups,
  Set<String> allKnownNodes, [
  Set<String>? visiting,
]) {
  if (_builtin(rawTarget) || allKnownNodes.contains(rawTarget)) return true;
  final members = groups[rawTarget];
  if (members == null) return false;
  final seen = visiting ?? <String>{};
  if (!seen.add(rawTarget)) return false;
  for (final m in members) {
    if (_hasValidReference(m, groups, allKnownNodes, seen)) {
      seen.remove(rawTarget);
      return true;
    }
  }
  seen.remove(rawTarget);
  return false;
}

({bool blocked, bool warnOnly}) _checkSkippedRejectLeak({
  required UnifiedProfileConfig cfg,
  required Set<String> allNames,
  required Set<String> allowed,
  required Map<int, String> resolvedTargetsByIndex,
  required bool effectiveFinalIsDirect,
}) {
  var warnOnly = false;
  for (final item in cfg.unsupportedRuleItems) {
    final resolvedAll = _resolveTargetForCore(
      item.target,
      cfg.groups,
      allNames,
      allNames,
    );
    final resolvedCore = _resolveTargetForCore(
      item.target,
      cfg.groups,
      allNames,
      allowed,
    );
    final isReject =
        _isRejectTarget(item.target) ||
        (resolvedAll != null && _isRejectTarget(resolvedAll)) ||
        (resolvedCore != null && _isRejectTarget(resolvedCore));
    if (!isReject) continue;

    var canHitDirect = effectiveFinalIsDirect;
    if (!canHitDirect) {
      for (var i = item.afterRuleIndex; i < cfg.rules.length; i++) {
        final subsequent = resolvedTargetsByIndex[i];
        if (subsequent != null && _isDirectTarget(subsequent)) {
          canHitDirect = true;
          break;
        }
      }
    }
    if (canHitDirect) return (blocked: true, warnOnly: false);
    warnOnly = true;
  }
  return (blocked: false, warnOnly: warnOnly);
}

_ParseResult _parseProfile(String yamlContent) {
  final trimmed = yamlContent.trim();
  if (trimmed.isEmpty) {
    return (config: null, errors: const ['Profile content is empty.']);
  }
  Object? doc;
  try {
    doc = loadYaml(trimmed);
  } catch (_) {
    return (config: null, errors: const ['YAML 解析失败，请检查订阅格式。']);
  }
  if (doc is! YamlMap) {
    return (
      config: null,
      errors: const ['Top-level YAML must be a key-value mapping.'],
    );
  }

  final ignoredSections = <String>[];
  const clashOnlySections = [
    'dns',
    'hosts',
    'rule-providers',
    'sub-rules',
    'listeners',
    'tun',
    'sniffer',
    'script',
    'tunnels',
  ];
  for (final key in clashOnlySections) {
    if (doc.containsKey(key)) ignoredSections.add(key);
  }

  final mixedPort =
      doc['mixed-port'] ?? doc['port'] ?? UnifiedConfigAdapter.defaultMixedPort;
  if (mixedPort is! int || mixedPort < 1 || mixedPort > 65535) {
    return _invalid('本地端口无效。');
  }
  final allowLan = doc['allow-lan'] == true;
  final mode = doc['mode']?.toString().trim().toLowerCase() ?? 'rule';
  if (!const ['rule', 'global', 'direct'].contains(mode)) {
    return _invalid('不支持的运行模式：$mode，请切换为 rule/global/direct 或使用原生配置。');
  }

  final names = <String>{};
  final nodes = <UnifiedProxyNode>[];
  final rawProxies = doc['proxies'];
  if (rawProxies is YamlList) {
    for (final entry in rawProxies) {
      if (entry is! YamlMap) return _invalid('节点格式错误。');
      final name = entry['name']?.toString().trim() ?? '';
      final type = entry['type']?.toString().trim().toLowerCase() ?? '';
      final server = entry['server']?.toString().trim() ?? '';
      final rawPort = entry['port'];
      final port = rawPort is int ? rawPort : int.tryParse('$rawPort');
      if (name.isEmpty ||
          type.isEmpty ||
          server.isEmpty ||
          port == null ||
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

  if (nodes.isEmpty) {
    return _invalid('统一转换需要内联节点（当前无可用内联 proxies），请改用 Mihomo Smart 或原生配置。');
  }

  final groups = <String, List<String>>{};
  final groupOrder = <String>[];
  final staticSelectors = <String>{};
  final providerBackedGroups = <String>[];
  final rawGroups = doc['proxy-groups'] ?? const [];
  if (rawGroups is! List) return _invalid('策略组格式错误。');
  for (final g in rawGroups) {
    if (g is! Map) return _invalid('策略组格式错误。');
    final name = g['name']?.toString().trim() ?? '';
    if (name.isEmpty ||
        _builtin(name) ||
        names.contains(name) ||
        groups.containsKey(name)) {
      return _invalid('策略组名称无效或重复。');
    }
    final rawMembers = g['proxies'];
    final members = rawMembers is List
        ? rawMembers.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    if (members.isEmpty) {
      if (g.containsKey('use')) {
        // Subscription provider-backed group without inline proxies: fallback to all inline nodes with warning.
        groups[name] = nodes.map((n) => n.name).toList();
        providerBackedGroups.add(name);
      } else {
        return _invalid('策略组 "$name" 缺少有效成员。');
      }
    } else {
      groups[name] = members;
    }
    if (g['type'] == 'select' && !g.containsKey('use') &&
        !g.containsKey('exclude-type') &&
        !g.keys.any((key) => key.toString().startsWith('include-') ||
            key.toString().contains('filter'))) {
      staticSelectors.add(name);
    }
    groupOrder.add(name);
  }

  final primaryTarget = groupOrder.isEmpty ? nodes.first.name : groupOrder.first;
  if (!_hasValidReference(primaryTarget, groups, names)) {
    return _invalid('策略组循环或出口不存在。');
  }

  final rules = <UnifiedRoutingRule>[];
  final unsupportedRules = <String>[];
  final unsupportedRuleItems = <UnifiedUnsupportedRule>[];
  final resolvingIpRejectRules = <String>[];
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

      if (kind == 'MATCH' && parts.length == 2) {
        final target = parts[1];
        if (!_hasValidReference(target, groups, names)) {
          return _invalid('兜底出口不存在或存在循环。');
        }
        rules.add(
          UnifiedRoutingRule(
            kind: 'MATCH',
            pattern: '',
            target: target,
            rawLine: line,
          ),
        );
        continue;
      }

      if (parts.length >= 3) {
        final pattern = parts[1];
        final target = parts[2];
        final extra = parts.length >= 4 ? parts[3].toLowerCase() : '';
        final targetIsKnown = _hasValidReference(target, groups, names);
        final resolvedAll = _resolveTargetForCore(target, groups, names, names);

        if (const {'DOMAIN', 'DOMAIN-SUFFIX', 'DOMAIN-KEYWORD'}.contains(kind) &&
            parts.length == 3) {
          if (!targetIsKnown || pattern.isEmpty) {
            return _invalid('分流规则无效或出口不存在。');
          }
          rules.add(
            UnifiedRoutingRule(
              kind: kind,
              pattern: pattern,
              target: target,
              rawLine: line,
            ),
          );
          continue;
        }

        if (const {'IP-CIDR', 'IP-CIDR6'}.contains(kind) &&
            (parts.length == 3 || (parts.length == 4 && extra == 'no-resolve'))) {
          if (!targetIsKnown || pattern.isEmpty) {
            return _invalid('分流规则无效或出口不存在。');
          }
          final hasNoResolve = parts.length == 4 && extra == 'no-resolve';
          if (!hasNoResolve &&
              (_isRejectTarget(target) ||
                  (resolvedAll != null && _isRejectTarget(resolvedAll)))) {
            resolvingIpRejectRules.add(line);
          }
          rules.add(
            UnifiedRoutingRule(
              kind: kind,
              pattern: pattern,
              target: target,
              rawLine: line,
              noResolve: hasNoResolve,
            ),
          );
          continue;
        }

        if (kind == 'GEOIP' &&
            pattern.toUpperCase() == 'LAN' &&
            (parts.length == 3 || (parts.length == 4 && extra == 'no-resolve'))) {
          if (!targetIsKnown) {
            return _invalid('分流规则无效或出口不存在。');
          }
          rules.add(
            UnifiedRoutingRule(
              kind: 'GEOIP-LAN',
              pattern: 'LAN',
              target: target,
              rawLine: line,
              noResolve: true,
            ),
          );
          continue;
        }

        if (kind == 'DST-PORT' && parts.length == 3) {
          final p = int.tryParse(pattern);
          if (!targetIsKnown || p == null || p < 1 || p > 65535) {
            return _invalid('端口分流规则无效或出口不存在。');
          }
          rules.add(
            UnifiedRoutingRule(
              kind: 'DST-PORT',
              pattern: pattern,
              target: target,
              rawLine: line,
            ),
          );
          continue;
        }

        // Unsupported rule type (GEOSITE, GEOIP,CN, RULE-SET, PROCESS-NAME, etc.).
        unsupportedRules.add(line);
        unsupportedRuleItems.add(
          UnifiedUnsupportedRule(
            rawLine: line,
            target: target,
            afterRuleIndex: rules.length,
          ),
        );
      } else {
        unsupportedRules.add(line);
      }
    }
  }

  // Always block IP-CIDR/IP-CIDR6 REJECT rules lacking no-resolve because
  // neither sing-box nor Xray AsIs resolves domains for IP rules, allowing bypass.
  if (resolvingIpRejectRules.isNotEmpty) {
    return _invalid('IP 拒绝规则缺少 no-resolve，域名访问可绕过拦截，请添加 no-resolve 或使用 Mihomo Smart / 原生配置。');
  }

  // If no MATCH rule exists in a simple config, synthesize default fallback safely.
  if (rules.isNotEmpty && rules.last.kind != 'MATCH') {
    rules.add(
      UnifiedRoutingRule(
        kind: 'MATCH',
        pattern: '',
        target: primaryTarget,
        rawLine: 'MATCH,$primaryTarget',
      ),
    );
  }

  return (
    config: UnifiedProfileConfig(
      mixedPort: mixedPort,
      allowLan: allowLan,
      mode: mode,
      nodes: List.unmodifiable(nodes),
      groups: Map.unmodifiable(groups),
      staticSelectors: Set.unmodifiable(staticSelectors),
      hasPrivateRoutes: doc.containsKey('x-vynbox-private-routes'),
      primaryTarget: primaryTarget,
      selectedNodeName: _resolveTargetForCore(
        primaryTarget,
        groups,
        names,
        names,
      ),
      rules: List.unmodifiable(rules),
      unsupportedRules: List.unmodifiable(unsupportedRules),
      unsupportedRuleItems: List.unmodifiable(unsupportedRuleItems),
      ignoredSections: List.unmodifiable(ignoredSections),
      providerBackedGroups: List.unmodifiable(providerBackedGroups),
    ),
    errors: const [],
  );
}
