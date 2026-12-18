import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

enum SubSourceRole {
  primary('主订阅'),
  backup('备订阅'),
  supplement('补充订阅');

  final String label;
  const SubSourceRole(this.label);

  static SubSourceRole fromId(String? id) => SubSourceRole.values.firstWhere(
        (e) => e.name == id,
        orElse: () => SubSourceRole.supplement,
      );
}

class AggregatedSubSource {
  final String id;
  final String name;
  final SubSourceRole role;
  final String uriOrPath;
  final String prefix;
  final bool enabled;
  final int priority;
  final DateTime? lastSuccessAt;
  final String? lastError;
  final int lastNodeCount;

  const AggregatedSubSource({
    required this.id,
    required this.name,
    required this.role,
    required this.uriOrPath,
    this.prefix = '',
    this.enabled = true,
    this.priority = 10,
    this.lastSuccessAt,
    this.lastError,
    this.lastNodeCount = 0,
  });

  AggregatedSubSource copyWith({
    String? name,
    SubSourceRole? role,
    String? uriOrPath,
    String? prefix,
    bool? enabled,
    int? priority,
    DateTime? lastSuccessAt,
    String? lastError,
    bool clearError = false,
    int? lastNodeCount,
  }) {
    return AggregatedSubSource(
      id: id,
      name: name ?? this.name,
      role: role ?? this.role,
      uriOrPath: uriOrPath ?? this.uriOrPath,
      prefix: prefix ?? this.prefix,
      enabled: enabled ?? this.enabled,
      priority: priority ?? this.priority,
      lastSuccessAt: lastSuccessAt ?? this.lastSuccessAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
      lastNodeCount: lastNodeCount ?? this.lastNodeCount,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'role': role.name,
        'uriOrPath': uriOrPath,
        'prefix': prefix,
        'enabled': enabled,
        'priority': priority,
        if (lastSuccessAt != null)
          'lastSuccessAt': lastSuccessAt!.toUtc().toIso8601String(),
        if (lastError != null) 'lastError': lastError,
        'lastNodeCount': lastNodeCount,
      };

  static AggregatedSubSource fromJson(Map<String, dynamic> map) =>
      AggregatedSubSource(
        id: map['id']?.toString() ?? '',
        name: map['name']?.toString() ?? '',
        role: SubSourceRole.fromId(map['role']?.toString()),
        uriOrPath: map['uriOrPath']?.toString() ?? '',
        prefix: map['prefix']?.toString() ?? '',
        enabled: map['enabled'] != false,
        priority: (map['priority'] as num?)?.toInt() ?? 10,
        lastSuccessAt: map['lastSuccessAt'] is String
            ? DateTime.tryParse(map['lastSuccessAt'] as String)
            : null,
        lastError: map['lastError']?.toString(),
        lastNodeCount: (map['lastNodeCount'] as num?)?.toInt() ?? 0,
      );
}

class SubAggregateResult {
  final bool success;
  final String? mergedYaml;
  final bool usedFallback;
  final List<String> activeSourceNames;
  final Map<String, String> failedSources;
  final int totalNodes;
  final int preservedRejectRules;
  final List<String> warnings;
  final List<String> errors;
  final List<AggregatedSubSource> updatedSources;

