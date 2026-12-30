import 'dart:async';
import 'dart:convert';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/features/network_diagnostics/network_diagnostics.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/dashboard/widgets/country_landmark_art.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Opens Entry Point #2: Single-node IP Quality & Chain Inspection sheet.
Future<void> showNodeIpQualitySheet(
  BuildContext context, {
  required String nodeName,
  String nodeType = '',
}) async {
  await showExtend(
    context,
    props: const ExtendProps(forceFull: true),
    builder: (_, type) => AdaptiveSheetScaffold(
      type: type,
      title: 'IP 质量检测 · $nodeName',
      body: NodeIpQualityView(nodeName: nodeName, nodeType: nodeType),
    ),
  );
}

/// Opens Batch Node IP Quality Detection & Side-by-Side Comparison sheet.
Future<void> showBatchNodeQualitySheet(
  BuildContext context, {
  required List<Proxy> proxies,
}) async {
  await showExtend(
    context,
    props: const ExtendProps(forceFull: true),
    builder: (_, type) => AdaptiveSheetScaffold(
      type: type,
      title: '批量节点 IP 质量检测与对比',
      body: BatchNodeQualityView(proxies: proxies),
    ),
  );
}

/// Reusable visual widget for Chain Proxy path (`本地网络 → 前置中转 → 最终落地 → 目标`).
class ChainProxyPathCard extends StatelessWidget {
  final ChainProxyInspectionReport report;
  final bool maskIp;

