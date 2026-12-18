import 'dart:io';

import 'package:yaml/yaml.dart';

import 'config_adapter.dart';
import 'core_types.dart';

/// Unified interface implemented by every proxy core adapter in VynBox.
///
/// Unsupported operations on a given core MUST return explicit errors or
/// `false` rather than fabricating success.
abstract class CoreAdapter {
  CoreKind get kind;

  CoreCapability get capability;

  /// Whether this core can be dynamically swapped on the host OS.
  bool isBinarySwapSupportedOn({required bool isAndroid});

  /// Human-readable reason if this core cannot be activated right now.
  String? activationBlocker({required bool isAndroid});

  /// Real structural YAML/JSON config pre-check against this core's verified rules.
  CoreCompatibilityReport checkConfigCompatibility(
    String configContent, {
    CoreConfigMode configMode = CoreConfigMode.unified,
  });
}

/// Shared Mihomo-family YAML structural checker grounded in Clash.Meta parser rules.
CoreCompatibilityReport _analyzeMihomoFamilyYaml(
  String configContent, {
  required CoreKind targetCore,
  required bool allowSmartGroup,
}) {
  final trimmed = configContent.trim();
  if (trimmed.isEmpty) {
    return CoreCompatibilityReport(
      targetCore: targetCore,
      compatible: false,
      errors: const ['Profile content is empty'],
    );
  }

  Object? parsed;
  try {
    parsed = loadYaml(trimmed);
  } catch (e) {
    return CoreCompatibilityReport(
      targetCore: targetCore,
      compatible: false,
      errors: const ['YAML 语法错误，请检查订阅格式。'],
    );
  }

  if (parsed is! YamlMap) {
    return CoreCompatibilityReport(
      targetCore: targetCore,
      compatible: false,
      errors: const ['Top-level Mihomo configuration must be a YAML mapping'],
    );
  }

  final errors = <String>[];
  final warnings = <String>[];
  final smartGroups = <String>[];
  final relayGroups = <String>[];
  final groupDialerProxies = <String>[];

  final rawGroups = parsed['proxy-groups'];
  if (rawGroups is YamlList) {
    for (final entry in rawGroups) {
      if (entry is! YamlMap) continue;
      final name = entry['name']?.toString() ?? '(unnamed)';
      final type = entry['type']?.toString().trim().toLowerCase() ?? '';
      if (type == 'smart') {
        smartGroups.add(name);
        if (!allowSmartGroup) {
          errors.add(
            'Proxy group "$name" uses type: smart, which standard Mihomo rejects (requires Mihomo Smart variant).',
          );
        }
      } else if (type == 'relay') {
        relayGroups.add(name);
        errors.add(
          'Proxy group "$name" uses removed type: relay; Mihomo v1.19+ requires dialer-proxy on individual proxies.',
        );
      }
      if (entry.containsKey('dialer-proxy')) {
        groupDialerProxies.add(name);
        warnings.add(
          'Proxy group "$name" sets dialer-proxy on group level; Mihomo ignores/disallows group-level dialer-proxy (set it on the proxy node instead).',
        );
      }
    }
  }

  if (allowSmartGroup && smartGroups.isEmpty) {
    warnings.add(
      'No type: smart proxy groups detected; profile will still run normally on Mihomo Smart.',
    );
  }

  return CoreCompatibilityReport(
    targetCore: targetCore,
    compatible: errors.isEmpty,
    errors: List.unmodifiable(errors),
    warnings: List.unmodifiable(warnings),
    detectedSmartGroups: List.unmodifiable(smartGroups),
    detectedLegacyRelayGroups: List.unmodifiable(relayGroups),
    detectedGroupDialerProxy: List.unmodifiable(groupDialerProxies),
  );
}

class MihomoStandardAdapter extends CoreAdapter {
  static const _cap = CoreCapability(
    kind: CoreKind.mihomo,
    status: CoreIntegrationStatus.activeBuiltIn,
    isVariantOfMihomo: false,
    upstreamRepo: 'MetaCubeX/mihomo',
    license: 'GPL-3.0',
    verifiedUpstreamVersion: 'v1.19.35',
    supportsSmartGroup: false,
    supportsRuleProviders: true,
    supportsDialerProxy: true,
    supportsLegacyRelayGroup: false,
    supportsTun: true,
    supportsNativeIpc: true,
    protocols: [
      'SOCKS5',
      'HTTP/HTTPS',
      'Shadowsocks',
      'Shadowsocks-2022',
      'VMess',
      'VLESS',
      'Trojan',
      'Hysteria2',
      'TUIC',
      'WireGuard',
      'AnyTLS',
      'SSH',
    ],
  );

  @override
  CoreKind get kind => CoreKind.mihomo;

  @override
  CoreCapability get capability => _cap;

  @override
  bool isBinarySwapSupportedOn({required bool isAndroid}) => !isAndroid;

  @override
  String? activationBlocker({required bool isAndroid}) => null;

