import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:yaml/yaml.dart';

import 'core_types.dart';
import 'yaml_serializer.dart';

part 'profile_parser.dart';
part 'chain_translation.dart';
part 'node_translation.dart';

const List<String> _privateLanCidrs = [
  '10.0.0.0/8',
  '127.0.0.0/8',
  '169.254.0.0/16',
  '172.16.0.0/12',
  '192.168.0.0/16',
  '::1/128',
  'fc00::/7',
  'fe80::/10',
];

/// Unified intermediate representation of a single proxy outbound node.
@immutable
class UnifiedProxyNode {
  final String name;
  final String type;
  final String server;
  final int port;
  final Map<String, Object?> raw;

  const UnifiedProxyNode({
    required this.name,
    required this.type,
    required this.server,
    required this.port,
    this.raw = const {},
  });
}

/// Unified intermediate representation of a routing rule.
@immutable
class UnifiedRoutingRule {
  final String kind; // DOMAIN, DOMAIN-SUFFIX, DOMAIN-KEYWORD, IP-CIDR, IP-CIDR6, GEOIP-LAN, DST-PORT, MATCH
  final String pattern;
  final String target; // DIRECT, REJECT, or outbound/group name
  final String rawLine;
  final bool noResolve;

  const UnifiedRoutingRule({
    required this.kind,
    required this.pattern,
    required this.target,
    required this.rawLine,
    this.noResolve = false,
  });
}

/// Metadata for an unsupported Clash rule (e.g. RULE-SET/GEOSITE/GEOIP) so
/// per-core translation can verify whether dropping it risks leaking to DIRECT.
@immutable
class UnifiedUnsupportedRule {
  final String rawLine;
  final String target;
  final int afterRuleIndex;

  const UnifiedUnsupportedRule({
    required this.rawLine,
    required this.target,
    required this.afterRuleIndex,
  });
}

/// Unified profile model parsed from Mihomo/Clash YAML before core-specific translation.
@immutable
class UnifiedProfileConfig {
  final int mixedPort;
  final bool allowLan;
  final String mode;
  final List<UnifiedProxyNode> nodes;
  final Map<String, List<String>> groups;
  final Set<String> staticSelectors;
  final bool hasPrivateRoutes;
  final String? primaryTarget;
  final String? selectedNodeName;
  final List<UnifiedRoutingRule> rules;
  final List<String> unsupportedRules;
  final List<UnifiedUnsupportedRule> unsupportedRuleItems;
  final List<String> ignoredSections;
  final List<String> providerBackedGroups;

  const UnifiedProfileConfig({
    required this.mixedPort,
    required this.allowLan,
    required this.mode,
    required this.nodes,
    this.groups = const {},
    this.staticSelectors = const {},
    this.hasPrivateRoutes = false,
    this.primaryTarget,
    required this.selectedNodeName,
    required this.rules,
    this.unsupportedRules = const [],
    this.unsupportedRuleItems = const [],
    this.ignoredSections = const [],
    this.providerBackedGroups = const [],
  });
}

/// Result of translating or validating a profile for a specific proxy core.
@immutable
class ConfigTranslationResult {
  final CoreKind targetCore;
  final CoreConfigMode configMode;
  final bool success;
  final String? outputContent;
  final List<String> errors;
  final List<String> warnings;
  final List<String> translatedNodes;
  final List<String> unsupportedNodes;
  final List<String> unsupportedRules;

  const ConfigTranslationResult({
    required this.targetCore,
    required this.configMode,
    required this.success,
    this.outputContent,
    this.errors = const [],
    this.warnings = const [],
    this.translatedNodes = const [],
    this.unsupportedNodes = const [],
    this.unsupportedRules = const [],
  });
}

/// Converts between VynBox's unified config model and core-specific formats
/// (sing-box JSON v1.11+/v1.14+ and Xray-core JSON v26.x), plus native JSON validation.
///
/// Unsupported protocols or rules are ALWAYS reported transparently via warnings
/// (or blocked when dropping a REJECT rule would leak directly to DIRECT).
class UnifiedConfigAdapter {
  static const int defaultMixedPort = 7890;

