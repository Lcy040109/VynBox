import 'dart:io';

import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/common.dart';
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

  /// Extracts UI-renderable [Group] list directly from unmodified Clash/Smart
  /// YAML so the Proxies page displays all real `GroupType.Smart` groups and
  /// nodes across Android, Windows, and macOS even when ordinary Mihomo cannot
  /// parse `type: smart`.
  static List<Group> extractGroupsFromYaml(
    String rawYaml, {
    Map<String, String> selectedMap = const {},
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
      final rawProxies = plain['proxies'];
      if (rawProxies is List) {
        for (final item in rawProxies) {
          if (item is! Map) continue;
          final name = item['name']?.toString().trim() ?? '';
          final type = item['type']?.toString().trim() ?? '';
          if (name.isNotEmpty) {
            proxyTypes[name] = type.isNotEmpty ? type : 'Proxy';
          }
        }
      }

      final rawGroups = plain['proxy-groups'];
      if (rawGroups is! List) return const [];
      for (final g in rawGroups) {
        if (g is! Map) continue;
        final name = g['name']?.toString().trim() ?? '';
        final type = g['type']?.toString().trim() ?? '';
        if (name.isNotEmpty) {
          proxyTypes[name] = _canonicalGroupTypeName(type);
        }
      }

      final result = <Group>[];
      for (final g in rawGroups) {
        if (g is! Map) continue;
        final name = g['name']?.toString().trim() ?? '';
        if (name.isEmpty) continue;
        final rawType = g['type']?.toString().trim() ?? '';
        final groupType = _parseGroupType(rawType);
        final rawMembers = g['proxies'];
        final members = <Proxy>[];
        if (rawMembers is List) {
          for (final m in rawMembers) {
            final memberName = m?.toString().trim() ?? '';
            if (memberName.isEmpty) continue;
            members.add(
              Proxy(
                name: memberName,
                type: proxyTypes[memberName] ?? 'Proxy',
              ),
            );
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
            hidden: g['hidden'] == true,
            testUrl: g['url']?.toString() ?? '',
            icon: g['icon']?.toString() ?? '',
          ),
        );
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  /// Converts live Concord Clash REST `/proxies` payload into VynBox [Group]s.
  static List<Group> groupsFromConcordRest(
    Map<String, Map<String, Object?>> proxiesMap,
  ) {
    final result = <Group>[];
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
      result.add(
        Group(
          type: groupType,
          name: name,
          all: members,
          now: raw['now']?.toString(),
          hidden: raw['hidden'] == true,
          testUrl: raw['testUrl']?.toString() ?? '',
          icon: raw['icon']?.toString() ?? '',
        ),
      );
    }
    return result;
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
