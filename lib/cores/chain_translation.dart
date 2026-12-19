part of 'config_adapter.dart';

/// Validate every reachable member, including unselected alternatives. A chain
/// cannot use the normal routing fallback for unsupported group members.
String? _wireChains(
  UnifiedProfileConfig cfg,
  CoreKind core,
  List<Map<String, Object?>> outbounds,
) {
  final edges = <String, String>{};
  for (final node in cfg.nodes) {
    if (!node.raw.containsKey('dialer-proxy')) continue;
    final target = node.raw['dialer-proxy'];
    if (target is! String || target.trim().isEmpty) {
      return '节点「${node.name}」的中转入口无效。';
    }
    edges[node.name] = target.trim();
  }
  if (edges.isEmpty && !cfg.hasPrivateRoutes) return null;
  final byTag = {for (final ob in outbounds) ob['tag'] as String: ob};
  final unsafe = {
    for (final node in cfg.nodes)
      if ((node.raw['skip-cert-verify'] ?? false) != false) node.name,
  };
  // Group order reflects the saved selection. A missing chain target must
  // never be silently replaced by the next member, e.g. DIRECT.
  for (final route in {
    if (cfg.rules.isEmpty || cfg.mode == 'global') ?cfg.primaryTarget,
    for (final rule in cfg.rules) rule.target,
  }) {
    var name = route;
    final seen = <String>{};
    while (cfg.groups.containsKey(name)) {
      if (!seen.add(name)) return '选定的出口策略组存在循环。';
      name = cfg.groups[name]!.first;
    }
    if (!_builtin(name) && !byTag.containsKey(name)) {
      return '已选出口无法转换，已阻止自动回退。';
    }
    if (cfg.hasPrivateRoutes && unsafe.contains(name)) {
      return '私人出口不能跳过 TLS 证书验证。';
    }
  }
  final resolved = <String, String>{};
  final stack = <String>{};

  String visit(String name) {
    if (resolved.containsKey(name)) return resolved[name]!;
    if (stack.length >= 64 || !stack.add(name)) {
      throw const FormatException('代理链或策略组存在循环依赖，或超过 64 层。');
    }
    final members = cfg.groups[name];
    if (members != null) {
      if (!cfg.staticSelectors.contains(name) ||
          name.toLowerCase() == 'block') {
        throw FormatException('中转组「$name」需要使用仅含固定成员的手选策略组。');
      }
      for (final member in members) {
        visit(member);
      }
      if (core == CoreKind.singBox) {
        outbounds.add({
          'type': 'selector',
          'tag': name,
          'outbounds': members,
          'default': members.first,
        });
        resolved[name] = name;
      } else {
        resolved[name] = resolved[members.first]!;
      }
    } else {
      if (unsafe.contains(name)) {
        throw const FormatException('代理链不能跳过 TLS 证书验证。');
      }
      final outbound = byTag[name];
      if (outbound == null) {
        throw FormatException('代理链成员「$name」缺失、不可转换或会绕过代理。');
      }
      final target = edges[name];
      if (target != null) {
        _setDialer(outbound, core, visit(target));
      }
      resolved[name] = name;
    }
    stack.remove(name);
    return resolved[name]!;
  }

  try {
    for (final name in edges.keys) {
      visit(name);
    }
  } on FormatException catch (e) {
    return e.message;
  }
  return null;
}

void _setDialer(Map<String, Object?> outbound, CoreKind core, String name) {
  if (core == CoreKind.singBox) {
    outbound['detour'] = name;
    return;
  }
  // Use the transport dialer so TLS, WebSocket and other stream settings
  // remain on the outbound itself instead of being replaced by the proxy.
  final stream = outbound['streamSettings'] as Map<String, Object?>? ?? {};
  stream['sockopt'] = {'dialerProxy': name};
  outbound['streamSettings'] = stream;
}
