import 'dart:convert';

import 'package:bett_box/cores/cores.dart';

/// How a given VynBox proxy core integrates Tailscale mesh networking.
enum TailscaleCoreSupportMode {
  /// Concord Rust core uses top-level `mesh.tailscale` YAML block.
  concordMesh,

  /// Mihomo & Mihomo Smart support native `type: tailscale` proxy nodes +
  /// live `OverlayStatus` via `clashCore.getOverlayStatus`.
  mihomoOverlayNode,

  /// sing-box supports native `endpoints: [{ type: "tailscale", ... }]`
  /// plus MagicDNS `dns` rules.
  singBoxEndpoint,

  /// Xray-core has no native Tailscale WireGuard/control-plane module.
  unsupported,
}

class TailscaleCoreCompatibility {
  final CoreKind core;
  final TailscaleCoreSupportMode mode;
  final bool supported;
  final String titleZh;
  final String titleEn;
  final String detailZh;
  final String detailEn;

  const TailscaleCoreCompatibility({
    required this.core,
    required this.mode,
    required this.supported,
    required this.titleZh,
    required this.titleEn,
    required this.detailZh,
    required this.detailEn,
  });

  String title({required bool isZh}) => isZh ? titleZh : titleEn;
  String detail({required bool isZh}) => isZh ? detailZh : detailEn;
}

/// Persistent Tailscale / Headscale mesh configuration managed by VynBox.
///
/// Security invariants:
/// - `authKey` is NEVER printed in logs, audit entries, or MCP responses.
/// - `controlUrl`, when specified (e.g. self-hosted Headscale), must use
///   `http://` or `https://` with a non-empty host.
class VynBoxTailscaleConfig {
  static const String managedNodeId = 'vynbox-tailscale-managed';
  static const String defaultNodeName = 'Tailscale';
  static const String defaultHostname = 'vynbox';

  final bool enabled;
  final String nodeName;
  final String hostname;
  final String authKey;
  final String controlUrl;
  final String exitNode;
  final bool exitNodeAllowLanAccess;
  final bool acceptRoutes;
  final bool ephemeral;
  final bool magicDns;
  final bool udp;
  final bool autoConnect;

  const VynBoxTailscaleConfig({
    this.enabled = false,
    this.nodeName = defaultNodeName,
    this.hostname = defaultHostname,
    this.authKey = '',
    this.controlUrl = '',
    this.exitNode = '',
    this.exitNodeAllowLanAccess = false,
    this.acceptRoutes = true,
    this.ephemeral = false,
    this.magicDns = true,
    this.udp = true,
    this.autoConnect = true,
  });

  bool get hasAuthKey => authKey.trim().isNotEmpty;
  bool get hasCustomControlUrl => controlUrl.trim().isNotEmpty;

