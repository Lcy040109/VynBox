import 'dart:io';

import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'concord_adapter.dart';
import 'core_manager.dart';
import 'core_registry.dart';
import 'core_types.dart';
import 'external_core_runner.dart';
import 'yaml_serializer.dart';

/// Result of validating a Clash YAML profile containing `type: smart` proxy
/// groups without modifying or downgrading the user's original configuration.
class SmartProfileValidationResult {
  final bool valid;
  final List<String> detectedSmartGroups;
  final List<CoreKind> compatibleCores;
  final String notice;
  final String? error;

  const SmartProfileValidationResult({
    required this.valid,
    this.detectedSmartGroups = const [],
    this.compatibleCores = const [],
    this.notice = '',
    this.error,
  });
}

/// Cross-platform common-layer inspector & validator for profiles that contain
/// `type: smart` proxy groups when ordinary Mihomo rejects them with
/// `unsupported type: smart`.
///
/// Guarantees (shared identically across Windows, Android, macOS, Linux):
/// - Never converts `type: smart` into `select` / `url-test` / `fallback`.
/// - Never deletes user proxies, proxy-groups, or routing rules.
/// - Never mutates the user's original YAML file on disk.
/// - Validates structurally against both Mihomo Smart & Concord, and on desktop
///   also runs native pre-flight checks (`-t -f` / `-t -c`) when installed.
class SmartProfileValidator {
  /// Minimal neutral YAML loaded ONLY into Android's `libmeta.so` TUN relay
  /// shell when `PackagedBackend` (Concord / Mihomo Smart) owns the real Smart
  /// user profile. Never written to the user's profile path.
  static const String androidTunShellYaml = '''
mixed-port: 0
allow-lan: false
mode: rule
log-level: warning
proxies: []
proxy-groups:
  - name: GLOBAL
    type: select
    proxies:
      - DIRECT
rules:
  - MATCH,DIRECT
''';

  static bool isSmartGroupRejection(String message) {
    final lower = message.toLowerCase();
    return lower.contains('unsupported type: smart') ||
        (lower.contains('proxy group') && lower.contains('smart'));
  }

  /// Structurally inspects [rawYaml] without modifying it and returns all
  /// `type: smart` proxy-group names found.
  static List<String> detectSmartGroupNames(String rawYaml) {
    final trimmed = rawYaml.trim();
    if (trimmed.isEmpty) return const [];
    try {
      final parsed = loadYaml(ConcordAdapter.normalizeYamlForParse(trimmed));
      if (parsed is! YamlMap) return const [];
      final groups = parsed['proxy-groups'];
      if (groups is! YamlList) return const [];
      final names = <String>[];
      for (final g in groups) {
        if (g is! YamlMap) continue;
        final type = g['type']?.toString().trim().toLowerCase() ?? '';
        if (type == 'smart') {
          final name = g['name']?.toString().trim() ?? '';
          if (name.isNotEmpty) names.add(name);
        }
      }
      return List.unmodifiable(names);
    } catch (_) {
      return const [];
    }
  }

  static bool hasSmartGroups(String rawYaml) =>
      detectSmartGroupNames(rawYaml).isNotEmpty;

  /// Compiles a Clash/Go-style regex (supporting inline `(?i)`, `(?m)`, `(?s)`,
  /// `(?U)` prefixes) into a Dart [RegExp]. Returns null if empty or invalid.
  static RegExp? compileClashRegex(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    var pattern = raw.trim();
    var caseSensitive = true;
    var multiLine = false;
    var dotAll = false;
    final prefixMatch = RegExp(r'^\(\?([imsU-]+)\)').firstMatch(pattern);
    if (prefixMatch != null) {
      final flags = prefixMatch.group(1) ?? '';
      final neg = flags.indexOf('-');
      final pos = neg >= 0 ? flags.substring(0, neg) : flags;
      if (pos.contains('i')) caseSensitive = false;
      if (pos.contains('m')) multiLine = true;
      if (pos.contains('s')) dotAll = true;
      pattern = pattern.substring(prefixMatch.end);
    }
    try {
      return RegExp(
        pattern,
        caseSensitive: caseSensitive,
        multiLine: multiLine,
        dotAll: dotAll,
      );
    } catch (_) {
      return null;
    }
  }

