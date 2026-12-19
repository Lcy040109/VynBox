import 'package:bett_box/features/phase5/profile_guard.dart';

import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:yaml/yaml.dart';
import 'package:path/path.dart' as p;

import 'static_isp_store.dart';

Map<String, dynamic> readConfig(String source) {
  try {
    final raw = YamlSafeSerializer.toPlainObject(
      loadYaml(PackagedCore.quoteShortIds(source)),
    );
    if (raw is Map<String, dynamic>) return raw;
  } catch (_) {
    throw const FormatException('无法读取配置，请检查 YAML 或加密状态。');
  }
  throw const FormatException('需要对象格式的订阅。');
}

List<Map<String, dynamic>> membersOf(Map<String, dynamic> config, String key) =>
    (config[key] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();

/// Library IDs, or typed references scoped to one subscription.
class RoutePlan {
  final String id, name, group, profile;
  final List<String> hops;
  final bool enabled;
  const RoutePlan({
    required this.id,
    required this.name,
    required this.hops,
    required this.group,
    this.profile = '',
    this.enabled = false,
  });
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'group': group,
    'profile': profile,
    'hops': hops,
    'enabled': enabled,
  };
  factory RoutePlan.fromJson(Map<String, dynamic> m) => RoutePlan(
    id: m['id'] as String,
    name: m['name'] as String,
    group: m['group'] as String,
    profile: m['profile'] as String,
    hops: List<String>.from(m['hops'] as List<dynamic>),
    enabled: m['enabled'] as bool,
  );
  RoutePlan toggle(bool value) =>
      RoutePlan.fromJson({...toJson(), 'enabled': value});

  /// Insert into an existing route, keeping a policy group at the entry.
  RoutePlan attach(String key, String role) {
    if (hops.contains(key)) throw const FormatException('该资源已在这条链中。');
    if (hops.length >= 16) throw const FormatException('单条链最多 16 个环节。');
    if (role == 'front' && hops.first.startsWith('group:')) {
      throw const FormatException('请先更换策略组入口。');
    }
    if (role == 'relay' && hops.length < 2) {
      throw const FormatException('需要先有前置和出口才能插入中转。');
    }
    final index = switch (role) {
      'front' => 0,
      'relay' => hops.length - 1,
      'landing' => hops.length,
      _ => throw const FormatException('未知环节。'),
    };
    return RoutePlan.fromJson({
      ...toJson(),
      'hops': [...hops]..insert(index, key),
    });
  }

  String alias(int i) => i == hops.length - 1 ? name : 'VB-$id-$i';

  List<Map<String, dynamic>> _nodes(
    Map<String, dynamic> config,
    List<StaticIspEntry> entries,
  ) {
    if (hops.isEmpty ||
        hops.length > 16 ||
        hops.toSet().length != hops.length) {
      throw const FormatException('需要 1 至 16 个不同环节。');
    }
    final nodes = membersOf(config, 'proxies');
    final output = <Map<String, dynamic>>[];
    String? front;
    for (var i = 0; i < hops.length; i++) {
      final key = hops[i];
      if (key.startsWith('group:')) {
        if (i != 0 || hops.length == 1) {
          throw const FormatException('策略组只能用作多跳入口。');
        }
        front = key.substring(6);
        _checkGroup(front, membersOf(config, 'proxy-groups'), nodes, {});
        continue;
      }
      final node = resolveNode(key, nodes, entries);
      output.add({...node, 'name': alias(i), 'dialer-proxy': ?front});
      front = alias(i);
    }
    return output;
  }

  static bool _compatible(Map<String, dynamic> node) {
    const supported = {'http', 'socks5', ...StaticIspEntry.nativeProtocols};
    return supported.contains(node['type']) &&
        !node.containsKey('dialer-proxy') &&
        (!node.containsKey('skip-cert-verify') ||
            node['skip-cert-verify'] == false);
  }

  /// Resolve a concrete, compatible hop, shared by profile and expert sessions.
  static Map<String, dynamic> resolveNode(
    String key,
    List<Map<String, dynamic>> nodes,
    List<StaticIspEntry> entries,
  ) {
    if (key.startsWith('node:')) {
      final source = nodes
          .where((m) => m['name'] == key.substring(5))
          .singleOrNull;
      if (source == null || !_compatible(source)) {
        throw const FormatException('节点缺失、已有中转、协议不支持或跳过证书校验。');
      }
      return source;
    }
    final e = entries.where((e) => e.id == key).singleOrNull;
    if (e == null || !e.enabled || e.isExpired) {
      throw const FormatException('资源不存在、已停用或已过期。');
    }
    return e.toClashProxyMap(dialerProxyOverride: '');
  }

  void _checkGroup(
    String source,
    List<Map<String, dynamic>> groups,
    List<Map<String, dynamic>> nodes,
    Set<String> stack,
  ) {
    final g = groups.where((m) => m['name'] == source).singleOrNull;
    if (source == group || !stack.add(source) || stack.length > 32) {
      throw const FormatException('入口与出口策略组存在循环依赖。');
    }
    if (g == null ||
        g['type'] != 'select' ||
        g['use'] != null ||
        g['filter'] != null ||
        g['exclude-filter'] != null ||
        g['exclude-type'] != null ||
        g.keys.any(
          (k) => k.toString().startsWith('include-all') && g[k] == true,
        ) ||
        g['proxies'] is! List<dynamic> ||
        (g['proxies'] as List<dynamic>).isEmpty) {
      throw const FormatException('请选择成员明确的手动选择组。');
    }
    for (final child in (g['proxies'] as List<dynamic>).cast<String>()) {
      if (groups.any((m) => m['name'] == child)) {
        _checkGroup(child, groups, nodes, stack);
        continue;
      }
      final n = nodes.where((m) => m['name'] == child).singleOrNull;
      if (n == null || !_compatible(n)) {
        throw const FormatException('入口策略组含直连、未知节点或嵌套中转。');
      }
    }
    stack.remove(source);
  }

  List<dynamic> _target(Map<String, dynamic> config) {
    final target = membersOf(
      config,
      'proxy-groups',
    ).where((m) => m['name'] == group && m['type'] == 'select').singleOrNull;
    if (target == null ||
        target['proxies'] is! List<dynamic> ||
        (target['proxies'] as List<dynamic>).isEmpty) {
      throw const FormatException('请选择有固定成员的出口策略组。');
    }
    return target['proxies'] as List<dynamic>;
  }

  String render(String yaml, List<StaticIspEntry> entries) {
    final config = readConfig(yaml);
    final nodes = _nodes(config, entries);
    final taken = {
      for (final m in [
        ...membersOf(config, 'proxies'),
        ...membersOf(config, 'proxy-groups'),
      ])
        m['name'],
      'DIRECT',
      'REJECT',
      'GLOBAL',
      'PASS',
      'COMPATIBLE',
      'REJECT-DROP',
    };
    if (name.trim().isEmpty ||
        name.contains(RegExp(r'[\x00-\x1f,]')) ||
        nodes.any((m) => !taken.add(m['name'])) ||
        _target(config).contains(name)) {
      throw const FormatException('出口名称为空、含保留字符或与已有节点重名。');
    }
    config['proxies'] = [...membersOf(config, 'proxies'), ...nodes];
    _target(config).add(name);
    final refs = (config[privateRoutesKey] as List<dynamic>? ?? [])
        .cast<String>();
    if (refs.contains(id)) throw const FormatException('代理链已存在，请先检查当前配置。');
    return YamlSafeSerializer.encode({
      ...config,
      privateRoutesKey: [...refs, id],
    });
  }

  /// Never overwrite profile nodes edited outside the editor.
  String detach(String yaml, List<StaticIspEntry> entries) {
    final config = readConfig(yaml);
    final originals = membersOf(config, 'proxies');
    final expected = _nodes(config, [
      for (final e in entries) e.copyWith(clearExpiresAt: true, enabled: true),
    ]);
    for (final node in expected) {
      final actual = originals
          .where((m) => m['name'] == node['name'])
          .singleOrNull;
      if (jsonEncode(actual) != jsonEncode(node)) {
        throw const FormatException('配置已被外部修改，取消操作以保护原节点。');
      }
    }
    if (!_target(config).remove(name) || _target(config).isEmpty) {
      throw const FormatException('出口组已变更或移除后为空，操作已取消。');
    }
    config['proxies'] = originals
        .where((m) => !expected.any((n) => m['name'] == n['name']))
        .toList();
    final refs = (config[privateRoutesKey] as List<dynamic>? ?? [])
        .cast<String>();
    if (!refs.remove(id)) throw const FormatException('缺少链路标记，取消修改以保护订阅。');
    if (refs.isEmpty) config.remove(privateRoutesKey);
    return YamlSafeSerializer.encode(config);
  }
}

/// Contains references only. Credentials stay in the vault.
class RouteBook {
  final String dir;
  const RouteBook(this.dir);
  File get file => File(p.join(dir, 'routes.json'));
  List<RoutePlan> load() {
    if (!file.existsSync()) return [];
    return (jsonDecode(file.readAsStringSync()) as List<dynamic>)
        .map((e) => RoutePlan.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  void save(List<RoutePlan> plans) {
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(plans), flush: true);
    tmp.renameSync(file.path);
  }
}