  const SubAggregateResult({
    required this.success,
    this.mergedYaml,
    this.usedFallback = false,
    this.activeSourceNames = const [],
    this.failedSources = const {},
    this.totalNodes = 0,
    this.preservedRejectRules = 0,
    this.warnings = const [],
    this.errors = const [],
    this.updatedSources = const [],
  });
}

typedef SubHttpFetcher = Future<String> Function(String uri);

/// Multi-subscription aggregation & primary/backup failover engine.
///
/// Guarantees:
/// - Primary sources run first; if all primary sources fail or produce 0 valid
///   nodes, automatically fails over to backup sources (`usedFallback = true`).
/// - Deduplicates colliding node names using per-source prefixes.
/// - Preserves all `REJECT` / `REJECT-DROP` security rules from active sources.
/// - Never emits `\/` escapes (uses `YamlSafeSerializer`).
class SubAggregatorEngine {
  static Future<String> _defaultHttpFetch(String uri) async {
    final parsed = Uri.tryParse(uri);
    if (parsed == null || (parsed.scheme != 'http' && parsed.scheme != 'https')) {
      throw FormatException('无效订阅地址：$uri');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(parsed);
      req.headers.set(HttpHeaders.userAgentHeader, 'VynBox/1.1.0');
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      return await res.transform(const Utf8Decoder(allowMalformed: true)).join();
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, Object?>> _loadSourceDoc(
    AggregatedSubSource source,
    SubHttpFetcher fetcher,
  ) async {
    final target = source.uriOrPath.trim();
    if (target.isEmpty) {
      throw const FormatException('订阅源路径或链接为空');
    }
    final raw = (target.startsWith('http://') || target.startsWith('https://'))
        ? await fetcher(target)
        : await File(target).readAsString();
    final converted = SubscriptionConverter.normalizeToClashYaml(raw);
    final yamlText = converted.converted ? converted.outputContent : raw;
    final loaded = loadYaml(PackagedCore.quoteShortIds(yamlText));
    if (loaded is! YamlMap) {
      throw const FormatException('订阅内容无法解析为有效的 YAML 配置');
    }
    final plain = (YamlSafeSerializer.toPlainObject(loaded) as Map)
        .cast<String, Object?>();
    final proxies = plain['proxies'];
    if (proxies is! List || proxies.isEmpty) {
      throw const FormatException('订阅不包含有效代理节点');
    }
    return plain;
  }

  static Future<SubAggregateResult> aggregateAndFailover(
    List<AggregatedSubSource> sources, {
    SubHttpFetcher? httpFetcher,
  }) async {
    final fetcher = httpFetcher ?? _defaultHttpFetch;
    final enabled = sources.where((s) => s.enabled).toList();
    if (enabled.isEmpty) {
      return SubAggregateResult(
        success: false,
        errors: const ['未启用任何订阅源。'],
        updatedSources: sources,
      );
    }

    int byPriority(AggregatedSubSource a, AggregatedSubSource b) =>
        a.priority.compareTo(b.priority);

    final primaries =
        enabled.where((s) => s.role == SubSourceRole.primary).toList()
          ..sort(byPriority);
    final backups =
        enabled.where((s) => s.role == SubSourceRole.backup).toList()
          ..sort(byPriority);
    final supplements =
        enabled.where((s) => s.role == SubSourceRole.supplement).toList()
          ..sort(byPriority);

    final failed = <String, String>{};
    final warnings = <String>[];
    final updatedById = <String, AggregatedSubSource>{
      for (final s in sources) s.id: s,
    };

    final activeDocs = <(AggregatedSubSource, Map<String, Object?>)>[];
    var primarySucceeded = false;
    var usedFallback = false;

    Future<bool> tryLoad(AggregatedSubSource src) async {
      try {
        final doc = await _loadSourceDoc(src, fetcher);
        final count = (doc['proxies'] as List).length;
        activeDocs.add((src, doc));
        updatedById[src.id] = src.copyWith(
          lastSuccessAt: DateTime.now().toUtc(),
          clearError: true,
          lastNodeCount: count,
        );
        return true;
      } catch (e) {
        final msg = e.toString().replaceAll(RegExp(r'https?://\S+'), '<url>');
        failed[src.name] = msg;
        updatedById[src.id] = src.copyWith(lastError: msg);
        return false;
      }
    }

    for (final src in primaries) {
      if (await tryLoad(src)) {
        primarySucceeded = true;
      }
    }

    if (primaries.isNotEmpty && !primarySucceeded && backups.isNotEmpty) {
      warnings.add('主订阅不可用，已自动触发主备故障切换至备订阅。');
      for (final src in backups) {
        if (await tryLoad(src)) {
          usedFallback = true;
          break;
        }
      }
    } else if (primaries.isEmpty && backups.isNotEmpty) {
      for (final src in backups) {
        if (await tryLoad(src)) break;
      }
    }

    for (final src in supplements) {
      await tryLoad(src);
    }

    if (activeDocs.isEmpty) {
      return SubAggregateResult(
        success: false,
        failedSources: Map.unmodifiable(failed),
        warnings: List.unmodifiable(warnings),
        errors: const ['主订阅与备订阅均不可用，聚合已中止，原运行配置保持不变。'],
        updatedSources: [for (final s in sources) updatedById[s.id]!],
      );
    }

    // Merge proxies with deterministic deduplication and prefix disambiguation.
    final mergedProxies = <Map<String, Object?>>[];
    final usedNames = <String>{};
    final perSourceNodes = <String, List<String>>{};

    for (final (src, doc) in activeDocs) {
      final prefix = src.prefix.trim();
      final srcNames = <String>[];
      final rawList = doc['proxies'] as List;
      for (final item in rawList) {
        if (item is! Map) continue;
        final node = Map<String, Object?>.from(item.cast<String, Object?>());
        final baseName = node['name']?.toString().trim() ?? '';
        if (baseName.isEmpty) continue;
        var candidate = prefix.isNotEmpty ? '[$prefix] $baseName' : baseName;
        if (usedNames.contains(candidate)) {
          var suffix = 2;
          while (usedNames.contains('$candidate #$suffix')) {
            suffix++;
          }
          candidate = '$candidate #$suffix';
        }
        usedNames.add(candidate);
        node['name'] = candidate;
        mergedProxies.add(node);
        srcNames.add(candidate);
      }
      if (srcNames.isNotEmpty) {
        perSourceNodes[src.name] = srcNames;
      }
    }

    if (mergedProxies.isEmpty) {
      return SubAggregateResult(
        success: false,
        failedSources: Map.unmodifiable(failed),
        errors: const ['聚合后无有效节点。'],
        updatedSources: [for (final s in sources) updatedById[s.id]!],
      );
    }

    final allNodeNames = mergedProxies.map((m) => m['name'].toString()).toList();
    final primaryDoc = activeDocs.first.$2;

    // Preserve all non-terminal REJECT rules (including parameterized ones like
    // `IP-CIDR,1.2.3.4/32,REJECT,no-resolve`) from all active docs, plus primary
    // routing rules, and append MATCH/FINAL strictly at the very end.
    final mergedRules = <String>[];
    final seenRules = <String>{};
    var rejectCount = 0;

    bool isTerminalRule(String rule) {
      final upper = rule.trim().toUpperCase();
      return upper.startsWith('MATCH,') || upper.startsWith('FINAL,');
    }

    bool isRejectAction(String action) {
      final upper = action.trim().toUpperCase();
      return upper == 'REJECT' || upper == 'REJECT-DROP';
    }

    bool isRejectRule(String rule) {
      final parts = rule.trim().split(',');
      if (isTerminalRule(rule)) {
        return parts.length >= 2 && isRejectAction(parts[1]);
      }
      return parts.length >= 3 && isRejectAction(parts[2]);
    }

    void addRule(String rule) {
      final r = rule.trim();
      if (r.isEmpty || seenRules.contains(r)) return;
      seenRules.add(r);
      mergedRules.add(r);
      if (isRejectRule(r)) {
        rejectCount++;
      }
    }

    for (final (_, doc) in activeDocs) {
      if (doc['rules'] is List) {
        for (final r in doc['rules'] as List) {
          if (r is! String) continue;
          final trimmed = r.trim();
          if (isTerminalRule(trimmed)) continue;
          if (isRejectRule(trimmed)) {
            addRule(trimmed);
          }
        }
      }
    }

    if (primaryDoc['rules'] is List) {
      for (final r in primaryDoc['rules'] as List) {
        if (r is! String) continue;
        final trimmed = r.trim();
        if (isTerminalRule(trimmed)) continue;
        final parts = trimmed.split(',');
        if (parts.length >= 3) {
          final target = parts[2].trim();
          if (target.toUpperCase() == 'DIRECT' || isRejectAction(target)) {
            addRule(trimmed);
          } else {
            // Re-point group references to unified Proxy group safely.
            parts[2] = 'Proxy';
            addRule(parts.join(','));
          }
        }
      }
    }

    // Preserve MATCH,REJECT / MATCH,REJECT-DROP if primary used default-deny;
    // otherwise append MATCH,Proxy strictly as the final rule.
    String terminalRule = 'MATCH,Proxy';
    if (primaryDoc['rules'] is List) {
      for (final r in primaryDoc['rules'] as List) {
        if (r is String) {
          final trimmed = r.trim();
          if (isTerminalRule(trimmed)) {
            final parts = trimmed.split(',');
            if (parts.length >= 2) {
              final act = parts[1].trim().toUpperCase();
              if (act == 'REJECT' || act == 'REJECT-DROP') {
                terminalRule = 'MATCH,$act';
              }
            }
          }
        }
      }
    }
    addRule(terminalRule);

    final groups = <Map<String, Object?>>[
      {
        'name': 'Proxy',
        'type': 'select',
        'proxies': [
          'Auto-Best',
          for (final srcName in perSourceNodes.keys) 'Sub · $srcName',
          ...allNodeNames,
          'DIRECT',
        ],
      },
      {
        'name': 'Auto-Best',
        'type': 'url-test',
        'url': 'https://www.gstatic.com/generate_204',
        'interval': 300,
        'proxies': allNodeNames,
      },
      for (final entry in perSourceNodes.entries)
        {
          'name': 'Sub · ${entry.key}',
          'type': 'select',
          'proxies': entry.value,
        },
    ];

    final mergedDoc = <String, Object?>{
      'mixed-port': primaryDoc['mixed-port'] ?? 7890,
      'allow-lan': false,
      'mode': 'rule',
      'log-level': 'info',
      if (primaryDoc['dns'] is Map) 'dns': primaryDoc['dns'],
      'proxies': mergedProxies,
      'proxy-groups': groups,
      'rules': mergedRules,
    };

    return SubAggregateResult(
      success: true,
      mergedYaml: YamlSafeSerializer.encode(mergedDoc),
      usedFallback: usedFallback,
      activeSourceNames: [for (final (s, _) in activeDocs) s.name],
      failedSources: Map.unmodifiable(failed),
      totalNodes: mergedProxies.length,
      preservedRejectRules: rejectCount,
      warnings: List.unmodifiable(warnings),
      updatedSources: [for (final s in sources) updatedById[s.id]!],
    );
  }
}

/// Atomic local store for multi-subscription sources.
class SubAggregatorStore {
  final String storageDir;

  const SubAggregatorStore(this.storageDir);

  File get _file => File(p.join(storageDir, 'sub_aggregator_sources.json'));

  List<AggregatedSubSource> loadSync() {
    if (!_file.existsSync()) return const [];
    try {
      final decoded = jsonDecode(_file.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => AggregatedSubSource.fromJson(m.cast<String, dynamic>()))
          .where((s) => s.id.isNotEmpty && s.name.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<AggregatedSubSource>> load() async => loadSync();

  Future<void> save(List<AggregatedSubSource> sources) async {
    await Directory(storageDir).create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert(sources.map((s) => s.toJson()).toList()),
      flush: true,
    );
    await tmp.rename(_file.path);
  }
}
