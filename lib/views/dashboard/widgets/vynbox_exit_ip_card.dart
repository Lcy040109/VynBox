import 'dart:async';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/network_diagnostics/network_diagnostics.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/network_diagnostics.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'country_landmark_art.dart';

/// Entry Point #1: Real-time Actual Public Egress IP & Purity/Quality Card on Home.
///
/// Strictly reflects the device's verified actual public egress IP:
/// - Proxy stopped (even if a node is selected): shows verified local public IP.
/// - Proxy running & egress verified: shows verified proxy exit IP (+ final landing IP).
/// - Proxy failed / core rollback: clears stale proxy IP and shows actual fallback/offline state.
/// - Purity score, risk score, network type, and location are bound 1:1 to [profile.ip];
///   missing fields honestly display `未知` / `Unknown`.
class VynBoxExitIpCard extends ConsumerWidget {
  final CoreKind activeCore;
  final String activeNodeName;
  final int? nodeDelayMs;
  final bool compact;

  const VynBoxExitIpCard({
    super.key,
    required this.activeCore,
    required this.activeNodeName,
    this.nodeDelayMs,
    this.compact = false,
  });

  Future<void> _handleRefresh(WidgetRef ref) async {
    await ref.read(homeExitCardProvider.notifier).refresh(force: true);
  }

  void _openDiagnosticsCenter(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    showExtend(
      context,
      props: const ExtendProps(forceFull: true),
      builder: (_, type) => AdaptiveSheetScaffold(
        type: type,
        title: isZh ? '网络检测中心' : 'Network Diagnostics Center',
        body: const NetworkDiagnosticsView(),
      ),
    );
  }

