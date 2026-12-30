import 'dart:async';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/phase5/chain_proxy_engine.dart';
import 'package:bett_box/models/models.dart';

import 'diagnostics_models.dart';

/// Honest capability matrix for how each of VynBox's 5 proxy cores supports
/// diagnostic route modes. Never fakes isolated per-node support on cores that
/// do not expose a side-channel multiplexer.
class CoreDiagnosticsCapability {
  final CoreKind core;
  final bool supportsLocalDirect;
  final bool supportsCurrentProxy;
  final bool supportsIsolatedNodeProbe;
  final bool supportsPolicyGroupProbe;
  final bool supportsChainFinalExitProbe;
  final String isolatedNodeNoteZh;
  final String isolatedNodeNoteEn;

  const CoreDiagnosticsCapability({
    required this.core,
    required this.supportsLocalDirect,
    required this.supportsCurrentProxy,
    required this.supportsIsolatedNodeProbe,
    required this.supportsPolicyGroupProbe,
    required this.supportsChainFinalExitProbe,
    required this.isolatedNodeNoteZh,
    required this.isolatedNodeNoteEn,
  });

  bool supportsMode(DiagnosticRouteMode mode) => switch (mode) {
    DiagnosticRouteMode.localDirect => supportsLocalDirect,
    DiagnosticRouteMode.currentProxy => supportsCurrentProxy,
    DiagnosticRouteMode.specificNode => supportsIsolatedNodeProbe,
    DiagnosticRouteMode.specificGroup => supportsPolicyGroupProbe,
    DiagnosticRouteMode.chainProxy => supportsChainFinalExitProbe,
  };

  static CoreDiagnosticsCapability forCore(CoreKind core) => switch (core) {
    CoreKind.concord => const CoreDiagnosticsCapability(
      core: CoreKind.concord,
      supportsLocalDirect: true,
      supportsCurrentProxy: true,
      supportsIsolatedNodeProbe: false,
      supportsPolicyGroupProbe: true,
      supportsChainFinalExitProbe: true,
      isolatedNodeNoteZh:
          'Concord 支持本地直连、当前代理、策略组及原生 dialer-proxy 链式落地实测；指定未选中节点的隔离探测需当前节点为选中出口，或切至 Mihomo / Mihomo Smart 执行批量隔离探测。',
      isolatedNodeNoteEn:
          'Concord supports direct, current proxy, active policy group, and native dialer-proxy landing verification. Isolated probing of unselected nodes requires switching to Mihomo / Mihomo Smart.',
    ),
    CoreKind.mihomo => const CoreDiagnosticsCapability(
      core: CoreKind.mihomo,
      supportsLocalDirect: true,
      supportsCurrentProxy: true,
      supportsIsolatedNodeProbe: true,
      supportsPolicyGroupProbe: true,
      supportsChainFinalExitProbe: true,
      isolatedNodeNoteZh:
          'Mihomo 完整支持本地直连、当前代理、独立临时代理单节点/批量隔离检测（不影响现有连接）与 dialer-proxy 链式最终落地验证。',
      isolatedNodeNoteEn:
          'Mihomo supports direct, current proxy, isolated per-node/batch probing via tool proxy (zero disruption), and dialer-proxy landing verification.',
    ),
    CoreKind.mihomoSmart => const CoreDiagnosticsCapability(
      core: CoreKind.mihomoSmart,
      supportsLocalDirect: true,
      supportsCurrentProxy: true,
      supportsIsolatedNodeProbe: true,
      supportsPolicyGroupProbe: true,
      supportsChainFinalExitProbe: true,
      isolatedNodeNoteZh:
          'Mihomo Smart 完整支持本地直连、当前代理、独立临时代理隔离单节点/批量检测与 Smart / dialer-proxy 链式落地验证。',
      isolatedNodeNoteEn:
          'Mihomo Smart supports direct, current proxy, isolated per-node/batch probing, and Smart / dialer-proxy landing verification.',
    ),
    CoreKind.singBox => const CoreDiagnosticsCapability(
      core: CoreKind.singBox,
      supportsLocalDirect: true,
      supportsCurrentProxy: true,
      supportsIsolatedNodeProbe: false,
      supportsPolicyGroupProbe: false,
      supportsChainFinalExitProbe: true,
      isolatedNodeNoteZh:
          'sing-box 独立运行模式支持本地直连、当前代理及 detour 链式最终落地实测；不支持对未选中节点开设独立隔离探测通道。',
      isolatedNodeNoteEn:
          'Standalone sing-box supports direct, current proxy, and active detour landing verification; isolated unselected-node probing is unavailable.',
    ),
    CoreKind.xray => const CoreDiagnosticsCapability(
      core: CoreKind.xray,
      supportsLocalDirect: true,
      supportsCurrentProxy: true,
      supportsIsolatedNodeProbe: false,
      supportsPolicyGroupProbe: false,
      supportsChainFinalExitProbe: true,
      isolatedNodeNoteZh:
          'Xray-core 独立运行模式支持本地直连、当前代理及 proxySettings 链式最终落地实测；不支持对未选中节点开设独立隔离探测通道。',
      isolatedNodeNoteEn:
          'Standalone Xray-core supports direct, current proxy, and active proxySettings landing verification; isolated unselected-node probing is unavailable.',
    ),
  };
}