  /// Extracts UI-renderable [Group] list directly from unmodified Clash/Smart
  /// YAML, accurately evaluating `proxies`, `include-all`, `include-all-proxies`,
  /// `include-all-providers`, `use`, `filter`, `exclude-filter`, `exclude-type`,
  /// and optional cached [providerNodesByName] (with provider `override` /
  /// `filter` / `exclude-filter`). Never fabricates mock nodes.
  static List<Group> extractGroupsFromYaml(
    String rawYaml, {
    Map<String, String> selectedMap = const {},
    Map<String, List<Proxy>> providerNodesByName = const {},
  }) {
    final trimmed = rawYaml.trim();
    if (trimmed.isEmpty) return const [];
    try {
      final parsed = loadYaml(ConcordAdapter.normalizeYamlForParse(trimmed));
      if (parsed is! YamlMap) return const [];
      final plain = YamlSafeSerializer.toPlainObject(parsed);
      if (plain is! Map) return const [];

      final proxyTypes = <String, String>{
        'DIRECT': 'Direct',
        'REJECT': 'Reject',
        'REJECT-DROP': 'RejectDrop',
        'PASS': 'Pass',
        'COMPATIBLE': 'Compatible',
      };
      final proxyNames = <String>[];
      final rawProxies = plain['proxies'];
      if (rawProxies is List) {
        for (final item in rawProxies) {
          if (item is! Map) continue;
          final name = item['name']?.toString().trim() ?? '';
          final type = item['type']?.toString().trim() ?? '';
          if (name.isNotEmpty) {
            proxyTypes[name] = type.isNotEmpty ? type : 'Proxy';
            proxyNames.add(name);
          }
        }
      }

      // Collect optional provider-supplied nodes (with provider-level override/filter).
      final resolvedProviderNodes = <String, List<Proxy>>{};
      final allProviderNodes = <Proxy>[];
      final rawProviders = plain['proxy-providers'];
      if (rawProviders is Map && providerNodesByName.isNotEmpty) {
        for (final entry in rawProviders.entries) {
          final provName = entry.key.toString().trim();
          final rawNodes = providerNodesByName[provName];
          if (rawNodes == null || rawNodes.isEmpty) continue;
          final cfg = entry.value is Map ? entry.value as Map : const {};
          final pFilter = compileClashRegex(cfg['filter']?.toString());
          final pExclude = compileClashRegex(cfg['exclude-filter']?.toString());
          final overrideMap = cfg['override'] is Map ? cfg['override'] as Map : const {};
          final addPrefix = overrideMap['additional-prefix']?.toString() ?? '';
          final addSuffix = overrideMap['additional-suffix']?.toString() ?? '';
          final list = <Proxy>[];
          for (final n in rawNodes) {
            if (pFilter != null && !pFilter.hasMatch(n.name)) continue;
            if (pExclude != null && pExclude.hasMatch(n.name)) continue;
            final finalName = '$addPrefix${n.name}$addSuffix';
            final pNode = Proxy(name: finalName, type: n.type);
            proxyTypes[finalName] = n.type;
            list.add(pNode);
            allProviderNodes.add(pNode);
          }
          resolvedProviderNodes[provName] = list;
        }
      }

      final rawGroups = plain['proxy-groups'];
      final hasUserGroups = rawGroups is List && rawGroups.isNotEmpty;
      if (hasUserGroups) {
        for (final g in rawGroups) {
          if (g is! Map) continue;
          final name = g['name']?.toString().trim() ?? '';
          final type = g['type']?.toString().trim() ?? '';
          if (name.isNotEmpty) {
            proxyTypes[name] = _canonicalGroupTypeName(type);
          }
        }
      }

      final result = <Group>[];
      final userGroupNames = <String>[];
      if (hasUserGroups) {
        for (final g in rawGroups) {
          if (g is! Map) continue;
          final name = g['name']?.toString().trim() ?? '';
          if (name.isEmpty) continue;
          userGroupNames.add(name);
          final rawType = g['type']?.toString().trim() ?? '';
          final groupType = _parseGroupType(rawType);
          final rawMembers = g['proxies'];
          final members = <Proxy>[];
          final seen = <String>{};
          if (rawMembers is List) {
            for (final m in rawMembers) {
              final memberName = m?.toString().trim() ?? '';
              if (memberName.isEmpty || !seen.add(memberName)) continue;
              members.add(
                Proxy(
                  name: memberName,
                  type: proxyTypes[memberName] ?? 'Proxy',
                ),
              );
            }
          }

          // Evaluate dynamic group membership: include-all, include-all-proxies,
          // include-all-providers, use, filter, exclude-filter, exclude-type.
          final includeAll = g['include-all'] == true;
          final includeAllProxies = includeAll || g['include-all-proxies'] == true;
          final includeAllProviders = includeAll || g['include-all-providers'] == true;
          final rawUse = g['use'];
          final useList = rawUse is List
              ? rawUse.map((e) => e?.toString().trim() ?? '').where((e) => e.isNotEmpty).toList()
              : const <String>[];
          final filterRe = compileClashRegex(g['filter']?.toString());
          final excludeRe = compileClashRegex(g['exclude-filter']?.toString());
          final excludeTypes = (g['exclude-type']?.toString() ?? '')
              .split('|')
              .map((e) => e.trim().toLowerCase())
              .where((e) => e.isNotEmpty)
              .toSet();

          bool acceptsDynamic(String nodeName, String nodeType) {
            if (excludeTypes.contains(nodeType.toLowerCase())) return false;
            if (filterRe != null && !filterRe.hasMatch(nodeName)) return false;
            if (excludeRe != null && excludeRe.hasMatch(nodeName)) return false;
            return true;
          }

          if (includeAllProxies) {
            for (final pName in proxyNames) {
              final pType = proxyTypes[pName] ?? 'Proxy';
              if (!acceptsDynamic(pName, pType)) continue;
              if (seen.add(pName)) {
                members.add(Proxy(name: pName, type: pType));
              }
            }
          }
          if (includeAllProviders) {
            for (final pNode in allProviderNodes) {
              if (!acceptsDynamic(pNode.name, pNode.type)) continue;
              if (seen.add(pNode.name)) {
                members.add(pNode);
              }
            }
          } else if (useList.isNotEmpty) {
            for (final provName in useList) {
              final pNodes = resolvedProviderNodes[provName] ?? const <Proxy>[];
              for (final pNode in pNodes) {
                if (!acceptsDynamic(pNode.name, pNode.type)) continue;
                if (seen.add(pNode.name)) {
                  members.add(pNode);
                }
              }
            }
          }

          final persisted = selectedMap[name];
          final effectiveNow =
              (persisted != null && members.any((p) => p.name == persisted))
                  ? persisted
                  : (members.isNotEmpty ? members.first.name : null);
          result.add(
            Group(
              type: groupType,
              name: name,
              all: members,
              now: effectiveNow,
              hidden: name == 'GLOBAL' ? false : g['hidden'] == true,
              testUrl: g['url']?.toString() ?? '',
              icon: g['icon']?.toString() ?? '',
            ),
          );
        }
      } else if (proxyNames.isNotEmpty) {
        final nodeMembers = [
          for (final n in proxyNames) Proxy(name: n, type: proxyTypes[n] ?? 'Proxy'),
        ];
        final persisted = selectedMap['PROXY'] ?? selectedMap['GLOBAL'];
        final effectiveNow =
            (persisted != null && nodeMembers.any((p) => p.name == persisted))
                ? persisted
                : nodeMembers.first.name;
        result.add(
          Group(
            type: GroupType.Selector,
            name: 'PROXY',
            all: nodeMembers,
            now: effectiveNow,
          ),
        );
      }

      final hasGlobal = result.any((g) => g.name == 'GLOBAL');
      if (!hasGlobal && (proxyNames.isNotEmpty || userGroupNames.isNotEmpty)) {
        final globalMembers = <Proxy>[
          for (final n in userGroupNames)
            Proxy(name: n, type: proxyTypes[n] ?? 'Selector'),
          for (final n in proxyNames)
            Proxy(name: n, type: proxyTypes[n] ?? 'Proxy'),
          for (final n in allProviderNodes) n,
          const Proxy(name: 'DIRECT', type: 'Direct'),
          const Proxy(name: 'REJECT', type: 'Reject'),
        ];
        final persisted = selectedMap['GLOBAL'];
        final effectiveNow =
            (persisted != null && globalMembers.any((p) => p.name == persisted))
                ? persisted
                : (globalMembers.isNotEmpty ? globalMembers.first.name : null);
        result.add(
          Group(
            type: GroupType.Selector,
            name: 'GLOBAL',
            all: globalMembers,
            now: effectiveNow,
            hidden: false,
          ),
        );
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  /// Extracts `proxy-providers` (`type: 'Proxy'`) and `rule-providers`
  /// (`type: 'Rule'`) metadata directly from the unmodified profile YAML so the
  /// Providers view displays all configured providers even while a core is idle
  /// or when ordinary Mihomo did not load the profile.
  static List<ExternalProvider> extractProvidersFromYaml(String rawYaml) {
    final trimmed = rawYaml.trim();
    if (trimmed.isEmpty) return const [];
    try {
      final parsed = loadYaml(ConcordAdapter.normalizeYamlForParse(trimmed));
      if (parsed is! YamlMap) return const [];
      final plain = YamlSafeSerializer.toPlainObject(parsed);
      if (plain is! Map) return const [];
      final providers = <ExternalProvider>[];
      final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

      void addSection(Object? section, String type) {
        if (section is! Map) return;
        for (final entry in section.entries) {
          final name = entry.key.toString().trim();
          if (name.isEmpty || entry.value is! Map) continue;
          final cfg = entry.value as Map;
          final rawType = cfg['type']?.toString().trim().toLowerCase() ?? 'http';
          final vehicleType = switch (rawType) {
            'http' => 'HTTP',
            'file' => 'File',
            'inline' => 'Inline',
            _ => rawType.toUpperCase(),
          };
          final rawInterval = cfg['interval'];
          final interval = rawInterval is int
              ? rawInterval
              : int.tryParse('$rawInterval') ?? 0;
          providers.add(
            ExternalProvider(
              name: name,
              type: type,
              path: cfg['path']?.toString(),
              count: 0,
              interval: interval,
              vehicleType: vehicleType,
              updateAt: epoch,
            ),
          );
        }
      }

      addSection(plain['proxy-providers'], 'Proxy');
      addSection(plain['rule-providers'], 'Rule');
      providers.sort((a, b) => a.name.compareTo(b.name));
      return providers;
    } catch (_) {
      return const [];
    }
  }

  /// Converts live Clash REST `/providers/proxies` + `/providers/rules`
  /// responses (Concord & Mihomo Smart) into VynBox [ExternalProvider]s.
  static List<ExternalProvider> providersFromClashRest({
    required Map<String, Map<String, Object?>> proxyProviders,
    required Map<String, Map<String, Object?>> ruleProviders,
  }) {
    final result = <ExternalProvider>[];
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    for (final entry in proxyProviders.entries) {
      final raw = entry.value;
      final vehicleType = (raw['vehicleType'] ?? raw['vehicle-type'] ?? '').toString().trim();
      if (vehicleType.toLowerCase() == 'compatible' || entry.key == 'default') {
        continue;
      }
      final proxies = raw['proxies'] is List ? (raw['proxies'] as List).length : 0;
      final updatedAt = DateTime.tryParse(
            (raw['updatedAt'] ?? raw['update-at'] ?? '').toString(),
          ) ??
          epoch;
      SubscriptionInfo? subInfo;
      final rawSub = raw['subscriptionInfo'] ?? raw['subscription-info'];
      if (rawSub is Map) {
        subInfo = _parseSubInfoMap(rawSub);
      }
      result.add(
        ExternalProvider(
          name: (raw['name']?.toString().trim().isNotEmpty == true)
              ? raw['name'].toString().trim()
              : entry.key,
          type: 'Proxy',
          path: raw['path']?.toString(),
          count: proxies,
          subscriptionInfo: subInfo,
          vehicleType: vehicleType.isNotEmpty ? vehicleType : 'HTTP',
          updateAt: updatedAt,
        ),
      );
    }

    for (final entry in ruleProviders.entries) {
      final raw = entry.value;
      final vehicleType = (raw['vehicleType'] ?? raw['vehicle-type'] ?? '').toString().trim();
      final count = (raw['ruleCount'] as num?)?.toInt() ??
          (raw['count'] as num?)?.toInt() ??
          0;
      final updatedAt = DateTime.tryParse(
            (raw['updatedAt'] ?? raw['update-at'] ?? '').toString(),
          ) ??
          epoch;
      result.add(
        ExternalProvider(
          name: (raw['name']?.toString().trim().isNotEmpty == true)
              ? raw['name'].toString().trim()
              : entry.key,
          type: 'Rule',
          path: raw['path']?.toString(),
          count: count,
          vehicleType: vehicleType.isNotEmpty ? vehicleType : 'HTTP',
          updateAt: updatedAt,
        ),
      );
    }

    result.sort((a, b) => a.name.compareTo(b.name));
    return result;
  }

  /// Converts live Android Concord JSON-RPC `provider.list` payload into
  /// VynBox [ExternalProvider]s.
  static List<ExternalProvider> providersFromConcordRpc(Map<String, dynamic> rpc) {
    final rawList = rpc['providers'];
    if (rawList is! List || rawList.isEmpty) return const [];
    final result = <ExternalProvider>[];
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    for (final item in rawList) {
      if (item is! Map) continue;
      final name = item['name']?.toString().trim() ?? '';
      if (name.isEmpty || name == 'default') continue;
      final vehicleType =
          (item['vehicleType'] ?? item['vehicle_type'] ?? 'HTTP').toString().trim();
      if (vehicleType.toLowerCase() == 'compatible') continue;
      final rawKind = item['type']?.toString().trim().toLowerCase() ?? 'proxy';
      final type = rawKind == 'rule' ? 'Rule' : 'Proxy';
      final count = (item['count'] as num?)?.toInt() ?? 0;
      final updatedMs = (item['updatedAt'] ?? item['updated_at']) as num?;
      final updatedAt = updatedMs != null && updatedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(updatedMs.toInt(), isUtc: true)
          : epoch;
      final rawSub = item['subscriptionInfo'] ?? item['subscription_info'];
      final subInfo = rawSub is Map ? _parseSubInfoMap(rawSub) : null;
      result.add(
        ExternalProvider(
          name: name,
          type: type,
          path: item['path']?.toString(),
          count: count,
          subscriptionInfo: subInfo,
          vehicleType: vehicleType.isNotEmpty ? vehicleType : 'HTTP',
          updateAt: updatedAt,
        ),
      );
    }
    result.sort((a, b) => a.name.compareTo(b.name));
    return result;
  }

  static SubscriptionInfo? _parseSubInfoMap(Map<Object?, Object?> raw) {
    int readInt(String a, String b) {
      final v = raw[a] ?? raw[b];
      if (v is num) return v.toInt();
      return int.tryParse('$v') ?? 0;
    }

    final upload = readInt('Upload', 'upload');
    final download = readInt('Download', 'download');
    final total = readInt('Total', 'total');
    final expire = readInt('Expire', 'expire');
    if (upload == 0 && download == 0 && total == 0 && expire == 0) return null;
    return SubscriptionInfo(
      upload: upload,
      download: download,
      total: total,
      expire: expire,
    );
  }

  /// Converts live Concord / Mihomo Smart Clash REST `/proxies` payload into
  /// VynBox [Group]s.
  ///
  /// Key invariants:
  /// - Never marks `GLOBAL` as hidden (Concord sets `hidden: true` on `GLOBAL`,
  ///   which would otherwise hide everything in Global mode!).
  /// - Orders groups deterministically using `GLOBAL.all` display order
  ///   (matching Mihomo's `buildGroups`).
  /// - For bare-node configs (only `GLOBAL` returned with real proxy nodes),
  ///   exposes a non-GLOBAL selector group referencing those exact real nodes so
  ///   Rule mode never shows an empty list.
  static List<Group> groupsFromConcordRest(
    Map<String, Map<String, Object?>> proxiesMap,
  ) {
    final groupByName = <String, Group>{};
    for (final entry in proxiesMap.entries) {
      final raw = entry.value;
      final rawAll = raw['all'];
      if (rawAll is! List || rawAll.isEmpty) continue;
      final name = entry.key;
      final rawType = raw['type']?.toString().trim() ?? '';
      final groupType = _parseGroupType(rawType);
      final members = <Proxy>[];
      for (final m in rawAll) {
        final memberName = m?.toString().trim() ?? '';
        if (memberName.isEmpty) continue;
        final memberType =
            proxiesMap[memberName]?['type']?.toString().trim() ?? 'Proxy';
        members.add(Proxy(name: memberName, type: memberType));
      }
      groupByName[name] = Group(
        type: groupType,
        name: name,
        all: members,
        now: raw['now']?.toString(),
        hidden: name == 'GLOBAL' ? false : raw['hidden'] == true,
        testUrl: (raw['testUrl'] ?? raw['test_url'])?.toString() ?? '',
        icon: raw['icon']?.toString() ?? '',
      );
    }

    if (groupByName.isEmpty) return const [];

    // Order user groups according to GLOBAL.all when available, then any
    // remaining groups, placing GLOBAL at the end (matching Mihomo ordering).
    final ordered = <Group>[];
    final seen = <String>{};
    final globalGroup = groupByName['GLOBAL'];
    if (globalGroup != null) {
      for (final member in globalGroup.all) {
        if (member.name == 'GLOBAL') continue;
        final g = groupByName[member.name];
        if (g != null && seen.add(g.name)) {
          ordered.add(g);
        }
      }
    }
    for (final entry in groupByName.entries) {
      if (entry.key == 'GLOBAL') continue;
      if (seen.add(entry.key)) {
        ordered.add(entry.value);
      }
    }

    // Bare-node config: only GLOBAL exists, containing real proxy nodes.
    if (ordered.isEmpty && globalGroup != null) {
      const builtIns = {'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'PASS-RULE', 'COMPATIBLE'};
      final realNodes = [
        for (final m in globalGroup.all)
          if (!builtIns.contains(m.name.toUpperCase())) m,
      ];
      if (realNodes.isNotEmpty) {
        final now = (globalGroup.now != null &&
                realNodes.any((n) => n.name == globalGroup.now))
            ? globalGroup.now
            : realNodes.first.name;
        ordered.add(
          Group(
            type: GroupType.Selector,
            name: 'PROXY',
            all: realNodes,
            now: now,
            hidden: false,
          ),
        );
      }
    }

    if (globalGroup != null) {
      ordered.add(globalGroup);
    }
    return ordered;
  }

  /// Converts Concord Android JSON-RPC `proxy.groups` payload
  /// (`{order: [...], groups: [...], nodes: [...]}`) into VynBox [Group]s.
  static List<Group> groupsFromConcordRpc(Map<String, dynamic> rpc) {
    final rawGroups = rpc['groups'];
    if (rawGroups is! List || rawGroups.isEmpty) return const [];

    final nodeTypes = <String, String>{
      'DIRECT': 'Direct',
      'REJECT': 'Reject',
      'REJECT-DROP': 'RejectDrop',
      'PASS': 'Pass',
      'PASS-RULE': 'PassRule',
      'COMPATIBLE': 'Compatible',
    };
    final rawNodes = rpc['nodes'];
    if (rawNodes is List) {
      for (final item in rawNodes) {
        if (item is! Map) continue;
        final name = item['name']?.toString().trim() ?? '';
        final type = item['type']?.toString().trim() ?? '';
        if (name.isNotEmpty) {
          nodeTypes[name] = type.isNotEmpty ? type : 'Proxy';
        }
      }
    }
    for (final item in rawGroups) {
      if (item is! Map) continue;
      final name = item['name']?.toString().trim() ?? '';
      final type = item['type']?.toString().trim() ?? '';
      if (name.isNotEmpty) {
        nodeTypes[name] = _canonicalGroupTypeName(type);
      }
    }

    final byName = <String, Group>{};
    for (final item in rawGroups) {
      if (item is! Map) continue;
      final name = item['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final rawAll = item['all'];
      final members = <Proxy>[];
      if (rawAll is List) {
        for (final m in rawAll) {
          final memberName = m?.toString().trim() ?? '';
          if (memberName.isEmpty) continue;
          members.add(
            Proxy(name: memberName, type: nodeTypes[memberName] ?? 'Proxy'),
          );
        }
      }
      if (members.isEmpty) continue;
      byName[name] = Group(
        type: _parseGroupType(item['type']?.toString().trim() ?? ''),
        name: name,
        all: members,
        now: item['now']?.toString(),
        hidden: name == 'GLOBAL' ? false : item['hidden'] == true,
        testUrl: (item['testUrl'] ?? item['test_url'])?.toString() ?? '',
        icon: item['icon']?.toString() ?? '',
      );
    }

    if (byName.isEmpty) return const [];

    final ordered = <Group>[];
    final seen = <String>{};
    final rawOrder = rpc['order'];
    if (rawOrder is List) {
      for (final o in rawOrder) {
        final name = o?.toString().trim() ?? '';
        if (name.isEmpty || name == 'GLOBAL') continue;
        final g = byName[name];
        if (g != null && seen.add(name)) ordered.add(g);
      }
    }
    for (final entry in byName.entries) {
      if (entry.key == 'GLOBAL') continue;
      if (seen.add(entry.key)) ordered.add(entry.value);
    }

    final globalGroup = byName['GLOBAL'];
    if (ordered.isEmpty && globalGroup != null) {
      const builtIns = {'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'PASS-RULE', 'COMPATIBLE'};
      final realNodes = [
        for (final m in globalGroup.all)
          if (!builtIns.contains(m.name.toUpperCase())) m,
      ];
      if (realNodes.isNotEmpty) {
        ordered.add(
          Group(
            type: GroupType.Selector,
            name: 'PROXY',
            all: realNodes,
            now: (globalGroup.now != null &&
                    realNodes.any((n) => n.name == globalGroup.now))
                ? globalGroup.now
                : realNodes.first.name,
            hidden: false,
          ),
        );
      }
    }
    if (globalGroup != null) {
      ordered.add(globalGroup);
    }
    return ordered;
  }

  static GroupType _parseGroupType(String rawType) {
    switch (rawType.toLowerCase()) {
      case 'smart':
        return GroupType.Smart;
      case 'url-test':
      case 'urltest':
        return GroupType.URLTest;
      case 'fallback':
        return GroupType.Fallback;
      case 'load-balance':
      case 'loadbalance':
        return GroupType.LoadBalance;
      case 'select':
      case 'selector':
      default:
        return GroupType.Selector;
    }
  }

  static String _canonicalGroupTypeName(String rawType) =>
      _parseGroupType(rawType).value;

  static Future<SmartProfileValidationResult> validateSmartYaml(
    String rawYaml, {
    CoreManager? coreManager,
  }) async {
    final trimmed = rawYaml.trim();
    if (trimmed.isEmpty) {
      return const SmartProfileValidationResult(
        valid: false,
        error: '配置内容为空。',
      );
    }

    final smartReport = CoreRegistry.adapterFor(CoreKind.mihomoSmart)
        .checkConfigCompatibility(trimmed, configMode: CoreConfigMode.unified);
    final concordReport = ConcordAdapter().checkConfigCompatibility(
      trimmed,
      configMode: CoreConfigMode.unified,
    );

    final smartGroups = <String>{
      ...smartReport.detectedSmartGroups,
      ...concordReport.detectedSmartGroups,
    }.toList();

    if (smartGroups.isEmpty) {
      return const SmartProfileValidationResult(
        valid: false,
        error: '配置中未检测到有效的 type: smart 策略组。',
      );
    }

    final compatibleCores = <CoreKind>[
      if (concordReport.compatible) CoreKind.concord,
      if (smartReport.compatible) CoreKind.mihomoSmart,
    ];

    if (compatibleCores.isEmpty) {
      final combinedErrors = <String>[
        ...smartReport.errors,
        ...concordReport.errors,
      ];
      return SmartProfileValidationResult(
        valid: false,
        detectedSmartGroups: smartGroups,
        error: combinedErrors.isNotEmpty
            ? combinedErrors.first
            : 'Smart 配置结构校验未通过，请检查 YAML 语法与策略组定义。',
      );
    }

    // On desktop, if Concord or Mihomo Smart binary is installed, also verify
    // with its native pre-flight command on an unmodified temporary file.
    final mgr = coreManager ?? CoreManager.maybeInstance;
    if (mgr != null && !mgr.isAndroid) {
      final runner = ExternalCoreRunner();
      CoreKind? binaryCheckKind;
      String? binaryPath;
      if (mgr.state.activeCore == CoreKind.mihomoSmart &&
          mgr.state.installed[CoreKind.mihomoSmart] != null) {
        binaryCheckKind = CoreKind.mihomoSmart;
        binaryPath = mgr.state.installed[CoreKind.mihomoSmart]!.filePath;
      } else if (mgr.state.activeCore == CoreKind.concord &&
          mgr.state.installed[CoreKind.concord] != null) {
        binaryCheckKind = CoreKind.concord;
        binaryPath = mgr.state.installed[CoreKind.concord]!.filePath;
      } else if (mgr.state.installed[CoreKind.concord] != null) {
        binaryCheckKind = CoreKind.concord;
        binaryPath = mgr.state.installed[CoreKind.concord]!.filePath;
      } else if (mgr.state.installed[CoreKind.mihomoSmart] != null) {
        binaryCheckKind = CoreKind.mihomoSmart;
        binaryPath = mgr.state.installed[CoreKind.mihomoSmart]!.filePath;
      }

      if (binaryCheckKind != null &&
          binaryPath != null &&
          await File(binaryPath).exists()) {
        final tempDir = await Directory.systemTemp.createTemp(
          'vynbox_smart_check_',
        );
        try {
          final tempYaml = File(p.join(tempDir.path, 'profile.yaml'));
          final contentToCheck = binaryCheckKind == CoreKind.concord
              ? (ConcordAdapter.prepareRuntimeYaml(trimmed).outputContent ??
                    trimmed)
              : trimmed;
          await tempYaml.writeAsString(contentToCheck, flush: true);
          final preflight = await runner.validateConfigWithBinary(
            kind: binaryCheckKind,
            binaryPath: binaryPath,
            configPath: tempYaml.path,
            workDir: tempDir.path,
          );
          if (!preflight.valid) {
            final detail = ExternalCoreRunner.extractDiagnosticSummary(
              preflight.output,
            );
            return SmartProfileValidationResult(
              valid: false,
              detectedSmartGroups: smartGroups,
              error:
                  '${binaryCheckKind.displayName} 配置预检未通过（exit ${preflight.exitCode}）'
                  '${detail.isNotEmpty ? '：$detail' : ''}',
            );
          }
        } finally {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {}
        }
      }
    }

    final coreLabels = compatibleCores.map((c) => c.displayName).join(' / ');
    return SmartProfileValidationResult(
      valid: true,
      detectedSmartGroups: List.unmodifiable(smartGroups),
      compatibleCores: List.unmodifiable(compatibleCores),
      notice:
          '检测到 Smart 策略组（${smartGroups.join('、')}），已完整保留原始配置。普通 Mihomo 不支持 type: smart，请使用 $coreLabels 运行。',
    );
  }
}