  const ChainProxyPathCard({
    super.key,
    required this.report,
    this.maskIp = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.account_tree_rounded, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    report.hasMultiHop
                        ? '链式代理路径与最终落地验证'
                        : '单跳代理链路与最终出口验证',
                    style: context.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  report.activeCore.displayName,
                  style: context.textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            if (report.warning != null && report.warning!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                report.warning!,
                style: context.textTheme.bodySmall?.copyWith(
                  color: scheme.tertiary,
                ),
              ),
            ],
            const SizedBox(height: 12),
            for (var i = 0; i < report.hops.length; i++) ...[
              _ChainHopRow(hop: report.hops[i], maskIp: maskIp),
              if (i < report.hops.length - 1)
                Padding(
                  padding: const EdgeInsets.only(left: 11, top: 2, bottom: 2),
                  child: Icon(
                    Icons.arrow_downward_rounded,
                    size: 15,
                    color: scheme.outline,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChainHopRow extends StatelessWidget {
  final ChainHopNode hop;
  final bool maskIp;

  const _ChainHopRow({required this.hop, required this.maskIp});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final verifiedIp = hop.verifiedExitIp;
    final ipText = verifiedIp != null && verifiedIp.isNotEmpty
        ? (maskIp ? maskIpAddress(verifiedIp) : verifiedIp)
        : null;
    final isVerified = !hop.isConfiguredPathOnly && ipText != null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Icon(
            isVerified
                ? Icons.verified_rounded
                : hop.isConfiguredPathOnly
                ? Icons.route_rounded
                : Icons.circle_outlined,
            size: 18,
            color: isVerified ? const Color(0xFF16A34A) : scheme.primary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    hop.role,
                    style: context.textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    hop.name,
                    style: context.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (hop.protocol.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        hop.protocol,
                        style: context.textTheme.labelSmall,
                      ),
                    ),
                  if (hop.isConfiguredPathOnly)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.tertiary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '配置路径',
                        style: context.textTheme.labelSmall?.copyWith(
                          color: scheme.tertiary,
                        ),
                      ),
                    ),
                ],
              ),
              if (ipText != null)
                Text(
                  '实测最终落地 IP: $ipText'
                  '${hop.countryCode != null && hop.countryCode!.isNotEmpty ? ' · ${countryCodeToFlagEmoji(hop.countryCode!)} ${hop.countryCode}' : ''}'
                  '${hop.isp != null && hop.isp!.isNotEmpty ? ' · ${hop.isp}' : ''}'
                  '${hop.latencyMs != null ? ' · ${hop.latencyMs}ms' : ''}',
                  style: context.textTheme.bodySmall?.copyWith(
                    color: const Color(0xFF16A34A),
                    fontWeight: FontWeight.w600,
                  ),
                )
              else if (hop.server.isNotEmpty || hop.note.isNotEmpty)
                Text(
                  [
                    if (hop.server.isNotEmpty) '配置目标: ${hop.server}',
                    if (hop.note.isNotEmpty) hop.note,
                  ].join(' · '),
                  style: context.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class NodeIpQualityView extends ConsumerStatefulWidget {
  final String nodeName;
  final String nodeType;

  const NodeIpQualityView({
    super.key,
    required this.nodeName,
    this.nodeType = '',
  });

  @override
  ConsumerState<NodeIpQualityView> createState() => _NodeIpQualityViewState();
}

class _NodeIpQualityViewState extends ConsumerState<NodeIpQualityView> {
  bool _running = false;
  CancelToken? _cancelToken;
  NodeQualityReport? _report;

  @override
  void initState() {
    super.initState();
    _report = ref.read(nodeQualityCacheProvider)[widget.nodeName];
    if (_report == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_runCheck());
      });
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _runCheck() async {
    if (_running) return;
    _cancelToken?.cancel();
    final token = _cancelToken = CancelToken();
    setState(() => _running = true);
    try {
      final res = await runSingleNodeQualityCheck(
        ref,
        nodeName: widget.nodeName,
        nodeType: widget.nodeType,
        cancelToken: token,
      );
      if (mounted && !token.isCancelled) {
        setState(() => _report = res);
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _copyReport(NodeQualityReport r, {required bool maskIp}) async {
    final p = r.profile;
    final payload = {
      'node': r.nodeName,
      'core': r.activeCore.displayName,
      'routeMode': r.routeMode.name,
      'avgLatencyMs': r.avgLatencyMs,
      'packetLossPercent': r.packetLossPercent,
      if (p != null) 'profile': p.toSummaryJson(maskIp: maskIp),
      'ai': [
        for (final a in r.aiChecks)
          {'name': a.name, 'accessible': a.accessible, 'status': a.statusText},
      ],
      'streaming': [
        for (final s in r.streamingChecks)
          {
            'name': s.name,
            'accessible': s.accessible,
            'status': s.statusText,
            'region': s.region,
          },
      ],
    };
    await Clipboard.setData(
      ClipboardData(text: const JsonEncoder.withIndent('  ').convert(payload)),
    );
    globalState.showNotifier('已复制节点检测报告（${maskIp ? '已脱敏' : '原始 IP'}）');
  }

  String _triBoolText(bool? v) => switch (v) {
    true => '是',
    false => '否',
    null => '未知',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final settings = ref.watch(diagnosticsSettingsProvider);
    final maskIp = settings.maskSensitiveIp;
    final r = _report;
    final p = r?.profile;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _running
                    ? () {
                        _cancelToken?.cancel();
                        setState(() => _running = false);
                      }
                    : () => unawaited(_runCheck()),
                icon: Icon(
                  _running ? Icons.stop_rounded : Icons.radar_rounded,
                  size: 18,
                ),
                label: Text(_running ? '取消检测' : '重新检测该节点'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.outlined(
              tooltip: '隐藏/显示 IP',
              onPressed: () =>
                  ref.read(diagnosticsSettingsProvider.notifier).toggleMaskIp(),
              icon: Icon(
                maskIp ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              ),
            ),
            if (r != null) ...[
              const SizedBox(width: 6),
              IconButton.outlined(
                tooltip: '复制报告 JSON',
                onPressed: () => unawaited(_copyReport(r, maskIp: maskIp)),
                icon: const Icon(Icons.copy_rounded),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (_running) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 10),
          Text(
            '正在通过独立通道探测出口 IP、风险属性、AI / 流媒体解锁与丢包率（不影响当前代理）…',
            style: context.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (r?.error != null) ...[
          Material(
            color: scheme.errorContainer.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                r!.error!,
                style: context.textTheme.bodySmall?.copyWith(
                  color: scheme.onErrorContainer,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (p != null) ...[
          SectionContainer(
            title: 'IP 归属与质量评估（${r!.activeCore.displayName} · ${p.dataSource}）',
            items: [
              ListItem(
                title: const Text('实际最终出口 IP'),
                trailing: Text(
                  '${countryCodeToFlagEmoji(p.countryCode)} ${p.displayIp(masked: maskIp)}',
                  style: context.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ListItem(
                title: const Text('IP 归属地'),
                trailing: Text(
                  p.locationText.isNotEmpty ? p.locationText : '未知',
                ),
              ),
              ListItem(
                title: const Text('ASN 与运营商'),
                trailing: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Text(
                    [p.asnLabel, p.isp].where((e) => e.isNotEmpty).join(' · ').isEmpty
                        ? '未知'
                        : [p.asnLabel, p.isp].where((e) => e.isNotEmpty).join(' · '),
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              ListItem(
                title: const Text('原生 IP / 广播 IP'),
                subtitle: p.registeredCountryCode != null
                    ? Text('地理: ${p.countryCode} · 注册国: ${p.registeredCountryCode}')
                    : const Text('无可靠注册国数据时诚实标为未知'),
                trailing: Text(p.broadcastKind.label(isZh: true)),
              ),
              ListItem(
                title: const Text('网络类型与静态 ISP 属性'),
                trailing: Text(
                  '${p.networkClass.label(isZh: true)} · 静态 ISP: ${_triBoolText(p.isStaticIsp)}',
                ),
              ),
              ListItem(
                title: const Text('风险评分 / 纯净度'),
                trailing: Text(
                  '风险 ${p.riskScore ?? '未知'} (${p.riskLevel.label(isZh: true)}) · 纯净 ${p.purityScore ?? '未知'}',
                ),
              ),
              ListItem(
                title: const Text('代理 / VPN / Tor / 住宅代理属性'),
                subtitle: Text(
                  'Proxy: ${_triBoolText(p.isProxy)} · VPN: ${_triBoolText(p.isVpn)} · Tor: ${_triBoolText(p.isTor)} · 住宅代理: ${_triBoolText(p.isResidentialProxy)}',
                ),
              ),
              ListItem(
                title: const Text('网络延迟与丢包率（4 次实测）'),
                trailing: Text(
                  '${r.avgLatencyMs != null ? '${r.avgLatencyMs}ms' : '超时'} · 丢包 ${r.packetLossPercent?.toStringAsFixed(0) ?? '未知'}%',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (r?.chainReport != null) ...[
          ChainProxyPathCard(report: r!.chainReport!, maskIp: maskIp),
          const SizedBox(height: 12),
        ],
        if (r != null && r.aiChecks.isNotEmpty) ...[
          SectionContainer(
            title: 'AI 服务可访问性实测',
            items: [
              for (final item in r.aiChecks)
                ListItem(
                  leading: Icon(
                    item.accessible == true
                        ? Icons.check_circle_rounded
                        : item.accessible == false
                        ? Icons.cancel_rounded
                        : Icons.help_outline_rounded,
                    color: item.accessible == true
                        ? const Color(0xFF16A34A)
                        : item.accessible == false
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                  ),
                  title: Text(item.name),
                  subtitle: item.detail.isNotEmpty ? Text(item.detail) : null,
                  trailing: Text(
                    '${item.statusText}${item.latencyMs != null ? ' · ${item.latencyMs}ms' : ''}',
                    style: context.textTheme.labelSmall,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (r != null && r.streamingChecks.isNotEmpty)
          SectionContainer(
            title: '流媒体可访问性实测',
            items: [
              for (final item in r.streamingChecks)
                ListItem(
                  leading: Icon(
                    item.accessible == true
                        ? Icons.check_circle_rounded
                        : item.accessible == false
                        ? Icons.block_rounded
                        : Icons.help_outline_rounded,
                    color: item.accessible == true
                        ? const Color(0xFF16A34A)
                        : item.accessible == false
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                  ),
                  title: Text(item.name),
                  subtitle: item.region.isNotEmpty
                      ? Text('识别区域: ${item.region}')
                      : null,
                  trailing: Text(
                    '${item.statusText}${item.latencyMs != null ? ' · ${item.latencyMs}ms' : ''}',
                    style: context.textTheme.labelSmall,
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class BatchNodeQualityView extends ConsumerStatefulWidget {
  final List<Proxy> proxies;

  const BatchNodeQualityView({super.key, required this.proxies});

  @override
  ConsumerState<BatchNodeQualityView> createState() =>
      _BatchNodeQualityViewState();
}

class _BatchNodeQualityViewState extends ConsumerState<BatchNodeQualityView> {
  final Set<String> _selected = {};
  bool _running = false;
  int _doneCount = 0;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    for (final p in widget.proxies.take(6)) {
      _selected.add(p.name);
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _runBatch() async {
    if (_running || _selected.isEmpty) return;
    _cancelToken?.cancel();
    final token = _cancelToken = CancelToken();
    final targets = widget.proxies
        .where((p) => _selected.contains(p.name))
        .toList(growable: false);
    setState(() {
      _running = true;
      _doneCount = 0;
    });

    // Concurrency-limited worker pool (max 3 concurrent isolated probes).
    var nextIndex = 0;
    Future<void> worker() async {
      while (!token.isCancelled) {
        final idx = nextIndex++;
        if (idx >= targets.length) break;
        final proxy = targets[idx];
        await runSingleNodeQualityCheck(
          ref,
          nodeName: proxy.name,
          nodeType: proxy.type,
          includeAi: true,
          includeStreaming: false,
          cancelToken: token,
        );
        if (mounted && !token.isCancelled) {
          setState(() => _doneCount++);
        }
      }
    }

    try {
      await Future.wait([worker(), worker(), worker()]);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final cache = ref.watch(nodeQualityCacheProvider);
    final maskIp = ref.watch(diagnosticsSettingsProvider).maskSensitiveIp;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _running
                    ? () {
                        _cancelToken?.cancel();
                        setState(() => _running = false);
                      }
                    : (_selected.isEmpty ? null : () => unawaited(_runBatch())),
                icon: Icon(
                  _running ? Icons.stop_rounded : Icons.play_arrow_rounded,
                ),
                label: Text(
                  _running
                      ? '检测中 ($_doneCount/${_selected.length}) · 点击取消'
                      : '批量检测选中节点 (${_selected.length})',
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: _running
                  ? null
                  : () {
                      setState(() {
                        if (_selected.length == widget.proxies.length) {
                          _selected.clear();
                        } else {
                          _selected
                            ..clear()
                            ..addAll(widget.proxies.map((p) => p.name));
                        }
                      });
                    },
              child: Text(
                _selected.length == widget.proxies.length ? '清空' : '全选',
              ),
            ),
          ],
        ),
        if (_running) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: _selected.isEmpty ? null : _doneCount / _selected.length,
          ),
        ],
        const SizedBox(height: 12),
        SectionContainer(
          title: '节点检测与对比列表（并发上限 3，点击行查看完整报告）',
          items: [
            for (final proxy in widget.proxies)
              Builder(
                builder: (context) {
                  final report = cache[proxy.name];
                  final prof = report?.profile;
                  final subtitle = report == null
                      ? '${proxy.type} · 未检测'
                      : report.error != null
                      ? '受限/失败: ${report.error}'
                      : '${countryCodeToFlagEmoji(prof!.countryCode)} ${prof.displayIp(masked: maskIp)} · ${prof.broadcastKind.label(isZh: true)} · ${prof.networkClass.label(isZh: true)} · 风险 ${prof.riskScore ?? '未知'} · ${report.avgLatencyMs ?? '-'}ms';
                  return ListItem(
                    leading: Checkbox(
                      value: _selected.contains(proxy.name),
                      onChanged: _running
                          ? null
                          : (checked) {
                              setState(() {
                                if (checked == true) {
                                  _selected.add(proxy.name);
                                } else {
                                  _selected.remove(proxy.name);
                                }
                              });
                            },
                    ),
                    title: Text(proxy.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: report?.error != null
                          ? TextStyle(color: scheme.error)
                          : null,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => unawaited(
                      showNodeIpQualitySheet(
                        context,
                        nodeName: proxy.name,
                        nodeType: proxy.type,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ],
    );
  }
}
