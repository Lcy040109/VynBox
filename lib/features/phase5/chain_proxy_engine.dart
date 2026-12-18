import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:yaml/yaml.dart';

/// Node summary extracted from a Clash/Mihomo YAML profile for chain editing.
class ChainNodeSummary {
  final String name;
  final String type;
  final String server;
  final int port;
  final String? dialerProxy;

  const ChainNodeSummary({
    required this.name,
    required this.type,
    required this.server,
    required this.port,
    this.dialerProxy,
  });
}

/// Visual multi-hop proxy chain definition:
/// Device -> [frontNode] -> [relayNode (optional)] -> [landingNode] -> Internet.
///
/// In Mihomo `dialer-proxy` semantics:
/// - If [relayNode] is set: `landingNode.dialer-proxy = relayNode`,
///   and if [frontNode] is set: `relayNode.dialer-proxy = frontNode`.
/// - If [relayNode] is null/empty and [frontNode] is set:
///   `landingNode.dialer-proxy = frontNode`.
class ChainRouteSpec {
  final String landingNode;
  final String? relayNode;
  final String? frontNode;

  const ChainRouteSpec({
    required this.landingNode,
    this.relayNode,
    this.frontNode,
  });

  List<String> get orderedHops {
    final hops = <String>[];
    if (frontNode != null && frontNode!.trim().isNotEmpty) {
      hops.add(frontNode!.trim());
    }
    if (relayNode != null && relayNode!.trim().isNotEmpty) {
      hops.add(relayNode!.trim());
    }
    if (landingNode.trim().isNotEmpty) {
      hops.add(landingNode.trim());
    }
    return hops;
  }

  /// Computes the `node -> dialer-proxy` edges implied by this chain.
  Map<String, String> toDialerEdges() {
    final landing = landingNode.trim();
    final relay = relayNode?.trim() ?? '';
    final front = frontNode?.trim() ?? '';
    final edges = <String, String>{};
    if (landing.isEmpty) return edges;
    if (relay.isNotEmpty) {
      edges[landing] = relay;
      if (front.isNotEmpty) {
        edges[relay] = front;
      }
    } else if (front.isNotEmpty) {
      edges[landing] = front;
    }
    return edges;
  }
}

class ChainValidationResult {
  final bool valid;
  final List<String> errors;
  final List<String> warnings;
  final List<String> hopOrder;
  final List<String>? cyclePath;

  const ChainValidationResult({
    required this.valid,
    this.errors = const [],
    this.warnings = const [],
    this.hopOrder = const [],
    this.cyclePath,
  });
}

/// Engine for visual `dialer-proxy` proxy chaining with strict DFS cycle
/// detection, core boundary validation, and safe YAML round-trip serialization.
class ChainProxyEngine {
  /// Returns null if [core] natively supports YAML node-level `dialer-proxy`,
  /// or an honest human-readable blocker explaining the real core boundary.
  static String? coreSupportBlocker(CoreKind core) {
    switch (core) {
      case CoreKind.mihomo:
      case CoreKind.mihomoSmart:
        return null;
      case CoreKind.singBox:
        return 'sing-box 不直接读取 Clash dialer-proxy 字段；请切换至 Mihomo / Mihomo Smart 或在原生 JSON 中配置 outbound.detour。';
      case CoreKind.xray:
        return 'Xray-core 不支持 Clash dialer-proxy 字段；请切换至 Mihomo / Mihomo Smart 或在原生 JSON 中配置 proxySettings.tag。';
      case CoreKind.concord:
        return 'Concord 仍处于阶段六实验性评估，不支持链式代理应用。';
    }
  }

