import 'package:flutter/foundation.dart';

import 'core_types.dart';

/// Logical grouping for rows in VynBox's multi-core capability matrix.
enum CoreMatrixCategory {
  protocols,
  transport,
  routing,
  platform,
}

/// Factual support status for a capability on a specific proxy core.
enum CoreMatrixSupportLevel {
  supported,
  variantSupported,
  nativeOnly,
  limited,
  unsupported,
  experimental,
}

/// One cell of the multi-core capability matrix.
@immutable
class CoreMatrixCell {
  final CoreMatrixSupportLevel level;
  final String noteEn;
  final String noteZh;

  const CoreMatrixCell(
    this.level, {
    required this.noteEn,
    required this.noteZh,
  });

  String localizedNote({required bool isChinese}) =>
      isChinese ? noteZh : noteEn;
}

/// One capability comparison row across all five VynBox cores.
@immutable
class CoreMatrixRow {
  final String id;
  final CoreMatrixCategory category;
  final String nameEn;
  final String nameZh;
  final Map<CoreKind, CoreMatrixCell> cells;

  const CoreMatrixRow({
    required this.id,
    required this.category,
    required this.nameEn,
    required this.nameZh,
    required this.cells,
  });

  String localizedName({required bool isChinese}) =>
      isChinese ? nameZh : nameEn;

  CoreMatrixCell cellFor(CoreKind kind) => cells[kind]!;
}