  @override
  CoreCompatibilityReport checkConfigCompatibility(
    String configContent, {
    CoreConfigMode configMode = CoreConfigMode.unified,
  }) {
    return _analyzeMihomoFamilyYaml(
      configContent,
      targetCore: CoreKind.mihomo,
      allowSmartGroup: false,
    );
  }
}

class MihomoSmartAdapter extends CoreAdapter {
  static const _cap = CoreCapability(
    kind: CoreKind.mihomoSmart,
    status: CoreIntegrationStatus.optionalReady,
    isVariantOfMihomo: true,
    upstreamRepo: 'vernesong/mihomo',
    license: 'GPL-3.0',
    verifiedUpstreamVersion: 'alpha-smart-1348c4d (Prerelease)',
    supportsSmartGroup: true,
    supportsRuleProviders: true,
    supportsDialerProxy: true,
    supportsLegacyRelayGroup: false,
    supportsTun: true,
    supportsNativeIpc: true,
    protocols: [
      'SOCKS5',
      'HTTP/HTTPS',
      'Shadowsocks',
      'Shadowsocks-2022',
      'VMess',
      'VLESS',
      'Trojan',
      'Hysteria2',
      'TUIC',
      'WireGuard',
      'Smart Group (LightGBM)',
    ],
  );

  @override
  CoreKind get kind => CoreKind.mihomoSmart;

  @override
  CoreCapability get capability => _cap;

  @override
  bool isBinarySwapSupportedOn({required bool isAndroid}) => !isAndroid;

  @override
  String? activationBlocker({required bool isAndroid}) {
    if (isAndroid) {
      return 'Android SELinux W^X policy forbids running external binaries; Mihomo Smart on Android requires a dedicated bundled APK build.';
    }
    return null;
  }

  @override
  CoreCompatibilityReport checkConfigCompatibility(
    String configContent, {
    CoreConfigMode configMode = CoreConfigMode.unified,
  }) {
    return _analyzeMihomoFamilyYaml(
      configContent,
      targetCore: CoreKind.mihomoSmart,
      allowSmartGroup: true,
    );
  }
}

class SingBoxAdapter extends CoreAdapter {
  static const _cap = CoreCapability(
    kind: CoreKind.singBox,
    status: CoreIntegrationStatus.optionalReady,
    isVariantOfMihomo: false,
    upstreamRepo: 'SagerNet/sing-box',
    license: 'GPL-3.0-or-later',
    verifiedUpstreamVersion: 'v1.14.9',
    supportsSmartGroup: false,
    supportsRuleProviders: false,
    supportsDialerProxy: true,
    supportsLegacyRelayGroup: false,
    supportsTun: true,
    supportsNativeIpc: false,
    protocols: [
      'SOCKS5',
      'HTTP/HTTPS',
      'Shadowsocks',
      'Shadowsocks-2022',
      'VMess',
      'VLESS',
      'Trojan',
      'Hysteria2',
      'TUIC',
      'WireGuard',
      'ShadowTLS',
    ],
  );

  @override
  CoreKind get kind => CoreKind.singBox;

  @override
  CoreCapability get capability => _cap;

  @override
  bool isBinarySwapSupportedOn({required bool isAndroid}) => !isAndroid;

  @override
  String? activationBlocker({required bool isAndroid}) {
    if (isAndroid) {
      return 'Android 平台受系统 W^X 安全策略限制，sing-box 需独立封装或随专用安装包集成，暂不支持动态导入运行。';
    }
    return null;
  }

  @override
  CoreCompatibilityReport checkConfigCompatibility(
    String configContent, {
    CoreConfigMode configMode = CoreConfigMode.unified,
  }) {
    final trimmed = configContent.trim();
    final translation = configMode == CoreConfigMode.native
        ? UnifiedConfigAdapter.validateNativeJson(
            targetCore: CoreKind.singBox,
            rawJson: trimmed,
          )
        : UnifiedConfigAdapter.translateToSingBox(trimmed);
    return _translationReport(translation);
  }
}

class XrayCoreAdapter extends CoreAdapter {
  static const _cap = CoreCapability(
    kind: CoreKind.xray,
    status: CoreIntegrationStatus.optionalReady,
    isVariantOfMihomo: false,
    upstreamRepo: 'XTLS/Xray-core',
    license: 'MPL-2.0',
    verifiedUpstreamVersion: 'v26.11.9',
    supportsSmartGroup: false,
    supportsRuleProviders: false,
    supportsDialerProxy: true,
    supportsLegacyRelayGroup: false,
    supportsTun: false,
    supportsNativeIpc: false,
    protocols: [
      'SOCKS5',
      'HTTP',
      'Shadowsocks',
      'VMess',
      'VLESS + XTLS Vision/Reality',
      'Trojan',
      'WireGuard',
    ],
  );

  @override
  CoreKind get kind => CoreKind.xray;

  @override
  CoreCapability get capability => _cap;

  @override
  bool isBinarySwapSupportedOn({required bool isAndroid}) => !isAndroid;