  /// Parses standard Mihomo/Clash YAML into a [UnifiedProfileConfig].
  static ({UnifiedProfileConfig? config, List<String> errors}) parseClashYaml(
    String yamlContent,
  ) {
    return _parseProfile(yamlContent);
  }

  /// Applies the active profile's saved choices without rewriting the subscription.
  /// Moves the selected member to the front of each matching select group so both
  /// Mihomo Smart and unified translation prefer it while preserving fallback options.
  static String withSelections(String yaml, Map<String, String> selections) {
    if (selections.isEmpty) return yaml;
    try {
      final quoted = YamlSafeSerializer.normalizeYamlSource(yaml);
      final doc = loadYaml(quoted);
      if (doc is! YamlMap || doc['proxy-groups'] is! YamlList) return yaml;
      final plainDoc = (_yamlToJsonSafe(doc) as Map).cast<String, Object?>();
      final nodes = plainDoc['proxies'];
      final strict = plainDoc.containsKey('x-vynbox-private-routes') ||
          (nodes is List && nodes.whereType<Map<Object?, Object?>>().any(
            (n) => n.containsKey('dialer-proxy'),
          ));
      final rawGroups = plainDoc['proxy-groups'];
      if (rawGroups is! List) return yaml;
      final groups = <Object?>[];
      for (final g in rawGroups) {
        if (g is! Map) {
          groups.add(g);
          continue;
        }
        final groupMap = g.cast<String, Object?>();
        final name = groupMap['name']?.toString();
        final selected = name == null ? null : selections[name];
        final options = groupMap['proxies'];
        final isDynamicGroup = groupMap.containsKey('use') ||
            groupMap['include-all'] == true ||
            groupMap['include-all-proxies'] == true ||
            groupMap['include-all-providers'] == true;
        if (strict && selected != null && selected.isNotEmpty &&
            groupMap['type'] == 'select' && !isDynamicGroup &&
            (options is! List || !options.contains(selected))) {
          throw const FormatException('已选中转或出口不在当前策略组内，请重新选择。');
        }
        if (selected == null ||
            options is! List ||
            !options.contains(selected)) {
          groups.add(groupMap);
          continue;
        }
        groups.add({
          ...groupMap,
          'proxies': [selected, ...options.where((o) => o != selected)],
        });
      }
      plainDoc['proxy-groups'] = groups;
      return YamlSafeSerializer.encode(plainDoc);
    } on FormatException {
      rethrow;
    } catch (_) {
      return yaml;
    }
  }

