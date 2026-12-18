import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:yaml/yaml.dart';

import 'core_types.dart';

part 'profile_parser.dart';
part 'node_translation.dart';

/// Unified intermediate representation of a single proxy outbound node.
@immutable
class UnifiedProxyNode {
  final String name;
  final String
  type; // socks5, http, ss, vmess, vless, trojan, hysteria2, tuic, wireguard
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
  final String kind; // DOMAIN, DOMAIN-SUFFIX, DOMAIN-KEYWORD, IP-CIDR, MATCH
  final String pattern;
  final String target; // DIRECT, REJECT, or outbound/group name
  final String rawLine;

  const UnifiedRoutingRule({
    required this.kind,
    required this.pattern,
    required this.target,
    required this.rawLine,
  });
}

/// Unified profile model parsed from Mihomo/Clash YAML before core-specific translation.
@immutable
class UnifiedProfileConfig {
  final int mixedPort;
  final bool allowLan;
  final String mode;
  final List<UnifiedProxyNode> nodes;
  final String? selectedNodeName;
  final List<UnifiedRoutingRule> rules;
  final List<String> unsupportedRules;

  const UnifiedProfileConfig({
    required this.mixedPort,
    required this.allowLan,
    required this.mode,
    required this.nodes,
    required this.selectedNodeName,
    required this.rules,
    this.unsupportedRules = const [],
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
/// Unsupported protocols or rules are ALWAYS reported transparently rather than
/// silently discarded or faked.
class UnifiedConfigAdapter {
  static const int defaultMixedPort = 7890;

  /// Parses standard Mihomo/Clash YAML into a [UnifiedProfileConfig].
  static ({UnifiedProfileConfig? config, List<String> errors}) parseClashYaml(
    String yamlContent,
  ) {
    return _parseProfile(yamlContent);
  }

  /// Applies the active profile's saved choices without rewriting the subscription.
  static String withSelections(String yaml, Map<String, String> selections) {
    if (selections.isEmpty) return yaml;
    try {
      final doc = loadYaml(yaml);
      if (doc is! YamlMap || doc['proxy-groups'] is! YamlList) return yaml;
      final groups = <Object?>[];
      for (final g in doc['proxy-groups'] as List) {
        if (g is! YamlMap || selections[g['name']] == null) {
          groups.add(g);
          continue;
        }
        final selected = selections[g['name']];
        final options = g['proxies'];
        if (options is! List || !options.contains(selected)) return '';
        groups.add({
          ...g,
          'proxies': [selected],
        });
      }
      return jsonEncode({...doc, 'proxy-groups': groups});
    } catch (_) {
      return '';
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
    } catch (e) {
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
    final problem = _conversionError(cfg, CoreKind.singBox);
    if (problem != null || listenPort < 1 || listenPort > 65535) {
      return ConfigTranslationResult(
        targetCore: CoreKind.singBox,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: [problem ?? '本地监听端口无效或重复。'],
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

    if (!_hasRequiredTargets(cfg, translatedNames)) {
      return ConfigTranslationResult(
        targetCore: CoreKind.singBox,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: const ['sing-box 无法转换所选节点或规则出口，请使用原生配置。'],
        unsupportedNodes: List.unmodifiable(unsupportedNodes),
        unsupportedRules: cfg.unsupportedRules,
      );
    }

    outbounds.add({'type': 'direct', 'tag': 'direct'});

    final defaultProxyTag = cfg.selectedNodeName!;

    final routeRules = <Map<String, Object?>>[];
    var finalOutbound = defaultProxyTag;

    for (final rule in cfg.rules) {
      final targetUpper = rule.target.toUpperCase();
      final isReject = targetUpper == 'REJECT' || targetUpper == 'REJECT-DROP';
      final isDirect = targetUpper == 'DIRECT';
      final resolvedTarget = isDirect ? 'direct' : rule.target;

      if (rule.kind == 'MATCH') {
        if (isReject) {
          // Never fail-open to direct on MATCH,REJECT: emit explicit catch-all
          // TCP/UDP reject rule supported natively by sing-box v1.11+/v1.14+.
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
      }
      if (isReject) {
        // sing-box v1.11+/v1.14+ native reject action (avoids deprecated block outbound).
        r['action'] = 'reject';
      } else {
        r['outbound'] = resolvedTarget;
      }
      routeRules.add(r);
    }

    if (unsupportedNodes.isNotEmpty) {
      warnings.add(
        'Skipped unsupported sing-box node(s): ${unsupportedNodes.join(", ")}',
      );
    }
    if (cfg.unsupportedRules.isNotEmpty) {
      warnings.add(
        'Skipped ${cfg.unsupportedRules.length} non-portable rule(s) (e.g. GEOSITE/RULE-SET require sing-box SRS rule_set).',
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
    final problem = _conversionError(cfg, CoreKind.xray);
    if (problem != null ||
        httpPort < 1 ||
        httpPort > 65535 ||
        socksPort < 1 ||
        socksPort > 65535 ||
        httpPort == socksPort) {
      return ConfigTranslationResult(
        targetCore: CoreKind.xray,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: [problem ?? '本地监听端口无效或重复。'],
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

    if (!_hasRequiredTargets(cfg, translatedNames)) {
      return ConfigTranslationResult(
        targetCore: CoreKind.xray,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: const ['Xray 无法转换所选节点或规则出口，请使用原生配置。'],
        unsupportedNodes: List.unmodifiable(unsupportedNodes),
        unsupportedRules: cfg.unsupportedRules,
      );
    }

    // Reorder so default selected proxy is first outbound (Xray default fallback).
    final defaultProxyTag = cfg.selectedNodeName!;

    if (translatedNames.contains(defaultProxyTag)) {
      final idx = outbounds.indexWhere((o) => o['tag'] == defaultProxyTag);
      if (idx > 0) {
        final chosen = outbounds.removeAt(idx);
        outbounds.insert(0, chosen);
      }
    }

    outbounds.add({'protocol': 'freedom', 'tag': 'direct'});
    outbounds.add({'protocol': 'blackhole', 'tag': 'block'});

    final routingRules = <Map<String, Object?>>[];
    for (final rule in cfg.rules) {
      final targetUpper = rule.target.toUpperCase();
      final resolvedTag =
          (targetUpper == 'REJECT' || targetUpper == 'REJECT-DROP')
          ? 'block'
          : (targetUpper == 'DIRECT' ? 'direct' : rule.target);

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
        case 'MATCH':
          routingRules.add({
            'type': 'field',
            'port': '0-65535',
            'outboundTag': resolvedTag,
          });
      }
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