  /// Returns a safely redacted version of [authKey] for display or MCP output.
  String get maskedAuthKey {
    final trimmed = authKey.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.length <= 12) return 'tskey-••••••••';
    return '${trimmed.substring(0, 8)}••••••••${trimmed.substring(trimmed.length - 4)}';
  }

  /// Validates the configuration and returns a list of human-readable errors.
  List<String> validate() {
    final errors = <String>[];
    final cleanName = nodeName.trim();
    if (cleanName.isEmpty) {
      errors.add('节点名称不能为空。');
    }
    final cleanHost = hostname.trim();
    if (cleanHost.isEmpty) {
      errors.add('主机名（Hostname）不能为空。');
    } else if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$').hasMatch(cleanHost)) {
      errors.add('主机名仅支持字母、数字和连字符（-），且不能以连字符开头。');
    }
    final cleanControl = controlUrl.trim();
    if (cleanControl.isNotEmpty) {
      final uri = Uri.tryParse(cleanControl);
      final validScheme = uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty;
      if (!validScheme) {
        errors.add('自定义控制服务器（Headscale URL）必须以 http:// 或 https:// 开头并包含有效主机名。');
      }
    }
    return errors;
  }

  bool get isValid => validate().isEmpty;

  /// Returns exact, honest Tailscale compatibility metadata for any of the 5 cores.
  static TailscaleCoreCompatibility compatibilityFor(CoreKind core) {
    return switch (core) {
      CoreKind.concord => const TailscaleCoreCompatibility(
        core: CoreKind.concord,
        mode: TailscaleCoreSupportMode.concordMesh,
        supported: true,
        titleZh: 'Concord 顶层 Mesh 适配',
        titleEn: 'Concord Top-Level Mesh',
        detailZh:
            'Concord 通过顶层 mesh.tailscale 块接入 Tailscale / Headscale。启用后 VynBox 会在生成 Concord 运行配置时自动将 Tailscale 节点提升为顶层 mesh.tailscale，避免普通 proxies 解析告警。',
        detailEn:
            'Concord configures Tailscale via the top-level mesh.tailscale block. VynBox automatically promotes your managed Tailscale config into mesh.tailscale when preparing Concord runtime YAML.',
      ),
      CoreKind.mihomo => const TailscaleCoreCompatibility(
        core: CoreKind.mihomo,
        mode: TailscaleCoreSupportMode.mihomoOverlayNode,
        supported: true,
        titleZh: 'Mihomo 原生 Tailscale 节点 + 实时组网状态',
        titleEn: 'Mihomo Native Tailscale Node + Live Overlay',
        detailZh:
            'Mihomo 原生支持 type: tailscale 节点，可作为落地/出口节点接入策略组，并直接回传实时组网 IP、路由、在线对等节点与交互登录链接。',
        detailEn:
            'Mihomo natively runs type: tailscale proxy nodes inside groups and reports live Tailnet IPs, routes, peers, and interactive login URLs.',
      ),
      CoreKind.mihomoSmart => const TailscaleCoreCompatibility(
        core: CoreKind.mihomoSmart,
        mode: TailscaleCoreSupportMode.mihomoOverlayNode,
        supported: true,
        titleZh: 'Mihomo Smart 原生 Tailscale 节点',
        titleEn: 'Mihomo Smart Native Tailscale Node',
        detailZh:
            'Mihomo Smart 完整兼容 type: tailscale 代理节点，可与 Smart 策略组及分流规则配合使用。',
        detailEn:
            'Mihomo Smart supports native type: tailscale nodes alongside Smart proxy groups and routing rules.',
      ),
      CoreKind.singBox => const TailscaleCoreCompatibility(
        core: CoreKind.singBox,
        mode: TailscaleCoreSupportMode.singBoxEndpoint,
        supported: true,
        titleZh: 'sing-box 原生 Tailscale Endpoint',
        titleEn: 'sing-box Native Tailscale Endpoint',
        detailZh:
            'sing-box 1.12+ 原生支持 endpoints[].type = "tailscale" 与 MagicDNS（*.ts.net）。下方可一键复制对应 JSON 片段用于原生 JSON 配置模式。',
        detailEn:
            'sing-box 1.12+ natively supports endpoints[].type = "tailscale" and MagicDNS (*.ts.net). Copy the generated JSON snippet below for Native JSON mode.',
      ),
      CoreKind.xray => const TailscaleCoreCompatibility(
        core: CoreKind.xray,
        mode: TailscaleCoreSupportMode.unsupported,
        supported: false,
        titleZh: 'Xray-core 暂不支持原生 Tailscale',
        titleEn: 'Xray-core Does Not Support Native Tailscale',
        detailZh:
            'Xray-core 官方未内置 Tailscale 控制面与 WireGuard 组网模块。请切换至 Concord、Mihomo、Mihomo Smart 或 sing-box 使用 Tailscale 组网，VynBox 绝不会静默降级为直连。',
        detailEn:
            'Xray-core does not include a native Tailscale control plane. Switch to Concord, Mihomo, Mihomo Smart, or sing-box to use Tailscale without silent fallback.',
      ),
    };
  }

  /// Generates a Mihomo / Mihomo Smart compatible `type: tailscale` proxy map
  /// suitable for VynBox's `ProxyNode` / `nodesProvider`.
  Map<String, dynamic> toMihomoProxyMap({bool redactAuthKey = false}) {
    final map = <String, dynamic>{
      'name': nodeName.trim().isEmpty ? defaultNodeName : nodeName.trim(),
      'type': 'tailscale',
      'hostname': hostname.trim().isEmpty ? defaultHostname : hostname.trim(),
      'udp': udp,
      'accept-routes': acceptRoutes,
      'ephemeral': ephemeral,
    };
    if (hasAuthKey) {
      map['auth-key'] = redactAuthKey ? maskedAuthKey : authKey.trim();
    }
    if (hasCustomControlUrl) {
      map['control-url'] = controlUrl.trim();
    }
    if (exitNode.trim().isNotEmpty) {
      map['exit-node'] = exitNode.trim();
      map['exit-node-allow-lan-access'] = exitNodeAllowLanAccess;
    }
    return map;
  }

  /// Generates a Concord-compatible top-level `mesh.tailscale` map.
  Map<String, Object?> toConcordMeshMap({bool redactAuthKey = false}) {
    final ts = <String, Object?>{
      'enable': enabled,
      'hostname': hostname.trim().isEmpty ? defaultHostname : hostname.trim(),
      'accept-routes': acceptRoutes,
      'ephemeral': ephemeral,
      'magic-dns': magicDns,
    };
    if (hasAuthKey) {
      ts['auth-key'] = redactAuthKey ? maskedAuthKey : authKey.trim();
    }
    if (hasCustomControlUrl) {
      ts['control-url'] = controlUrl.trim();
    }
    if (exitNode.trim().isNotEmpty) {
      ts['exit-node'] = exitNode.trim();
      ts['exit-node-allow-lan-access'] = exitNodeAllowLanAccess;
    }
    return {'tailscale': ts};
  }

  /// Renders the Concord `mesh:` YAML snippet.
  String toConcordMeshYaml({bool redactAuthKey = true}) {
    return YamlSafeSerializer.encode({
      'mesh': toConcordMeshMap(redactAuthKey: redactAuthKey),
    });
  }

  /// Generates a sing-box 1.12+ native `endpoints` + optional `dns` JSON object.
  Map<String, Object?> toSingBoxEndpointMap({bool redactAuthKey = true}) {
    final endpoint = <String, Object?>{
      'type': 'tailscale',
      'tag': 'ts-ep',
      'hostname': hostname.trim().isEmpty ? defaultHostname : hostname.trim(),
      'ephemeral': ephemeral,
      'accept_routes': acceptRoutes,
    };
    if (hasAuthKey) {
      endpoint['auth_key'] = redactAuthKey ? maskedAuthKey : authKey.trim();
    }
    if (hasCustomControlUrl) {
      endpoint['control_url'] = controlUrl.trim();
    }
    if (exitNode.trim().isNotEmpty) {
      endpoint['exit_node'] = exitNode.trim();
      endpoint['exit_node_allow_lan_access'] = exitNodeAllowLanAccess;
    }
    final result = <String, Object?>{
      'endpoints': [endpoint],
    };
    if (magicDns) {
      result['dns'] = {
        'servers': [
          {
            'type': 'tailscale',
            'tag': 'ts-dns',
            'endpoint': 'ts-ep',
            'accept_default_resolvers': false,
          },
        ],
        'rules': [
          {
            'domain_suffix': ['.ts.net'],
            'server': 'ts-dns',
          },
        ],
      };
    }
    return result;
  }

  String toSingBoxEndpointJson({bool redactAuthKey = true}) {
    return const JsonEncoder.withIndent('  ').convert(
      toSingBoxEndpointMap(redactAuthKey: redactAuthKey),
    );
  }

  /// Renders a preview snippet tailored to [core] (always redacted by default).
  String previewSnippetFor(CoreKind core, {bool redactAuthKey = true}) {
    return switch (core) {
      CoreKind.concord => toConcordMeshYaml(redactAuthKey: redactAuthKey),
      CoreKind.mihomo || CoreKind.mihomoSmart => YamlSafeSerializer.encode({
        'proxies': [toMihomoProxyMap(redactAuthKey: redactAuthKey)],
      }),
      CoreKind.singBox => toSingBoxEndpointJson(redactAuthKey: redactAuthKey),
      CoreKind.xray =>
        '# Xray-core does not support native Tailscale.\n'
            '# Switch active core to Concord, Mihomo, Mihomo Smart, or sing-box.',
    };
  }

  /// Returns a safe map suitable for MCP JSON output (never includes raw [authKey]).
  Map<String, Object?> toSafePublicMap() => {
    'enabled': enabled,
    'nodeName': nodeName,
    'hostname': hostname,
    'authKeyConfigured': hasAuthKey,
    'authKeyPreview': maskedAuthKey,
    'controlUrl': hasCustomControlUrl ? controlUrl.trim() : 'https://controlplane.tailscale.com',
    'customControlServer': hasCustomControlUrl,
    'exitNode': exitNode.trim(),
    'exitNodeAllowLanAccess': exitNodeAllowLanAccess,
    'acceptRoutes': acceptRoutes,
    'ephemeral': ephemeral,
    'magicDns': magicDns,
    'udp': udp,
    'autoConnect': autoConnect,
  };

  VynBoxTailscaleConfig copyWith({
    bool? enabled,
    String? nodeName,
    String? hostname,
    String? authKey,
    String? controlUrl,
    String? exitNode,
    bool? exitNodeAllowLanAccess,
    bool? acceptRoutes,
    bool? ephemeral,
    bool? magicDns,
    bool? udp,
    bool? autoConnect,
  }) {
    return VynBoxTailscaleConfig(
      enabled: enabled ?? this.enabled,
      nodeName: nodeName ?? this.nodeName,
      hostname: hostname ?? this.hostname,
      authKey: authKey ?? this.authKey,
      controlUrl: controlUrl ?? this.controlUrl,
      exitNode: exitNode ?? this.exitNode,
      exitNodeAllowLanAccess:
          exitNodeAllowLanAccess ?? this.exitNodeAllowLanAccess,
      acceptRoutes: acceptRoutes ?? this.acceptRoutes,
      ephemeral: ephemeral ?? this.ephemeral,
      magicDns: magicDns ?? this.magicDns,
      udp: udp ?? this.udp,
      autoConnect: autoConnect ?? this.autoConnect,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'nodeName': nodeName,
    'hostname': hostname,
    'authKey': authKey,
    'controlUrl': controlUrl,
    'exitNode': exitNode,
    'exitNodeAllowLanAccess': exitNodeAllowLanAccess,
    'acceptRoutes': acceptRoutes,
    'ephemeral': ephemeral,
    'magicDns': magicDns,
    'udp': udp,
    'autoConnect': autoConnect,
  };

  factory VynBoxTailscaleConfig.fromJson(Map<String, Object?> json) {
    return VynBoxTailscaleConfig(
      enabled: json['enabled'] == true,
      nodeName: json['nodeName']?.toString().trim().isNotEmpty == true
          ? json['nodeName'].toString().trim()
          : defaultNodeName,
      hostname: json['hostname']?.toString().trim().isNotEmpty == true
          ? json['hostname'].toString().trim()
          : defaultHostname,
      authKey: json['authKey']?.toString() ?? '',
      controlUrl: json['controlUrl']?.toString() ?? '',
      exitNode: json['exitNode']?.toString() ?? '',
      exitNodeAllowLanAccess: json['exitNodeAllowLanAccess'] == true,
      acceptRoutes: json['acceptRoutes'] != false,
      ephemeral: json['ephemeral'] == true,
      magicDns: json['magicDns'] != false,
      udp: json['udp'] != false,
      autoConnect: json['autoConnect'] != false,
    );
  }
}