  /// Validates a raw native JSON configuration for sing-box or Xray-core.
  static ConfigTranslationResult validateNativeJson({
    required CoreKind targetCore,
    required String rawJson,
  }) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      return ConfigTranslationResult(
        targetCore: targetCore,
        configMode: CoreConfigMode.native,
        success: false,
        errors: const ['Native configuration content is empty.'],
      );
    }
    Object? decoded;
    try {
      decoded = json.decode(trimmed);
    } catch (_) {
      return ConfigTranslationResult(
        targetCore: targetCore,
        configMode: CoreConfigMode.native,
        success: false,
        errors: const ['原生 JSON 语法错误，请检查文件。'],
      );
    }
    if (decoded is! Map<String, dynamic>) {
      return ConfigTranslationResult(
        targetCore: targetCore,
        configMode: CoreConfigMode.native,
        success: false,
        errors: [
          '${targetCore.displayName} native config must be a JSON object.',
        ],
      );
    }

    final errors = <String>[];
    final warnings = <String>[];
    if (decoded['inbounds'] is! List || (decoded['inbounds'] as List).isEmpty) {
      errors.add(
        '${targetCore.displayName} native config requires a non-empty "inbounds" list.',
      );
    }
    if (decoded['outbounds'] is! List ||
        (decoded['outbounds'] as List).isEmpty) {
      errors.add(
        '${targetCore.displayName} native config requires a non-empty "outbounds" list.',
      );
    }

    if (errors.isEmpty) {
      final first = (decoded['inbounds'] as List).first;
      final sb = targetCore == CoreKind.singBox;
      final port = first is Map ? first[sb ? 'listen_port' : 'port'] : null;
      if (first is! Map ||
          port is! int ||
          port < 1 ||
          port > 65535 ||
          !const [
            'mixed',
            'http',
            'socks',
          ].contains(first[sb ? 'type' : 'protocol']) ||
          !const ['127.0.0.1', '0.0.0.0', null].contains(first['listen'])) {
        errors.add('原生 JSON 首个入站须支持本机 IPv4 HTTP/SOCKS 探测并指定有效端口。');
      }
    }
    if (targetCore == CoreKind.singBox && decoded['outbounds'] is List) {
      for (final ob in decoded['outbounds'] as List) {
        if (ob is Map && ob['type'] == 'block') {
          warnings.add(
            'sing-box v1.11+ deprecated "block" outbound type; prefer route rule "action": "reject".',
          );
        }
      }
    }

    return ConfigTranslationResult(
      targetCore: targetCore,
      configMode: CoreConfigMode.native,
      success: errors.isEmpty,
      outputContent: errors.isEmpty
          ? const JsonEncoder.withIndent('  ').convert(decoded)
          : null,
      errors: List.unmodifiable(errors),
      warnings: List.unmodifiable(warnings),
    );
  }

  /// Translates Clash/Mihomo YAML into verified sing-box v1.14+ JSON config.
  static ConfigTranslationResult translateToSingBox(
    String yamlContent, {
    int? overrideMixedPort,
  }) {
    final parsed = parseClashYaml(yamlContent);
    if (parsed.config == null) {
      return ConfigTranslationResult(
        targetCore: CoreKind.singBox,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: parsed.errors,
      );
    }
    final cfg = parsed.config!;
    final listenPort = overrideMixedPort ?? cfg.mixedPort;
    if (listenPort < 1 || listenPort > 65535) {
      return const ConfigTranslationResult(
        targetCore: CoreKind.singBox,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: ['本地监听端口无效或重复。'],
      );
    }
    const listenAddr = '127.0.0.1';

    final outbounds = <Map<String, Object?>>[];
    final translatedNames = <String>[];
    final unsupportedNodes = <String>[];
    final warnings = <String>[];

    for (final node in cfg.nodes) {
      final ob = _translateNodeToSingBox(node);
      if (ob != null) {
        outbounds.add(ob);
        translatedNames.add(node.name);
      } else {
        unsupportedNodes.add('${node.name} (${node.type})');
      }
    }

    final allNames = cfg.nodes.map((n) => n.name).toSet();
    final allowed = translatedNames.toSet();
    final chainError = _wireChains(cfg, CoreKind.singBox, outbounds);
    if (chainError != null) {
      return ConfigTranslationResult(
        targetCore: CoreKind.singBox,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: [chainError],
        unsupportedNodes: List.unmodifiable(unsupportedNodes),
      );
    }
    if (allowed.isEmpty) {
      return ConfigTranslationResult(
        targetCore: CoreKind.singBox,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: const ['sing-box 未找到可转换的节点，请改用 Mihomo Smart 或原生配置。'],
        unsupportedNodes: List.unmodifiable(unsupportedNodes),
        unsupportedRules: cfg.unsupportedRules,
      );
    }

    final defaultProxyTag = cfg.primaryTarget != null
        ? _resolveTargetForCore(
            cfg.primaryTarget!,
            cfg.groups,
            allNames,
            allowed,
          )
        : null;

    if ((cfg.mode == 'global' || cfg.rules.isEmpty) &&
        cfg.mode != 'direct' &&
        defaultProxyTag == null) {
      return ConfigTranslationResult(
        targetCore: CoreKind.singBox,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: ['sing-box 无法转换主出口 "${cfg.primaryTarget}"，请更换节点或使用原生配置。'],
        unsupportedNodes: List.unmodifiable(unsupportedNodes),
        unsupportedRules: cfg.unsupportedRules,
      );
    }

    outbounds.add({'type': 'direct', 'tag': 'direct'});

    final routeRules = <Map<String, Object?>>[];
    final resolvedTargetsByIndex = <int, String>{};
    late String finalOutbound;

    if (cfg.mode == 'direct') {
      finalOutbound = 'direct';
    } else if (cfg.mode == 'global' || cfg.rules.isEmpty) {
      if (_isRejectTarget(defaultProxyTag!)) {
        routeRules.add({
          'network': ['tcp', 'udp'],
          'action': 'reject',
        });
        finalOutbound = 'direct';
      } else {
        finalOutbound = _isDirectTarget(defaultProxyTag)
            ? 'direct'
            : defaultProxyTag;
      }
    } else {
      finalOutbound = defaultProxyTag == null || _isDirectTarget(defaultProxyTag)
          ? 'direct'
          : defaultProxyTag;
      for (var i = 0; i < cfg.rules.length; i++) {
        final rule = cfg.rules[i];
        final resolved = _resolveTargetForCore(
          rule.target,
          cfg.groups,
          allNames,
          allowed,
        );
        if (resolved == null) {
          return ConfigTranslationResult(
            targetCore: CoreKind.singBox,
            configMode: CoreConfigMode.unified,
            success: false,
            errors: ['sing-box 无法转换规则目标 "${rule.target}"，请更换节点或使用原生配置。'],
            unsupportedNodes: List.unmodifiable(unsupportedNodes),
            unsupportedRules: cfg.unsupportedRules,
          );
        }
        resolvedTargetsByIndex[i] = resolved;
        final isReject = _isRejectTarget(resolved);
        final isDirect = _isDirectTarget(resolved);
        final resolvedTarget = isDirect ? 'direct' : resolved;

        if (rule.kind == 'MATCH') {
          if (isReject) {
            routeRules.add({
              'network': ['tcp', 'udp'],
              'action': 'reject',
            });
            finalOutbound = 'direct';
          } else {
            finalOutbound = resolvedTarget;
          }
          continue;
        }

        final r = <String, Object?>{};
        switch (rule.kind) {
          case 'DOMAIN':
            r['domain'] = [rule.pattern];
          case 'DOMAIN-SUFFIX':
            r['domain_suffix'] = [rule.pattern];
          case 'DOMAIN-KEYWORD':
            r['domain_keyword'] = [rule.pattern];
          case 'IP-CIDR':
          case 'IP-CIDR6':
            r['ip_cidr'] = [rule.pattern];
          case 'GEOIP-LAN':
            r['ip_is_private'] = true;
          case 'DST-PORT':
            r['port'] = [int.parse(rule.pattern)];
        }
        if (isReject) {
          r['action'] = 'reject';
        } else {
          r['outbound'] = resolvedTarget;
        }
        routeRules.add(r);
      }

      // Per-core fail-closed check: never drop an unsupported REJECT rule
      // (directly or via strategy group) if ANY subsequent rule or fallback
      // actually resolves to DIRECT under this core's supported nodes.
      final skippedRejectCheck = _checkSkippedRejectLeak(
        cfg: cfg,
        allNames: allNames,
        allowed: allowed,
        resolvedTargetsByIndex: resolvedTargetsByIndex,
        effectiveFinalIsDirect:
            finalOutbound == 'direct' &&
            !(cfg.rules.isNotEmpty &&
                cfg.rules.last.kind == 'MATCH' &&
                _isRejectTarget(resolvedTargetsByIndex[cfg.rules.length - 1] ?? '')),
      );
      if (skippedRejectCheck.blocked) {
        return ConfigTranslationResult(
          targetCore: CoreKind.singBox,
          configMode: CoreConfigMode.unified,
          success: false,
          errors: const ['存在无法转换的拒绝规则且后续可命中直连出口，已阻止切换防泄漏，请使用 Mihomo Smart 或原生配置。'],
          unsupportedNodes: List.unmodifiable(unsupportedNodes),
          unsupportedRules: cfg.unsupportedRules,
        );
      }
      if (skippedRejectCheck.warnOnly) {
        warnings.add('部分规则集拒绝规则无法转换，当前将交由默认代理出口处理；如需完整规则集拦截请使用 Mihomo Smart。');
      }
    }

    if (cfg.allowLan) {
      warnings.add('已忽略订阅中的 allow-lan: true，强制仅监听本机 127.0.0.1。');
    }
    if (cfg.ignoredSections.isNotEmpty) {
      warnings.add(
        '统一模式已忽略 Clash 专用区块（${cfg.ignoredSections.join(", ")}），需要完整特性请改用 Mihomo Smart 或原生配置。',
      );
    }
    if (cfg.providerBackedGroups.isNotEmpty) {
      warnings.add(
        '仅使用订阅提供器的策略组（${cfg.providerBackedGroups.join(", ")}）已回退映射至内联节点，完整提供器请使用 Mihomo Smart。',
      );
    }
    if (unsupportedNodes.isNotEmpty) {
      warnings.add(
        'Skipped unsupported sing-box node(s): ${unsupportedNodes.join(", ")}',
      );
    }
    if (cfg.unsupportedRules.isNotEmpty) {
      warnings.add(
        'Skipped ${cfg.unsupportedRules.length} non-portable rule(s) (e.g. GEOSITE/GEOIP/RULE-SET; traffic falls through to default proxy).',
      );
    }

    final singBoxJson = <String, Object?>{
      'log': {'level': 'warn', 'timestamp': true},
      'inbounds': [
        {
          'type': 'mixed',
          'tag': 'mixed-in',
          'listen': listenAddr,
          'listen_port': listenPort,
        },
      ],
      'outbounds': outbounds,
      'route': {'rules': routeRules, 'final': finalOutbound},
    };

    return ConfigTranslationResult(
      targetCore: CoreKind.singBox,
      configMode: CoreConfigMode.unified,
      success: true,
      outputContent: const JsonEncoder.withIndent('  ').convert(singBoxJson),
      warnings: List.unmodifiable(warnings),
      translatedNodes: List.unmodifiable(translatedNames),
      unsupportedNodes: List.unmodifiable(unsupportedNodes),
      unsupportedRules: cfg.unsupportedRules,
    );
  }

  /// Translates Clash/Mihomo YAML into verified Xray-core v26.x JSON config.
  static ConfigTranslationResult translateToXray(
    String yamlContent, {
    int? overrideHttpPort,
    int? overrideSocksPort,
  }) {
    final parsed = parseClashYaml(yamlContent);
    if (parsed.config == null) {
      return ConfigTranslationResult(
        targetCore: CoreKind.xray,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: parsed.errors,
      );
    }
    final cfg = parsed.config!;
    final httpPort = overrideHttpPort ?? cfg.mixedPort;
    final socksPort = overrideSocksPort ?? (httpPort + 1);
    if (httpPort < 1 ||
        httpPort > 65535 ||
        socksPort < 1 ||
        socksPort > 65535 ||
        httpPort == socksPort) {
      return const ConfigTranslationResult(
        targetCore: CoreKind.xray,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: ['本地监听端口无效或重复。'],
      );
    }
    const listenAddr = '127.0.0.1';

    final outbounds = <Map<String, Object?>>[];
    final translatedNames = <String>[];
    final unsupportedNodes = <String>[];
    final warnings = <String>[];

    for (final node in cfg.nodes) {
      final ob = _translateNodeToXray(node);
      if (ob != null) {
        outbounds.add(ob);
        translatedNames.add(node.name);
      } else {
        unsupportedNodes.add('${node.name} (${node.type})');
      }
    }

    final allNames = cfg.nodes.map((n) => n.name).toSet();
    final allowed = translatedNames.toSet();
    final chainError = _wireChains(cfg, CoreKind.xray, outbounds);
    if (chainError != null) {
      return ConfigTranslationResult(
        targetCore: CoreKind.xray,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: [chainError],
        unsupportedNodes: List.unmodifiable(unsupportedNodes),
      );
    }
    if (allowed.isEmpty) {
      return ConfigTranslationResult(
        targetCore: CoreKind.xray,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: const ['Xray-core 未找到可转换的节点（如订阅仅含 Hysteria2/TUIC），请改用 sing-box 或 Mihomo Smart。'],
        unsupportedNodes: List.unmodifiable(unsupportedNodes),
        unsupportedRules: cfg.unsupportedRules,
      );
    }

    final defaultProxyTag = cfg.primaryTarget != null
        ? _resolveTargetForCore(
            cfg.primaryTarget!,
            cfg.groups,
            allNames,
            allowed,
          )
        : null;

    if ((cfg.mode == 'global' || cfg.rules.isEmpty) &&
        cfg.mode != 'direct' &&
        defaultProxyTag == null) {
      return ConfigTranslationResult(
        targetCore: CoreKind.xray,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: ['Xray-core 无法转换主出口 "${cfg.primaryTarget}"，请更换节点或改用 sing-box / Mihomo Smart。'],
        unsupportedNodes: List.unmodifiable(unsupportedNodes),
        unsupportedRules: cfg.unsupportedRules,
      );
    }

    if (defaultProxyTag != null && translatedNames.contains(defaultProxyTag)) {
      final idx = outbounds.indexWhere((o) => o['tag'] == defaultProxyTag);
      if (idx > 0) {
        final chosen = outbounds.removeAt(idx);
        outbounds.insert(0, chosen);
      }
    }

    outbounds.add({'protocol': 'freedom', 'tag': 'direct'});
    outbounds.add({'protocol': 'blackhole', 'tag': 'block'});

    final routingRules = <Map<String, Object?>>[];
    final resolvedTargetsByIndex = <int, String>{};
    if (cfg.mode == 'direct') {
      routingRules.add({
        'type': 'field',
        'port': '0-65535',
        'outboundTag': 'direct',
      });
    } else if (cfg.mode == 'global' || cfg.rules.isEmpty) {
      routingRules.add({
        'type': 'field',
        'port': '0-65535',
        'outboundTag': _isDirectTarget(defaultProxyTag!)
            ? 'direct'
            : (_isRejectTarget(defaultProxyTag) ? 'block' : defaultProxyTag),
      });
    } else {
      for (var i = 0; i < cfg.rules.length; i++) {
        final rule = cfg.rules[i];
        final resolved = _resolveTargetForCore(
          rule.target,
          cfg.groups,
          allNames,
          allowed,
        );
        if (resolved == null) {
          return ConfigTranslationResult(
            targetCore: CoreKind.xray,
            configMode: CoreConfigMode.unified,
            success: false,
            errors: ['Xray-core 无法转换规则目标 "${rule.target}"，请更换节点或改用 sing-box / Mihomo Smart。'],
            unsupportedNodes: List.unmodifiable(unsupportedNodes),
            unsupportedRules: cfg.unsupportedRules,
          );
        }
        resolvedTargetsByIndex[i] = resolved;
        final resolvedTag = _isRejectTarget(resolved)
            ? 'block'
            : (_isDirectTarget(resolved) ? 'direct' : resolved);

        switch (rule.kind) {
          case 'DOMAIN':
            routingRules.add({
              'type': 'field',
              'domain': ['full:${rule.pattern}'],
              'outboundTag': resolvedTag,
            });
          case 'DOMAIN-SUFFIX':
            routingRules.add({
              'type': 'field',
              'domain': ['domain:${rule.pattern}'],
              'outboundTag': resolvedTag,
            });
          case 'DOMAIN-KEYWORD':
            routingRules.add({
              'type': 'field',
              'domain': [rule.pattern],
              'outboundTag': resolvedTag,
            });
          case 'IP-CIDR':
          case 'IP-CIDR6':
            routingRules.add({
              'type': 'field',
              'ip': [rule.pattern],
              'outboundTag': resolvedTag,
            });
          case 'GEOIP-LAN':
            routingRules.add({
              'type': 'field',
              'ip': _privateLanCidrs,
              'outboundTag': resolvedTag,
            });
          case 'DST-PORT':
            routingRules.add({
              'type': 'field',
              'port': rule.pattern,
              'outboundTag': resolvedTag,
            });
          case 'MATCH':
            routingRules.add({
              'type': 'field',
              'port': '0-65535',
              'outboundTag': resolvedTag,
            });
        }
      }

      final matchResolved = cfg.rules.isNotEmpty && cfg.rules.last.kind == 'MATCH'
          ? resolvedTargetsByIndex[cfg.rules.length - 1]
          : defaultProxyTag;
      final skippedRejectCheck = _checkSkippedRejectLeak(
        cfg: cfg,
        allNames: allNames,
        allowed: allowed,
        resolvedTargetsByIndex: resolvedTargetsByIndex,
        effectiveFinalIsDirect:
            matchResolved != null && _isDirectTarget(matchResolved),
      );
      if (skippedRejectCheck.blocked) {
        return ConfigTranslationResult(
          targetCore: CoreKind.xray,
          configMode: CoreConfigMode.unified,
          success: false,
          errors: const ['存在无法转换的拒绝规则且后续可命中直连出口，已阻止切换防泄漏，请使用 Mihomo Smart 或原生配置。'],
          unsupportedNodes: List.unmodifiable(unsupportedNodes),
          unsupportedRules: cfg.unsupportedRules,
        );
      }
      if (skippedRejectCheck.warnOnly) {
        warnings.add('部分规则集拒绝规则无法转换，当前将交由默认代理出口处理；如需完整规则集拦截请使用 Mihomo Smart。');
      }
    }

    if (cfg.allowLan) {
      warnings.add('已忽略订阅中的 allow-lan: true，强制仅监听本机 127.0.0.1。');
    }
    if (cfg.ignoredSections.isNotEmpty) {
      warnings.add(
        '统一模式已忽略 Clash 专用区块（${cfg.ignoredSections.join(", ")}），需要完整特性请改用 Mihomo Smart 或原生配置。',
      );
    }
    if (cfg.providerBackedGroups.isNotEmpty) {
      warnings.add(
        '仅使用订阅提供器的策略组（${cfg.providerBackedGroups.join(", ")}）已回退映射至内联节点，完整提供器请使用 Mihomo Smart。',
      );
    }
    if (unsupportedNodes.isNotEmpty) {
      warnings.add(
        'Xray-core does not support node(s): ${unsupportedNodes.join(", ")}',
      );
    }
    if (cfg.unsupportedRules.isNotEmpty) {
      warnings.add(
        'Skipped ${cfg.unsupportedRules.length} non-portable rule(s) for Xray-core.',
      );
    }

    final xrayJson = <String, Object?>{
      'log': {'loglevel': 'warning'},
      'inbounds': [
        {
          'tag': 'http-in',
          'listen': listenAddr,
          'port': httpPort,
          'protocol': 'http',
          'settings': {'allowTransparent': false},
        },
        {
          'tag': 'socks-in',
          'listen': listenAddr,
          'port': socksPort,
          'protocol': 'socks',
          'settings': {'auth': 'noauth', 'udp': true},
        },
      ],
      'outbounds': outbounds,
      'routing': {'domainStrategy': 'AsIs', 'rules': routingRules},
    };

    return ConfigTranslationResult(
      targetCore: CoreKind.xray,
      configMode: CoreConfigMode.unified,
      success: true,
      outputContent: const JsonEncoder.withIndent('  ').convert(xrayJson),
      warnings: List.unmodifiable(warnings),
      translatedNodes: List.unmodifiable(translatedNames),
      unsupportedNodes: List.unmodifiable(unsupportedNodes),
      unsupportedRules: cfg.unsupportedRules,
    );
  }
}