  Future<void> _copySummary(
    BuildContext context,
    HomeExitCardState exitState,
    OneIpProfile profile, {
    required bool masked,
    required bool isZh,
  }) async {
    final ip = profile.displayIp(masked: masked);
    final unknown = isZh ? '未知' : 'Unknown';
    final lines = [
      '${isZh ? '出口状态' : 'Egress Mode'}: ${exitState.actualMode.label(isZh: isZh)}',
      'IP: $ip',
      '${isZh ? '归属地' : 'Location'}: ${profile.locationText.isNotEmpty ? profile.locationText : unknown}',
      '${isZh ? '运营商' : 'ISP'}: ${profile.isp.isNotEmpty ? profile.isp : unknown}',
      'ASN: ${profile.asnLabel.isNotEmpty ? profile.asnLabel : unknown}',
      '${isZh ? '网络类型' : 'Network Type'}: ${profile.networkClass.label(isZh: isZh)} (${profile.broadcastKind.label(isZh: isZh)})',
      '${isZh ? '纯净度' : 'Purity'}: ${profile.purityScore != null ? '${profile.purityScore}' : unknown}',
      '${isZh ? '风险评分' : 'Risk Score'}: ${profile.riskScore != null ? '${profile.riskScore} (${profile.riskLevel.label(isZh: isZh)})' : unknown}',
      if (exitState.isVerifiedProxy) ...[
        '${isZh ? '内核' : 'Core'}: ${exitState.verifiedCoreName ?? activeCore.displayName}',
        if ((exitState.verifiedNodeName ?? '').isNotEmpty)
          '${isZh ? '实际节点' : 'Verified Node'}: ${exitState.verifiedNodeName}',
      ] else
        '${isZh ? '实际路径' : 'Actual Path'}: ${isZh ? '本地网络直连' : 'Local Network Direct'}',
      if (profile.latencyMs != null) '${isZh ? '探测延迟' : 'Probe RTT'}: ${profile.latencyMs}ms',
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    globalState.showNotifier(isZh ? '已复制实际出口信息' : 'Actual exit info copied');
  }

  Color _modeBadgeColor(ActualEgressMode mode, ColorScheme scheme) {
    return switch (mode) {
      ActualEgressMode.verifiedProxy => const Color(0xFF16A34A),
      ActualEgressMode.localDirect => scheme.primary,
      ActualEgressMode.proxyFallbackLocal => const Color(0xFFD97706),
      ActualEgressMode.networkOffline => scheme.error,
    };
  }

  Color _purityColor(int? score, ColorScheme scheme) {
    if (score == null) return scheme.onSurfaceVariant;
    if (score >= 75) return const Color(0xFF16A34A);
    if (score >= 50) return const Color(0xFFD97706);
    return scheme.error;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final exitState = ref.watch(homeExitCardProvider);
    final settings = ref.watch(diagnosticsSettingsProvider);
    final profile = exitState.profile;
    final masked = settings.maskSensitiveIp;
    final unknown = isZh ? '未知' : 'Unknown';

    final flag = profile != null && profile.countryCode.length == 2
        ? countryCodeToFlagEmoji(profile.countryCode)
        : '🌐';
    final displayIp = profile != null
        ? profile.displayIp(masked: masked)
        : (exitState.isLoading
              ? (isZh ? '正在检测当前实际公网出口…' : 'Probing actual public exit IP…')
              : (exitState.actualMode == ActualEgressMode.networkOffline
                    ? (isZh ? '当前网络不可达' : 'Network unreachable')
                    : (isZh ? '点击刷新检测实际出口 IP' : 'Tap refresh to probe exit IP')));
    final latency = profile?.latencyMs;
    final hasChain = exitState.isVerifiedProxy && exitState.activeChain.length >= 4;
    final modeColor = _modeBadgeColor(exitState.actualMode, scheme);
    final serviceHost = Uri.tryParse(settings.serviceBaseUrl)?.host ?? settings.serviceBaseUrl;

    return Material(
      color: scheme.surfaceContainerHighest.withValues(
        alpha: isDark ? 0.36 : 0.52,
      ),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _openDiagnosticsCenter(context),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            14,
            compact ? 10 : 12,
            10,
            compact ? 10 : 12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Authoritative actual egress status badge row
              Row(
                children: [
                  _Pill(
                    label: exitState.actualMode.label(isZh: isZh),
                    color: modeColor,
                  ),
                  if (exitState.isLoading) ...[
                    const SizedBox(width: 6),
                    Text(
                      isZh ? '核验中…' : 'Verifying…',
                      style: context.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (profile != null)
                    Text(
                      '${profile.checkedAt.hour.toString().padLeft(2, '0')}:${profile.checkedAt.minute.toString().padLeft(2, '0')}:${profile.checkedAt.second.toString().padLeft(2, '0')}',
                      style: context.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              // Main bar: flag + public IP + action icons
              Row(
                children: [
                  Text(flag, style: const TextStyle(fontSize: 20)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                displayIp,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            if (latency != null && latency > 0) ...[
                              const SizedBox(width: 6),
                              _Pill(
                                label: '${latency}ms',
                                color: latency < 150
                                    ? const Color(0xFF16A34A)
                                    : latency < 350
                                    ? const Color(0xFFD97706)
                                    : scheme.error,
                              ),
                            ],
                          ],
                        ),
                        if (profile != null)
                          Text(
                            profile.locationText.isNotEmpty
                                ? profile.locationText
                                : '${isZh ? '归属地' : 'Location'}: $unknown',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          )
                        else if (exitState.error != null)
                          Text(
                            exitState.error!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodySmall?.copyWith(
                              color: scheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 17,
                    tooltip: isZh ? '隐藏/显示 IP' : 'Mask IP',
                    onPressed: () => ref
                        .read(diagnosticsSettingsProvider.notifier)
                        .toggleMaskIp(),
                    icon: Icon(
                      masked
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                  if (profile != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 17,
                      tooltip: isZh ? '复制出口信息' : 'Copy exit info',
                      onPressed: () => unawaited(
                        _copySummary(
                          context,
                          exitState,
                          profile,
                          masked: masked,
                          isZh: isZh,
                        ),
                      ),
                      icon: const Icon(Icons.copy_rounded),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    tooltip: isZh ? '刷新实际出口检测' : 'Refresh actual exit check',
                    onPressed: exitState.isLoading
                        ? () => ref.read(homeExitCardProvider.notifier).cancel()
                        : () => unawaited(_handleRefresh(ref)),
                    icon: exitState.isLoading
                        ? SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.primary,
                            ),
                          )
                        : const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              if (exitState.statusNotice != null &&
                  exitState.statusNotice!.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  exitState.statusNotice!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.labelSmall?.copyWith(
                    color: exitState.actualMode == ActualEgressMode.networkOffline
                        ? scheme.error
                        : const Color(0xFFD97706),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (exitState.chainWarning != null &&
                  exitState.chainWarning!.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  exitState.chainWarning!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.labelSmall?.copyWith(
                    color: const Color(0xFFD97706),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              // Detail pills: Actual path / Core / ISP / ASN / Network Type / Purity / Risk / Landing
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (exitState.isVerifiedProxy) ...[
                    _Pill(
                      label:
                          '${isZh ? '内核' : 'Core'}: ${exitState.verifiedCoreName ?? activeCore.displayName}',
                      color: scheme.primary,
                    ),
                    if ((exitState.verifiedNodeName ?? '').isNotEmpty)
                      _Pill(
                        label:
                            '${isZh ? '实际节点' : 'Node'}: ${exitState.verifiedNodeName}',
                        color: scheme.secondary,
                      ),
                  ] else
                    _Pill(
                      label: isZh
                          ? '实际路径: 本地网络直连'
                          : 'Actual Path: Local Direct',
                      color: scheme.onSurfaceVariant,
                    ),
                  if (profile != null) ...[
                    _Pill(
                      label: (profile.asnLabel.isNotEmpty || profile.isp.isNotEmpty)
                          ? [
                              profile.asnLabel,
                              profile.isp,
                            ].where((s) => s.isNotEmpty).join(' · ')
                          : '${isZh ? '运营商' : 'ISP'}: $unknown',
                      color: scheme.onSurfaceVariant,
                    ),
                    _Pill(
                      label:
                          '${isZh ? '类型' : 'Type'}: ${profile.networkClass.label(isZh: isZh)}',
                      color: scheme.tertiary,
                    ),
                    if (profile.broadcastKind != IpBroadcastKind.unknown)
                      _Pill(
                        label: profile.broadcastKind.label(isZh: isZh),
                        color: profile.broadcastKind == IpBroadcastKind.nativeIp
                            ? const Color(0xFF16A34A)
                            : const Color(0xFFD97706),
                      ),
                    _Pill(
                      label: profile.purityScore != null
                          ? '${isZh ? '纯净度' : 'Purity'} ${profile.purityScore}'
                          : '${isZh ? '纯净度' : 'Purity'}: $unknown',
                      color: _purityColor(profile.purityScore, scheme),
                    ),
                    _Pill(
                      label: profile.riskScore != null
                          ? '${isZh ? '风险' : 'Risk'} ${profile.riskScore} (${profile.riskLevel.label(isZh: isZh)})'
                          : '${isZh ? '风险评分' : 'Risk'}: $unknown',
                      color: switch (profile.riskLevel) {
                        DiagnosticRiskLevel.low => const Color(0xFF16A34A),
                        DiagnosticRiskLevel.medium => const Color(0xFFD97706),
                        DiagnosticRiskLevel.high ||
                        DiagnosticRiskLevel.veryHigh => scheme.error,
                        DiagnosticRiskLevel.unknown => scheme.onSurfaceVariant,
                      },
                    ),
                    _Pill(
                      label:
                          'IPv4 ${profile.ipv4Address != null ? '✓' : '—'} · IPv6 ${profile.ipv6Address != null ? '✓' : '—'}',
                      color: scheme.onSurfaceVariant,
                    ),
                    if (hasChain)
                      _Pill(
                        label:
                            '${isZh ? '最终落地' : 'Landing'}: ${profile.displayIp(masked: masked)}',
                        color: const Color(0xFF16A34A),
                      ),
                  ],
                ],
              ),
              if (!compact) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.radar_rounded,
                      size: 14,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        isZh
                            ? '检测源: $serviceHost · 打开完整网络检测中心'
                            : 'Source: $serviceHost · Open Diagnostics Center',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: scheme.primary,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;

  const _Pill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