  /// Parses proxy nodes and existing `dialer-proxy` bindings from YAML.
  static List<ChainNodeSummary> parseProxies(String yamlContent) {
    final trimmed = yamlContent.trim();
    if (trimmed.isEmpty) return const [];
    final loaded = loadYaml(PackagedCore.quoteShortIds(trimmed));
    if (loaded is! YamlMap) return const [];
    final rawProxies = loaded['proxies'];
    if (rawProxies is! YamlList) return const [];

    final out = <ChainNodeSummary>[];
    for (final entry in rawProxies) {
      if (entry is! YamlMap) continue;
      final name = entry['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final type = entry['type']?.toString().trim() ?? 'unknown';
      final server = entry['server']?.toString().trim() ?? '';
      final portRaw = entry['port'];
      final port = portRaw is int
          ? portRaw
          : int.tryParse(portRaw?.toString() ?? '') ?? 0;
      final dp = entry['dialer-proxy']?.toString().trim();
      out.add(
        ChainNodeSummary(
          name: name,
          type: type,
          server: server,
          port: port,
          dialerProxy: (dp == null || dp.isEmpty) ? null : dp,
        ),
      );
    }
    return out;
  }

  /// Detects any cycle (self-loop, 2-hop, or N-hop) in a directed `node -> dialer-proxy`
  /// graph using DFS with recursion-stack tracking. Returns the cycle node path
  /// (e.g. `['A', 'B', 'A']`) or null if acyclic.
  static List<String>? detectCycle(Map<String, String> edges) {
    const unvisited = 0;
    const visiting = 1;
    const visited = 2;
    final state = <String, int>{};
    final stack = <String>[];

    List<String>? dfs(String node) {
      state[node] = visiting;
      stack.add(node);
      final next = edges[node];
      if (next != null && next.isNotEmpty) {
        final nextState = state[next] ?? unvisited;
        if (nextState == visiting) {
          final startIdx = stack.indexOf(next);
          return [...stack.sublist(startIdx), next];
        }
        if (nextState == unvisited) {
          final found = dfs(next);
          if (found != null) return found;
        }
      }
      stack.removeLast();
      state[node] = visited;
      return null;
    }

    for (final node in edges.keys) {
      if ((state[node] ?? unvisited) == unvisited) {
        final cycle = dfs(node);
        if (cycle != null) return cycle;
      }
    }
    return null;
  }

  /// Validates a proposed chain against core capability, node existence,
  /// duplicate hops, and global `dialer-proxy` acyclicity.
  static ChainValidationResult validateChain({
    required ChainRouteSpec spec,
    required List<ChainNodeSummary> availableNodes,
    CoreKind targetCore = CoreKind.mihomo,
    Set<String> availableGroupNames = const {},
  }) {
    final errors = <String>[];
    final warnings = <String>[];

    final blocker = coreSupportBlocker(targetCore);
    if (blocker != null) {
      errors.add(blocker);
    }

    final landing = spec.landingNode.trim();
    final relay = spec.relayNode?.trim() ?? '';
    final front = spec.frontNode?.trim() ?? '';

    if (landing.isEmpty) {
      errors.add('必须选择落地节点（Landing）。');
    }
    if (front.isEmpty && relay.isEmpty) {
      errors.add('请至少选择一个前置代理或中转代理以构成代理链。');
    }

    final nodeNames = availableNodes.map((n) => n.name).toSet();
    final knownTargets = {...nodeNames, ...availableGroupNames};

    if (landing.isNotEmpty && !nodeNames.contains(landing)) {
      errors.add('落地节点「$landing」不存在于当前配置的 proxies 列表中。');
    }
    if (relay.isNotEmpty && !nodeNames.contains(relay)) {
      errors.add('中转节点「$relay」不存在于当前配置的 proxies 列表中。');
    }
    if (front.isNotEmpty && !knownTargets.contains(front)) {
      errors.add('前置节点或策略组「$front」不存在于当前配置中。');
    }

    final hops = spec.orderedHops;
    if (hops.toSet().length != hops.length) {
      errors.add('代理链中存在重复节点（禁止自环或同一节点充当多跳）：${hops.join(' -> ')}');
    }

    // Build merged global dialer-proxy graph to detect indirect cycles.
    final mergedEdges = <String, String>{};
    for (final n in availableNodes) {
      if (n.dialerProxy != null && n.dialerProxy!.isNotEmpty) {
        mergedEdges[n.name] = n.dialerProxy!;
      }
    }
    final proposed = spec.toDialerEdges();
    mergedEdges.addAll(proposed);

    final cycle = detectCycle(mergedEdges);
    if (cycle != null) {
      errors.add('检测到代理环路，已阻止应用：${cycle.join(' -> ')}');
    }

    if (hops.length >= 3) {
      warnings.add('当前链路包含 ${hops.length} 跳，请注意叠加延迟与 MTU 损耗。');
    }

    return ChainValidationResult(
      valid: errors.isEmpty,
      errors: List.unmodifiable(errors),
      warnings: List.unmodifiable(warnings),
      hopOrder: List.unmodifiable(hops),
      cyclePath: cycle == null ? null : List.unmodifiable(cycle),
    );
  }

  /// Applies a validated [ChainRouteSpec] to [yamlContent] by updating only the
  /// relevant nodes' `dialer-proxy` attributes and serializing clean multi-line YAML.
  static String applyChainToYaml({
    required String yamlContent,
    required ChainRouteSpec spec,
    CoreKind targetCore = CoreKind.mihomo,
  }) {
    final normalized = PackagedCore.quoteShortIds(yamlContent);
    final loaded = loadYaml(normalized);
    if (loaded is! YamlMap) {
      throw const FormatException('当前配置不是有效的 YAML 对象。');
    }
    final plain = (YamlSafeSerializer.toPlainObject(loaded) as Map)
        .cast<String, Object?>();
    final nodes = parseProxies(normalized);
    final groups = <String>{};
    if (plain['proxy-groups'] is List) {
      for (final g in plain['proxy-groups'] as List) {
        if (g is Map && g['name'] != null) {
          groups.add(g['name'].toString().trim());
        }
      }
    }

    final validation = validateChain(
      spec: spec,
      availableNodes: nodes,
      targetCore: targetCore,
      availableGroupNames: groups,
    );
    if (!validation.valid) {
      throw FormatException(validation.errors.first);
    }

    final edges = spec.toDialerEdges();
    final rawProxies = plain['proxies'];
    if (rawProxies is! List) {
      throw const FormatException('当前配置缺少 proxies 列表。');
    }
    final updatedProxies = <Object?>[];
    for (final entry in rawProxies) {
      if (entry is! Map) {
        updatedProxies.add(entry);
        continue;
      }
      final map = Map<String, Object?>.from(entry.cast<String, Object?>());
      final name = map['name']?.toString().trim() ?? '';
      if (edges.containsKey(name)) {
        map['dialer-proxy'] = edges[name];
      }
      updatedProxies.add(map);
    }
    plain['proxies'] = updatedProxies;
    return YamlSafeSerializer.encode(plain);
  }

  /// Removes `dialer-proxy` from [nodeName] without altering other nodes or rules.
  static String clearChainOnNode({
    required String yamlContent,
    required String nodeName,
  }) {
    final normalized = PackagedCore.quoteShortIds(yamlContent);
    final loaded = loadYaml(normalized);
    if (loaded is! YamlMap) {
      throw const FormatException('当前配置不是有效的 YAML 对象。');
    }
    final plain = (YamlSafeSerializer.toPlainObject(loaded) as Map)
        .cast<String, Object?>();
    final rawProxies = plain['proxies'];
    if (rawProxies is! List) return yamlContent;
    final target = nodeName.trim();
    plain['proxies'] = [
      for (final entry in rawProxies)
        if (entry is Map && entry['name']?.toString().trim() == target)
          (Map<String, Object?>.from(entry.cast<String, Object?>())
            ..remove('dialer-proxy'))
        else
          entry,
    ];
    return YamlSafeSerializer.encode(plain);
  }
}