  @override
  String? activationBlocker({required bool isAndroid}) {
    if (isAndroid) {
      return 'Android 平台受系统 W^X 安全策略限制，Xray-core 需独立封装或随专用安装包集成，暂不支持动态导入运行。';
    }
    return null;
  }

  @override
  CoreCompatibilityReport checkConfigCompatibility(
    String configContent, {
    CoreConfigMode configMode = CoreConfigMode.unified,
  }) {
    final trimmed = configContent.trim();
    final translation = configMode == CoreConfigMode.native
        ? UnifiedConfigAdapter.validateNativeJson(
            targetCore: CoreKind.xray,
            rawJson: trimmed,
          )
        : UnifiedConfigAdapter.translateToXray(trimmed);
    return _translationReport(translation);
  }
}

class PlannedCoreAdapter extends CoreAdapter {
  @override
  final CoreCapability capability;

  final String reason;

  PlannedCoreAdapter({required this.capability, required this.reason});

  @override
  CoreKind get kind => capability.kind;

  @override
  bool isBinarySwapSupportedOn({required bool isAndroid}) => false;

  @override
  String? activationBlocker({required bool isAndroid}) => reason;

  @override
  CoreCompatibilityReport checkConfigCompatibility(
    String configContent, {
    CoreConfigMode configMode = CoreConfigMode.unified,
  }) {
    return CoreCompatibilityReport(
      targetCore: kind,
      compatible: false,
      errors: [reason],
    );
  }
}

/// Central registry for all VynBox cores and their verified capability matrix.
class CoreRegistry {
  static final Map<CoreKind, CoreAdapter> _adapters = {
    CoreKind.mihomo: MihomoStandardAdapter(),
    CoreKind.mihomoSmart: MihomoSmartAdapter(),
    CoreKind.singBox: SingBoxAdapter(),
    CoreKind.xray: XrayCoreAdapter(),
    CoreKind.concord: PlannedCoreAdapter(
      capability: const CoreCapability(
        kind: CoreKind.concord,
        status: CoreIntegrationStatus.experimentalPhase6,
        isVariantOfMihomo: false,
        upstreamRepo: 'concord-net/concord',
        license: 'GPL-3.0-or-later',
        verifiedUpstreamVersion: 'v0.1.0+3 (Experimental)',
        supportsSmartGroup: false,
        supportsRuleProviders: false,
        supportsDialerProxy: false,
        supportsLegacyRelayGroup: false,
        supportsTun: true,
        supportsNativeIpc: false,
        protocols: ['Experimental Rust core — see CORE_COMPATIBILITY.md'],
      ),
      reason:
          'Concord is an experimental Rust core scheduled for Phase 6 verification.',
    ),
  };

  static CoreAdapter adapterFor(CoreKind kind) => _adapters[kind]!;

  static List<CoreCapability> get allCapabilities =>
      CoreKind.values.map((k) => _adapters[k]!.capability).toList();

  static List<CoreCapability> get selectableCapabilities =>
      allCapabilities.where((c) => c.isSelectable).toList();

  static List<CoreCapability> get phase3SelectableCapabilities =>
      selectableCapabilities;

  static List<CoreCapability> get upcomingCapabilities =>
      allCapabilities.where((c) => !c.isSelectable).toList();

  /// Checks basic native executable magic bytes for the host OS.
  static bool hasValidExecutableMagic(
    List<int> header, {
    bool? isWindows,
    bool? isLinux,
    bool? isMacOS,
  }) {
    if (header.length < 4) return false;
    final win = isWindows ?? Platform.isWindows;
    final lin = isLinux ?? Platform.isLinux;
    final mac = isMacOS ?? Platform.isMacOS;
    if (win) {
      // PE header starts with 'MZ' (0x4D 0x5A)
      return header[0] == 0x4D && header[1] == 0x5A;
    }
    if (lin) {
      // ELF header starts with 0x7F 'E' 'L' 'F'
      return header[0] == 0x7F &&
          header[1] == 0x45 &&
          header[2] == 0x4C &&
          header[3] == 0x46;
    }
    if (mac) {
      // Mach-O 32/64/Universal magic numbers
      final magic =
          (header[0] << 24) | (header[1] << 16) | (header[2] << 8) | header[3];
      return magic == 0xFEEDFACE ||
          magic == 0xCEFAEDFE ||
          magic == 0xFEEDFACF ||
          magic == 0xCFFAEDFE ||
          magic == 0xCAFEBABE ||
          magic == 0xBEBAFECA;
    }
    return false;
  }
}

CoreCompatibilityReport _translationReport(ConfigTranslationResult result) {
  final errors = [
    ...result.errors,
    if(result.unsupportedRules.isNotEmpty)
      '有 ${result.unsupportedRules.length} 条规则无法保留，已阻止切换，请改用原生配置。',
    if(result.unsupportedNodes.isNotEmpty)
      '存在无法保留的节点，请使用原生配置。',
  ];
  return CoreCompatibilityReport(targetCore:result.targetCore,
    compatible:result.success && errors.isEmpty,errors:errors,warnings:result.warnings);
}
