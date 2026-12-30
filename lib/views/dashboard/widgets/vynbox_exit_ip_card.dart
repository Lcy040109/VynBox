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

/// Entry Point #1: Real-time Exit IP & Network Quality Card on the Home screen.
///
/// Displays public IP, country/region/city + flag, ISP, ASN, network type,
/// IPv4/IPv6 status, active core, current proxy node, final landing IP,
/// latency, hide-IP toggle, copy action, manual refresh, and a direct shortcut
/// to the full Network Diagnostics Center.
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

  Future<void> _handleRefresh(BuildContext context, WidgetRef ref) async {
    final settings = ref.read(diagnosticsSettingsProvider);
    if (!settings.privacyNoticeAccepted) {
      final isZh = Localizations.localeOf(context).languageCode == 'zh';
      final approved = await globalState.showCommonDialog<bool>(
        child: CommonDialog(
          title: isZh ? '网络检测隐私告知' : 'Diagnostics Privacy Notice',
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(isZh ? '取消' : 'Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(isZh ? '知悉并检测' : 'Continue'),
            ),
          ],
          child: Text(
            isZh
                ? '出口 IP 与质量检测会向您配置的检测服务（当前：${settings.serviceBaseUrl}）发起标准 HTTPS 探测请求，不会上传任何节点密码、订阅链接、私钥或认证凭据。\n\n默认不会在后台持续检测，仅在您手动刷新或自行开启定时检测时执行。'
                : 'Exit IP & quality checks send standard HTTPS requests to your configured diagnostics service (${settings.serviceBaseUrl}). No node passwords, subscription URLs, private keys, or credentials are ever uploaded.',
          ),
        ),
      );
      if (approved != true) return;
      await ref.read(diagnosticsSettingsProvider.notifier).acceptPrivacyNotice();
    }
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
    OneIpProfile profile, {
    required bool masked,
    required bool isZh,
  }) async {
    final ip = profile.displayIp(masked: masked);
    final lines = [
      'IP: $ip',
      if (profile.locationText.isNotEmpty) '地区: ${profile.locationText}',
      if (profile.isp.isNotEmpty) '运营商: ${profile.isp}',
      if (profile.asnLabel.isNotEmpty) 'ASN: ${profile.asnLabel}',
      '网络类型: ${profile.networkClass.label(isZh: isZh)} (${profile.broadcastKind.label(isZh: isZh)})',
      '内核: ${activeCore.displayName}',
      '节点: $activeNodeName',
      if (profile.riskScore != null) '风险评分: ${profile.riskScore}',
      if (profile.latencyMs != null) '延迟: ${profile.latencyMs}ms',
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    globalState.showNotifier(isZh ? '已复制出口信息' : 'Exit info copied');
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

    final flag = profile != null && profile.countryCode.length == 2
        ? countryCodeToFlagEmoji(profile.countryCode)
        : '🌐';
    final displayIp = profile != null
        ? profile.displayIp(masked: masked)
        : (exitState.isLoading
              ? (isZh ? '正在检测实时出口…' : 'Probing exit IP…')
              : (isZh ? '点击刷新检测出口 IP' : 'Tap refresh to probe exit IP'));
    final latency = profile?.latencyMs ?? nodeDelayMs;
    final hasChain = exitState.activeChain.length >= 4;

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
              // Top bar: flag + public IP + action icons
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
                        if (profile != null && profile.locationText.isNotEmpty)
                          Text(
                            profile.locationText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          )
                        else if (exitState.error != null)
                          Text(
                            exitState.error!,
                            maxLines: 1,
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
                    onPressed: () =>
                        ref.read(diagnosticsSettingsProvider.notifier).toggleMaskIp(),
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
                    tooltip: isZh ? '刷新出口检测' : 'Refresh exit check',
                    onPressed: exitState.isLoading
                        ? () => ref.read(homeExitCardProvider.notifier).cancel()
                        : () => unawaited(_handleRefresh(context, ref)),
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
              const SizedBox(height: 8),
              // Detail pills: ISP / ASN / Network Type / Native / IPv4 / IPv6 / Risk
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _Pill(
                    label: '${isZh ? '内核' : 'Core'}: ${activeCore.displayName}',
                    color: scheme.primary,
                  ),
                  _Pill(
                    label: '${isZh ? '节点' : 'Node'}: $activeNodeName',
                    color: scheme.secondary,
                  ),
                  if (profile != null) ...[
                    if (profile.asnLabel.isNotEmpty || profile.isp.isNotEmpty)
                      _Pill(
                        label: [
                          profile.asnLabel,
                          profile.isp,
                        ].where((s) => s.isNotEmpty).join(' · '),
                        color: scheme.onSurfaceVariant,
                      ),
                    _Pill(
                      label: profile.networkClass.label(isZh: isZh),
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
                      label:
                          'IPv4 ${profile.ipv4Address != null ? '✓' : '—'} · IPv6 ${profile.ipv6Address != null ? '✓' : '—'}',
                      color: scheme.onSurfaceVariant,
                    ),
                    if (profile.riskScore != null)
                      _Pill(
                        label:
                            '${isZh ? '风险' : 'Risk'} ${profile.riskScore} (${profile.riskLevel.label(isZh: isZh)})',
                        color: switch (profile.riskLevel) {
                          DiagnosticRiskLevel.low => const Color(0xFF16A34A),
                          DiagnosticRiskLevel.medium => const Color(0xFFD97706),
                          DiagnosticRiskLevel.high ||
                          DiagnosticRiskLevel.veryHigh => scheme.error,
                          DiagnosticRiskLevel.unknown => scheme.onSurfaceVariant,
                        },
                      ),
                    if (hasChain)
                      _Pill(
                        label:
                            '${isZh ? '最终落地' : 'Landing'}: ${profile.displayIp(masked: masked)}',
                        color: scheme.primary,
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
                            ? '打开完整网络检测中心（one-ip · DNS/WebRTC/AI/流媒体/链式检测）'
                            : 'Open Network Diagnostics Center (one-ip · DNS/AI/Streaming/Chain)',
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
