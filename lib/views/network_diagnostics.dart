import 'dart:async';
import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bett_box/features/phase5/network_diagnostics.dart';

Future<(String? path, String? yaml)> _readCurrentProfileFile(
  WidgetRef ref,
) async {
  final profileId = ref.read(currentProfileIdProvider);
  if (profileId == null || profileId.isEmpty) return (null, null);
  final path = await appPath.getProfilePath(profileId);
  final file = File(path);
  if (!await file.exists()) return (path, null);
  return (path, await file.readAsString());
}

class NetworkDiagnosticsView extends ConsumerStatefulWidget {
  const NetworkDiagnosticsView({super.key});

  @override
  ConsumerState<NetworkDiagnosticsView> createState() =>
      _NetworkDiagnosticsViewState();
}

class _NetworkDiagnosticsViewState
    extends ConsumerState<NetworkDiagnosticsView> {
  List<DiagCheckItem> _items = const [];
  bool _running = false;
  final _dnsCtrl = TextEditingController(text: 'www.gstatic.com');
  final _tcpHostCtrl = TextEditingController(text: '1.1.1.1');
  final _tcpPortCtrl = TextEditingController(text: '443');

  @override
  void dispose() {
    _dnsCtrl.dispose();
    _tcpHostCtrl.dispose();
    _tcpPortCtrl.dispose();
    super.dispose();
  }

  Future<void> _runAll() async {
    if (_running) return;
    setState(() {
      _running = true;
      _items = const [];
    });
    try {
      final coreState = ref.read(coreManagerProvider);
      final mixedPort = ref.read(patchClashConfigProvider).mixedPort;
      final (_, yaml) = await _readCurrentProfileFile(ref);

      final results = <DiagCheckItem>[
        NetworkDiagnosticsEngine.checkProfileSafety(
          yaml,
          activeCore: coreState.activeCore,
          configMode: coreState.configMode,
        ),
        await NetworkDiagnosticsEngine.checkLocalProxyPort(mixedPort),
        await NetworkDiagnosticsEngine.checkDnsResolution(_dnsCtrl.text.trim()),
        await NetworkDiagnosticsEngine.checkTcpEndpoint(
          _tcpHostCtrl.text.trim(),
          int.tryParse(_tcpPortCtrl.text.trim()) ?? 443,
        ),
        await NetworkDiagnosticsEngine.checkHttpThroughLocalProxy(
          proxyPort: mixedPort,
          targetUri: Uri.parse('http://www.gstatic.com/generate_204'),
        ),
      ];
      if (mounted) setState(() => _items = results);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  IconData _statusIcon(DiagStatus s) => switch (s) {
    DiagStatus.pass => Icons.check_circle_rounded,
    DiagStatus.warn => Icons.warning_amber_rounded,
    DiagStatus.fail => Icons.cancel_rounded,
    DiagStatus.skipped => Icons.remove_circle_outline_rounded,
  };

  Color _statusColor(BuildContext ctx, DiagStatus s) => switch (s) {
    DiagStatus.pass => ctx.colorScheme.primary,
    DiagStatus.warn => ctx.colorScheme.tertiary,
    DiagStatus.fail => ctx.colorScheme.error,
    DiagStatus.skipped => ctx.colorScheme.onSurfaceVariant,
  };

  @override
  Widget build(BuildContext context) {
    return ScrollEdgeRise(
      builder: (context, rise) => ListView(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12 + rise,
          bottom: 28 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          SectionContainer(
            title: '探测参数（全真实网络/本机探测，无模拟数据）',
            items: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Column(
                  children: [
                    TextField(
                      controller: _dnsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'DNS 解析目标域名',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _tcpHostCtrl,
                            decoration: const InputDecoration(
                              labelText: 'TCP 目标主机',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _tcpPortCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '端口',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _running ? null : () => unawaited(_runAll()),
                        icon: const AppIcon(
                          Icons.troubleshoot_rounded,
                          size: 18,
                        ),
                        label: Text(_running ? '正在执行真实诊断…' : '运行全套网络与配置安全诊断'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_items.isNotEmpty) ...[
            const SizedBox(height: 12),
            SectionContainer(
              title: '实测诊断报告',
              items: [
                for (final item in _items)
                  ListItem(
                    leading: AppIcon(
                      _statusIcon(item.status),
                      color: _statusColor(context, item.status),
                    ),
                    title: Text(item.title),
                    subtitle: Text(
                      item.detail.isNotEmpty
                          ? '${item.summary}\n${item.detail}'
                          : item.summary,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