/// Active proxy routing lease for a diagnostic probe. Always call [dispose].
class DiagnosticRouteLease {
  final String proxyDirective; // 'DIRECT' or 'PROXY ...'
  final CoreKind activeCore;
  final DiagnosticRouteMode routeMode;
  final String routeLabel;
  final bool supported;
  final String? unsupportedReason;
  final Future<void> Function()? onDispose;

  const DiagnosticRouteLease({
    required this.proxyDirective,
    required this.activeCore,
    required this.routeMode,
    required this.routeLabel,
    this.supported = true,
    this.unsupportedReason,
    this.onDispose,
  });

  Future<void> dispose() async {
    final fn = onDispose;
    if (fn != null) {
      await fn();
    }
  }
}

/// Multi-core routing adapter & chain-path parser for VynBox diagnostics.
class CoreDiagnosticsAdapter {
  /// Acquires an honest HTTP proxy directive for the requested route mode
  /// without disturbing the user's active proxy connection.
  static Future<DiagnosticRouteLease> acquireRoute({
    required CoreKind activeCore,
    required bool coreRunning,
    required int mixedPort,
    required DiagnosticRouteMode mode,
    String? targetNodeName,
    String? targetGroupName,
    String? activeOutboundNodeName,
  }) async {
    final cap = CoreDiagnosticsCapability.forCore(activeCore);

    if (mode == DiagnosticRouteMode.localDirect) {
      return DiagnosticRouteLease(
        proxyDirective: 'DIRECT',
        activeCore: activeCore,
        routeMode: mode,
        routeLabel: '本地直连 (DIRECT)',
      );
    }

    if (!coreRunning) {
      return DiagnosticRouteLease(
        proxyDirective: 'DIRECT',
        activeCore: activeCore,
        routeMode: mode,
        routeLabel: mode.label(isZh: true),
        supported: false,
        unsupportedReason: '代理内核尚未启动，请先连接代理或切换为「本地直连」检测。',
      );
    }

    if (mode == DiagnosticRouteMode.currentProxy) {
      final label = (activeOutboundNodeName != null &&
              activeOutboundNodeName.isNotEmpty)
          ? '${activeCore.displayName} · $activeOutboundNodeName'
          : '${activeCore.displayName} (127.0.0.1:$mixedPort)';
      return DiagnosticRouteLease(
        proxyDirective: 'PROXY 127.0.0.1:$mixedPort',
        activeCore: activeCore,
        routeMode: mode,
        routeLabel: label,
      );
    }

    // Specific node, group, or chain landing node:
    final targetName = mode == DiagnosticRouteMode.specificGroup
        ? (targetGroupName ?? '').trim()
        : (targetNodeName ?? activeOutboundNodeName ?? '').trim();

    if (targetName.isEmpty) {
      return DiagnosticRouteLease(
        proxyDirective: 'PROXY 127.0.0.1:$mixedPort',
        activeCore: activeCore,
        routeMode: mode,
        routeLabel: '${activeCore.displayName} (127.0.0.1:$mixedPort)',
      );
    }

    // If probing the currently active outbound node, routing via the local
    // mixedPort is always real, accurate, and supported on all 5 cores!
    if (activeOutboundNodeName != null &&
        activeOutboundNodeName.isNotEmpty &&
        targetName == activeOutboundNodeName &&
        !cap.supportsIsolatedNodeProbe) {
      return DiagnosticRouteLease(
        proxyDirective: 'PROXY 127.0.0.1:$mixedPort',
        activeCore: activeCore,
        routeMode: mode,
        routeLabel: '${activeCore.displayName} · $targetName',
      );
    }

    // Mihomo / Mihomo Smart: use Clash tool proxy for true zero-disruption
    // isolated node / group / chain probing!
    if (cap.supportsIsolatedNodeProbe) {
      try {
        final port = await clashCore.startToolProxy();
        if (port > 0) {
          return DiagnosticRouteLease(
            proxyDirective: clashCore.toolProxyRoute(targetName, port),
            activeCore: activeCore,
            routeMode: mode,
            routeLabel: '${activeCore.displayName} · $targetName (隔离通道)',
            onDispose: () => clashCore.stopToolProxy(),
          );
        }
      } catch (_) {}
      // If Mihomo tool proxy failed on an active node, fall back honestly
      // only when target matches the active outbound.
      if (targetName == activeOutboundNodeName) {
        return DiagnosticRouteLease(
          proxyDirective: 'PROXY 127.0.0.1:$mixedPort',
          activeCore: activeCore,
          routeMode: mode,
          routeLabel: '${activeCore.displayName} · $targetName',
        );
      }
      return DiagnosticRouteLease(
        proxyDirective: 'DIRECT',
        activeCore: activeCore,
        routeMode: mode,
        routeLabel: targetName,
        supported: false,
        unsupportedReason: '无法为节点「$targetName」创建隔离探测代理端口，已停止以避免误测其他节点。',
      );
    }

    // Standalone cores (Concord / sing-box / Xray) when target != active node:
    // NEVER silently probe a different node! Report limitation honestly.
    return DiagnosticRouteLease(
      proxyDirective: 'DIRECT',
      activeCore: activeCore,
      routeMode: mode,
      routeLabel: targetName,
      supported: false,
      unsupportedReason:
          '当前运行内核 ${activeCore.displayName} 暂不支持对未选中节点「$targetName」开设独立隔离探测通道（避免影响现有连接或误测当前出口）。请先将该节点设为当前出口，或切换至 Mihomo / Mihomo Smart 进行隔离批量检测。',
    );
  }

