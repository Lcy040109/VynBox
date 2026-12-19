import 'package:bett_box/cores/packaged_core.dart';
import 'package:yaml/yaml.dart';

/// Node summary extracted from a Clash/Mihomo YAML profile for diagnostics.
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

class ChainProxyEngine {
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
}