/// Authoritative offline multi-core capability matrix matching VynBox v1.0.3+.
///
/// Strictly distinguishes upstream native capabilities, VynBox unified YAML
/// auto-translation coverage, and platform/safety boundaries.
class CoreCapabilityMatrix {
  static const List<CoreMatrixRow> rows = [
    // --- Protocols & Tunnels ---
    CoreMatrixRow(
      id: 'socks',
      category: CoreMatrixCategory.protocols,
      nameEn: 'SOCKS4 / SOCKS5',
      nameZh: 'SOCKS4 / SOCKS5',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Native SOCKS5 support',
          noteZh: '原生支持 SOCKS5',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports SOCKS5 (plain)',
          noteZh: '统一转换支持 SOCKS5（不含 TLS）',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports SOCKS5 (plain)',
          noteZh: '统一转换支持 SOCKS5（不含 TLS）',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'http_proxy',
      category: CoreMatrixCategory.protocols,
      nameEn: 'HTTP / HTTPS Proxy',
      nameZh: 'HTTP / HTTPS 代理',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'HTTP & HTTPS supported',
          noteZh: '完整支持 HTTP / HTTPS',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports HTTP & HTTPS',
          noteZh: '统一转换支持 HTTP 与 HTTPS',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.limited,
          noteEn: 'Plain HTTP only in unified mode; blocks TLS downgrade',
          noteZh: '统一转换仅明文 HTTP，拒绝 TLS 静默降级',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'shadowsocks',
      category: CoreMatrixCategory.protocols,
      nameEn: 'Shadowsocks / SS-2022',
      nameZh: 'Shadowsocks / SS-2022',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Includes SIP003 plugins & SS-2022',
          noteZh: '支持 SIP003 插件与 SS-2022',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports plugin-free SS & SS-2022',
          noteZh: '统一转换支持无 plugin 的 SS / SS-2022',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports plugin-free SS & SS-2022',
          noteZh: '统一转换支持无 plugin 的 SS / SS-2022',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'vmess',
      category: CoreMatrixCategory.protocols,
      nameEn: 'VMess',
      nameZh: 'VMess',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Full VMess support',
          noteZh: '完整支持',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'TLS / WS / gRPC / HTTPUpgrade / H2',
          noteZh: '支持 TLS / WS / gRPC / HTTPUpgrade / H2',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'TLS / WS / gRPC / HTTPUpgrade / XHTTP',
          noteZh: '支持 TLS / WS / gRPC / HTTPUpgrade / XHTTP',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'vless',
      category: CoreMatrixCategory.protocols,
      nameEn: 'VLESS (Vision / REALITY)',
      nameZh: 'VLESS（Vision / REALITY）',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Supports Vision & REALITY',
          noteZh: '支持 Vision 与 REALITY',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports flow / REALITY / uTLS',
          noteZh: '统一转换支持 flow / REALITY / uTLS',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Primary protocol: Vision / REALITY / XHTTP',
          noteZh: '核心优势协议：Vision / REALITY / XHTTP',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'trojan',
      category: CoreMatrixCategory.protocols,
      nameEn: 'Trojan',
      nameZh: 'Trojan',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Full Trojan support',
          noteZh: '完整支持',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Enforces TLS with WS / gRPC / H2',
          noteZh: '强制 TLS，支持 WS / gRPC / H2',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Enforces TLS with WS / gRPC / XHTTP',
          noteZh: '强制 TLS，支持 WS / gRPC / XHTTP',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'hysteria2_tuic',
      category: CoreMatrixCategory.protocols,
      nameEn: 'Hysteria2 & TUIC',
      nameZh: 'Hysteria2 与 TUIC',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Supports Hysteria2 (obfs) & TUIC v5',
          noteZh: '支持 Hysteria2 混淆与 TUIC v5',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports both Hysteria2 & TUIC',
          noteZh: '统一转换均已支持 Hysteria2 与 TUIC',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'Not supported natively; skipped with explicit warning',
          noteZh: '原生不支持，统一转换时显式跳过并告警',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'wireguard',
      category: CoreMatrixCategory.protocols,
      nameEn: 'WireGuard / AnyTLS / SSH',
      nameZh: 'WireGuard / AnyTLS / SSH',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Supported in Mihomo YAML (also Mieru)',
          noteZh: 'Mihomo YAML 原生支持（另含 Mieru）',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.nativeOnly,
          noteEn: 'Native JSON supported; not auto-mapped from YAML',
          noteZh: '原生 JSON 支持，统一转换暂未自动映射',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.nativeOnly,
          noteEn: 'WireGuard via native JSON; no AnyTLS / SSH / Mieru',
          noteZh: 'WireGuard 须用原生 JSON；不支持 AnyTLS / SSH / Mieru',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),

    // --- Security & Transport ---
    CoreMatrixRow(
      id: 'tls_reality',
      category: CoreMatrixCategory.transport,
      nameEn: 'TLS / uTLS / REALITY',
      nameZh: 'TLS / uTLS / REALITY',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'SNI / ALPN / uTLS / REALITY / cert pinning',
          noteZh: '支持 SNI / ALPN / uTLS / REALITY / 证书固定',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Auto-maps uTLS & REALITY; blocks cert-pinning misuse',
          noteZh: '自动映射 uTLS 与 REALITY，拦截证书固定误转',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Auto-maps uTLS & REALITY; blocks cert-pinning misuse',
          noteZh: '自动映射 uTLS 与 REALITY，拦截证书固定误转',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'ws_grpc',
      category: CoreMatrixCategory.transport,
      nameEn: 'WS / gRPC / HTTPUpgrade',
      nameZh: 'WebSocket / gRPC / HTTPUpgrade',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Full transport support',
          noteZh: '完整支持',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Inherits Mihomo stack',
          noteZh: '继承 Mihomo 协议栈',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports WS / gRPC / HTTPUpgrade / H2',
          noteZh: '统一转换支持 WS / gRPC / HTTPUpgrade / H2',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Unified translation supports WS / gRPC / HTTPUpgrade',
          noteZh: '统一转换支持 WS / gRPC / HTTPUpgrade',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'xhttp',
      category: CoreMatrixCategory.transport,
      nameEn: 'XHTTP (SplitHTTP)',
      nameZh: 'XHTTP（SplitHTTP）',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Not guaranteed across unified presets',
          noteZh: '待实测，不作统一兼容保证',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Same as Mihomo',
          noteZh: '同 Mihomo',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'Rejected explicitly in unified translation',
          noteZh: '不支持，统一转换显式跳过',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Supported in both unified & native JSON modes',
          noteZh: '统一转换与原生模式均完整支持',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'Not verified',
          noteZh: '暂不支持',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'udp_quic',
      category: CoreMatrixCategory.transport,
      nameEn: 'UDP / QUIC Forwarding',
      nameZh: 'UDP / QUIC 转发',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Full desktop & Android TUN UDP support',
          noteZh: '桌面与 Android TUN 完整支持',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.limited,
          noteEn: 'Desktop full; Android blocks domain-policy UDP safely',
          noteZh: '桌面支持；Android 外部后端安全阻断无域名策略 UDP',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.limited,
          noteEn: 'Desktop full; Android blocks domain-policy UDP safely',
          noteZh: '桌面支持；Android 外部后端安全阻断无域名策略 UDP',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.limited,
          noteEn: 'Desktop full; Android blocks domain-policy UDP safely',
          noteZh: '桌面支持；Android 外部后端安全阻断无域名策略 UDP',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 experimental verification',
          noteZh: '阶段六实验验证',
        ),
      },
    ),

    // --- Routing & Config ---
    CoreMatrixRow(
      id: 'config_modes',
      category: CoreMatrixCategory.routing,
      nameEn: 'Unified & Native Config Modes',
      nameZh: '统一配置与原生配置双模式',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Runs Clash/Mihomo YAML directly',
          noteZh: '原生运行 Clash / Mihomo YAML',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Offline geodata-mode:false + ruleset/provider cache sync',
          noteZh: '强制离线 geodata-mode:false 并同步缓存目录',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Auto-translates YAML or runs validated native JSON',
          noteZh: '支持 YAML 自动转换与原生 JSON（check 预检）',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Auto-translates YAML or runs validated native JSON',
          noteZh: '支持 YAML 自动转换与原生 JSON（-test 预检）',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'Read-only until Phase 6',
          noteZh: '未开放（阶段六）',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'smart_group',
      category: CoreMatrixCategory.routing,
      nameEn: 'Smart Group (LightGBM)',
      nameZh: 'Smart 智能策略组（LightGBM）',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'Blocked in precheck; prompts switching to Mihomo Smart',
          noteZh: '预检拦截 type: smart 并提示切换 Smart 内核',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Native LightGBM smart strategy group',
          noteZh: '独有原生支持 LightGBM 智能策略组',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'Uses selector / urltest instead',
          noteZh: '不支持（使用 selector / urltest）',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'No Clash proxy-group semantics',
          noteZh: '不支持 Clash 策略组语法',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'Not supported',
          noteZh: '不支持',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'reject_guard',
      category: CoreMatrixCategory.routing,
      nameEn: 'REJECT Anti-Leak & Rule Providers',
      nameZh: 'REJECT 防泄漏门禁与规则集',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Full rule-providers & REJECT evaluation',
          noteZh: '完整支持外部规则集与 REJECT',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Syncs cached ruleset/providers + gate pause during switch',
          noteZh: '自动同步规则集缓存 + 切换期暂停转发防漏',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.limited,
          noteEn: 'Blocks unsafe REJECT->DIRECT leaks & resolving IP-CIDR REJECT',
          noteZh: '拦截 REJECT 漏直连与无 no-resolve IP 拒绝；完整规则集用原生 JSON',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.limited,
          noteEn: 'Blocks unsafe REJECT->DIRECT leaks & resolving IP-CIDR REJECT',
          noteZh: '拦截 REJECT 漏直连与无 no-resolve IP 拒绝；完整规则集用原生 JSON',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 verification',
          noteZh: '阶段六验证',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'chain_proxy',
      category: CoreMatrixCategory.routing,
      nameEn: 'Chained Proxy (dialer-proxy / detour)',
      nameZh: '链式代理（dialer-proxy / detour）',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Node-level dialer-proxy (rejects removed relay group)',
          noteZh: '支持节点级 dialer-proxy（拒绝已移除 relay 组）',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.variantSupported,
          noteEn: 'Same as Mihomo (visual editor in Phase 5)',
          noteZh: '同 Mihomo（阶段五提供可视化链式编辑器）',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.nativeOnly,
          noteEn: 'Native JSON detour supported; skipped in unified mode',
          noteZh: '原生 JSON 支持 detour，统一转换暂跳过',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.nativeOnly,
          noteEn: 'Native JSON dialerProxy supported; skipped in unified mode',
          noteZh: '原生 JSON 支持 dialerProxy，统一转换暂跳过',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Phase 6 verification',
          noteZh: '阶段六验证',
        ),
      },
    ),

    // --- Platform & Governance ---
    CoreMatrixRow(
      id: 'android_arm64',
      category: CoreMatrixCategory.platform,
      nameEn: 'Android ARM64 (Single-VPN)',
      nameZh: 'Android ARM64（单 VPN 统一接管）',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Built-in FFI/JNI + sole VpnService TUN owner',
          noteZh: '内建 FFI/JNI，唯一持有 VpnService TUN',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Bundled signed libsmart.so (16 KB aligned); real-device pending',
          noteZh: '随签名 APK 内置 libsmart.so（16 KB 对齐）；真机外网待测',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.limited,
          noteEn: 'Bundled libsingbox.so is 4 KB aligned; hidden on 16 KB devices',
          noteZh: '随 APK 内置 libsingbox.so（限 4 KB 页设备，16 KB 机型自动隐藏）',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Bundled signed libxray.so (16 KB aligned); real-device pending',
          noteZh: '随签名 APK 内置 libxray.so（16 KB 对齐）；真机外网待测',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'No official Android prebuilt binary',
          noteZh: '官方无 Android 预编译库',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'windows_openwrt',
      category: CoreMatrixCategory.platform,
      nameEn: 'Windows AMD64 & OpenWrt',
      nameZh: 'Windows AMD64 与 OpenWrt',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Built-in VynBoxCore + OpenWrt ARM64/AMD64 router package',
          noteZh: '内置 VynBoxCore + 已交付 OpenWrt ARM64/AMD64 轻量路由包',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Desktop independent binary import/verify/rollback',
          noteZh: 'Windows 支持独立导入、SHA-256 校验与回滚',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Desktop ExternalCoreRunner + loopback E2E verified',
          noteZh: 'Windows 独立进程运行，已通过本地回环零泄漏实测',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Desktop ExternalCoreRunner + loopback E2E verified',
          noteZh: 'Windows 独立进程运行，已通过本地回环零泄漏实测',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.experimental,
          noteEn: 'Desktop preview evaluated in Phase 6',
          noteZh: '阶段六评估',
        ),
      },
    ),
    CoreMatrixRow(
      id: 'lifecycle_safety',
      category: CoreMatrixCategory.platform,
      nameEn: 'SHA-256 / Lock / Rollback / Diagnostics',
      nameZh: '完整性校验、版本锁、回滚与诊断',
      cells: {
        CoreKind.mihomo: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'SHA-256 check, version lock, rollback, cold-start guard',
          noteZh: 'SHA-256 校验、版本锁定、历史回滚与冷启动防篡改',
        ),
        CoreKind.mihomoSmart: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Auto-rollback on failure + redacted precheck error passthrough',
          noteZh: '失败自动回滚 + 透传脱敏预检错误原因',
        ),
        CoreKind.singBox: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Precheck + loopback auth + child-process cleanup on exit',
          noteZh: '切核预检 + 端口握手认证 + 退出清子进程零残留',
        ),
        CoreKind.xray: CoreMatrixCell(
          CoreMatrixSupportLevel.supported,
          noteEn: 'Precheck + loopback auth + child-process cleanup on exit',
          noteZh: '切核预检 + 端口握手认证 + 退出清子进程零残留',
        ),
        CoreKind.concord: CoreMatrixCell(
          CoreMatrixSupportLevel.unsupported,
          noteEn: 'Locked read-only to protect core stability',
          noteZh: '只读锁定，禁止激活以保护主流程',
        ),
      },
    ),
  ];

  static List<CoreMatrixRow> rowsForCategory(CoreMatrixCategory? category) {
    if (category == null) return rows;
    return rows.where((r) => r.category == category).toList(growable: false);
  }
}