  /// Parses the configured proxy chain (`dialer-proxy` / `detour`) for
  /// [landingNodeName] from the active YAML profile + VynBox node library.
  ///
  /// Intermediate hops are explicitly marked `isConfiguredPathOnly: true` so
  /// the UI never pretends they were independently probed.
  static List<ChainHopNode> buildConfiguredChain({
    required String landingNodeName,
    String? profileYaml,
    List<ProxyNode> libraryNodes = const [],
    String targetHost = 'ip.040130.xyz',
  }) {
    final parsedYamlNodes = (profileYaml != null && profileYaml.trim().isNotEmpty)
        ? ChainProxyEngine.parseProxies(profileYaml)
        : const <ChainNodeSummary>[];
    final byName = <String, ({String type, String server, String? dialer})>{};

    for (final n in parsedYamlNodes) {
      byName[n.name] = (
        type: n.type,
        server: '${n.server}:${n.port}',
        dialer: n.dialerProxy,
      );
    }
    for (final ln in libraryNodes) {
      final existing = byName[ln.name];
      final raw = ln.proxy;
      final dialer = raw['dialer-proxy']?.toString().trim();
      final server = raw['server']?.toString().trim() ?? '';
      final port = raw['port']?.toString().trim() ?? '';
      final serverPort = server.isNotEmpty
          ? (port.isNotEmpty ? '$server:$port' : server)
          : null;
      byName[ln.name] = (
        type: existing?.type ?? raw['type']?.toString() ?? 'Proxy',
        server: existing?.server ?? serverPort ?? '',
        dialer: (dialer != null && dialer.isNotEmpty) ? dialer : existing?.dialer,
      );
    }

    // Walk backwards from landing node following `dialer-proxy` (cycle-safe).
    final reverseChain = <String>[];
    final visited = <String>{};
    String? cursor = landingNodeName.trim();
    while (cursor != null && cursor.isNotEmpty && visited.add(cursor)) {
      reverseChain.add(cursor);
      cursor = byName[cursor]?.dialer?.trim();
      if (reverseChain.length >= 6) break;
    }
    final orderedNodes = reverseChain.reversed.toList(growable: false);

    final hops = <ChainHopNode>[
      const ChainHopNode(
        role: '本地网络',
        name: '本机设备',
        protocol: 'Local',
        isConfiguredPathOnly: false,
        note: '发起代理请求',
      ),
    ];

    for (var i = 0; i < orderedNodes.length; i++) {
      final name = orderedNodes[i];
      final meta = byName[name];
      final isLast = i == orderedNodes.length - 1;
      final role = orderedNodes.length == 1
          ? '最终落地节点'
          : i == 0
          ? '前置中转节点'
          : isLast
          ? '最终落地节点'
          : '中间节点 #$i';
      hops.add(
        ChainHopNode(
          role: role,
          name: name,
          protocol: (meta?.type ?? '').toUpperCase(),
          server: meta?.server ?? '',
          isConfiguredPathOnly: !isLast,
          note: isLast ? '实际公网出口（将通过真实请求验证）' : '配置路径（未独立探测）',
        ),
      );
    }

    hops.add(
      ChainHopNode(
        role: '目标网站',
        name: targetHost,
        protocol: 'HTTPS',
        isConfiguredPathOnly: false,
        note: '出口 IP 与质量检测终点',
      ),
    );
    return hops;
  }
}
