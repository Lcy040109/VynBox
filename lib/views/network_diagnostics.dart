import 'dart:async';
import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/network_diagnostics/network_diagnostics.dart';
import 'package:bett_box/features/phase5/network_diagnostics.dart';
import 'package:bett_box/pages/speed_test.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/dashboard/widgets/country_landmark_art.dart';
import 'package:bett_box/views/diagnostics/node_quality_sheet.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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

/// Entry Point #3: Full VynBox Network Diagnostics Center powered by
/// `https://ip.040130.xyz/` (one-ip) + native multi-core probes.
class NetworkDiagnosticsView extends ConsumerStatefulWidget {
  const NetworkDiagnosticsView({super.key});

  @override
  ConsumerState<NetworkDiagnosticsView> createState() =>
      _NetworkDiagnosticsViewState();
}

class _NetworkDiagnosticsViewState
    extends ConsumerState<NetworkDiagnosticsView> {
  int _tabIndex = 0;
  DiagnosticRouteMode _routeMode = DiagnosticRouteMode.currentProxy;
  String? _selectedNode;
  String? _selectedGroup;

  bool _runningAll = false;
  bool _runningSingle = false;
  String _progressLabel = '';
  CancelToken? _cancelToken;

  // Live results across all 18 modules + local safety
  OneIpProfile? _exitProfile;
  OneIpProfile? _customIpProfile;
  DualEgressComparison? _dualEgress;
  DnsLeakReport? _dnsLeak;
  Ipv6CheckReport? _ipv6Report;
  EnvironmentConsistencyReport? _envReport;
  List<ServiceReachabilityItem> _aiChecks = const [];
  List<ServiceReachabilityItem> _streamingChecks = const [];
  List<ServiceReachabilityItem> _siteChecks = const [];
  List<ThirdPartyServiceStatus> _serviceStatuses = const [];
  SpeedProbeReport? _speedReport;
  GlobalPingReport? _pingReport;
  WhoisAsnReport? _whoisReport;
  ChainProxyInspectionReport? _chainReport;
  List<DiagCheckItem> _localItems = const [];
  String? _lastError;

  final _ipQueryCtrl = TextEditingController();
  final _whoisQueryCtrl = TextEditingController(text: 'cloudflare.com');
  final _pingTargetCtrl = TextEditingController(text: '1.1.1.1');
  final _dnsCtrl = TextEditingController(text: 'www.gstatic.com');
  final _tcpHostCtrl = TextEditingController(text: '1.1.1.1');
  final _tcpPortCtrl = TextEditingController(text: '443');

  @override
  void initState() {
    super.initState();
    final running = ref.read(runTimeProvider) != null;
    _routeMode = running
        ? DiagnosticRouteMode.currentProxy
        : DiagnosticRouteMode.localDirect;
    final homeState = ref.read(homeExitCardProvider);
    if ((_routeMode == DiagnosticRouteMode.localDirect &&
            homeState.actualMode == ActualEgressMode.localDirect) ||
        (_routeMode == DiagnosticRouteMode.currentProxy &&
            homeState.actualMode == ActualEgressMode.verifiedProxy)) {
      _exitProfile = homeState.profile;
    }
  }

  /// Clears ALL prior route-scoped results and cache immediately upon switching
  /// route mode, node, or policy group, then triggers a fresh probe for the
  /// newly selected path without stopping or disturbing the running proxy.
  void _switchRouteSelection({
    DiagnosticRouteMode? nextMode,
    String? nextNode,
    String? nextGroup,
  }) {
    _cancelToken?.cancel();
    _cancelToken = null;
    oneIpDiagnosticsClient.clearCache();
    setState(() {
      if (nextMode != null) _routeMode = nextMode;
      if (nextNode != null) _selectedNode = nextNode;
      if (nextGroup != null) _selectedGroup = nextGroup;
      _runningAll = false;
      _runningSingle = false;
      _exitProfile = null;
      _dualEgress = null;
      _dnsLeak = null;
      _ipv6Report = null;
      _envReport = null;
      _aiChecks = const [];
      _streamingChecks = const [];
      _siteChecks = const [];
      _speedReport = null;
      _chainReport = null;
      _lastError = null;
      _progressLabel = '已切换检测路径，正在重新探测…';
    });
    unawaited(_probeSelectedRouteExitOnly());
  }

  Future<void> _probeSelectedRouteExitOnly() async {
    final token = _cancelToken = CancelToken();
    final settings = ref.read(diagnosticsSettingsProvider);
    final lease = await _acquireLease();
    if (lease == null || token.isCancelled || !mounted) {
      if (mounted) setState(() => _progressLabel = '');
      return;
    }
    setState(() {
      _runningSingle = true;
      _lastError = null;
      _progressLabel = '正在按「${lease.routeLabel}」重新核验公网出口…';
    });
    try {
      final profile = await oneIpDiagnosticsClient.fetchCurrentExit(
        baseUrl: settings.serviceBaseUrl,
        proxyDirective: lease.proxyDirective,
        directTransport: lease.directTransport,
        physicalInterfaceName: lease.physicalInterfaceName,
        coreKind: lease.activeCore,
        routeMode: lease.routeMode,
        routeLabel: lease.routeLabel,
        includeNetworkBgp: true,
        includeDualStack: true,
        forceRefresh: true,
        cancelToken: token,
      );
      if (token.isCancelled || !mounted) return;
      setState(() {
        _exitProfile = profile;
        _progressLabel = '已更新「${lease.routeLabel}」实际出口';
      });
    } on DioException catch (e) {
      if (e.type != DioExceptionType.cancel && mounted) {
        setState(() {
          _lastError = '检测失败（${lease.routeLabel}）：${e.message ?? e}';
          _progressLabel = '';
        });
      }
    } catch (e) {
      if (!token.isCancelled && mounted) {
        setState(() {
          _lastError = '检测失败（${lease.routeLabel}）：$e';
          _progressLabel = '';
        });
      }
    } finally {
      await lease.dispose();
      if (mounted && identical(_cancelToken, token)) {
        setState(() => _runningSingle = false);
      }
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _ipQueryCtrl.dispose();
    _whoisQueryCtrl.dispose();
    _pingTargetCtrl.dispose();
    _dnsCtrl.dispose();
    _tcpHostCtrl.dispose();
    _tcpPortCtrl.dispose();
    super.dispose();
  }

  Future<bool> _ensurePrivacyAccepted() async {
    final settings = ref.read(diagnosticsSettingsProvider);
    if (settings.privacyNoticeAccepted) return true;
    final ok = await globalState.showCommonDialog<bool>(
      child: CommonDialog(
        title: '网络检测隐私说明',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('暂不检测'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('知悉并继续'),
          ),
        ],
        child: Text(
          '网络检测中心将向检测服务（${settings.serviceBaseUrl}）及目标测试站点发起标准 HTTPS 探测请求，以测量出口 IP、质量风险、DNS/IPv6 与连通性。\n\nVynBox 绝不上传节点密码、订阅链接、私钥或认证凭据；默认不会在后台持续检测。',
        ),
      ),
    );
    if (ok == true) {
      await ref.read(diagnosticsSettingsProvider.notifier).acceptPrivacyNotice();
      return true;
    }
    return false;
  }

  bool _isTunOrVpnActive() {
    final running = ref.read(runTimeProvider) != null;
    if (!running) return false;
    if (system.isAndroid) {
      return ref.read(vpnSettingProvider).enable;
    }
    if (system.isIOS) return true;
    return ref.read(patchClashConfigProvider).tun.enable;
  }

  Future<DiagnosticRouteLease?> _acquireLease({
    DiagnosticRouteMode? overrideMode,
    bool showError = true,
  }) async {
    final coreState = ref.read(coreManagerProvider);
    final running = ref.read(runTimeProvider) != null;
    final mixedPort = ref.read(patchClashConfigProvider).mixedPort;
    final mainGroup = ref.read(currentMainGroupNameProvider);
    final activeNode = mainGroup != null
        ? ref.read(getProxyCardStateProvider(mainGroup)).proxyName
        : '';

    final lease = await CoreDiagnosticsAdapter.acquireRoute(
      activeCore: coreState.activeCore,
      coreRunning: running,
      mixedPort: mixedPort,
      mode: overrideMode ?? _routeMode,
      isTunOrVpnActive: _isTunOrVpnActive(),
      targetNodeName: _selectedNode ?? activeNode,
      targetGroupName: _selectedGroup ?? mainGroup,
      activeOutboundNodeName: activeNode,
    );
    if (!lease.supported) {
      if (showError && mounted) {
        setState(() => _lastError = lease.unsupportedReason);
      }
      await lease.dispose();
      return null;
    }
    return lease;
  }

  Future<DualEgressComparison> _runDualComparison({
    required DiagnosticRouteLease primaryLease,
    required DiagnosticsSettings settings,
    required CancelToken token,
  }) async {
    final running = ref.read(runTimeProvider) != null;
    final coreState = ref.read(coreManagerProvider);
    final mixedPort = ref.read(patchClashConfigProvider).mixedPort;
    final mainGroup = ref.read(currentMainGroupNameProvider);
    final activeNode = mainGroup != null
        ? ref.read(getProxyCardStateProvider(mainGroup)).proxyName
        : '';

    // Acquire a dedicated, isolated DIRECT lease (bypassing VPN/TUN!)
    final directLease = primaryLease.routeMode == DiagnosticRouteMode.localDirect
        ? primaryLease
        : await CoreDiagnosticsAdapter.acquireRoute(
            activeCore: coreState.activeCore,
            coreRunning: running,
            mixedPort: mixedPort,
            mode: DiagnosticRouteMode.localDirect,
            isTunOrVpnActive: _isTunOrVpnActive(),
          );
    final ownsDirectLease = !identical(directLease, primaryLease);
    try {
      final proxyEnabled = running &&
          ref.read(patchClashConfigProvider).mode != Mode.direct;
      final proxyDirective = primaryLease.routeMode != DiagnosticRouteMode.localDirect
          ? primaryLease.proxyDirective
          : (proxyEnabled && !system.isIOS
                ? 'PROXY 127.0.0.1:$mixedPort'
                : 'DIRECT');
      final proxyLabel = primaryLease.routeMode != DiagnosticRouteMode.localDirect
          ? primaryLease.routeLabel
          : (activeNode.isNotEmpty
                ? '${coreState.activeCore.displayName} · $activeNode'
                : coreState.activeCore.displayName);

      return await oneIpDiagnosticsClient.compareDirectVsProxy(
        baseUrl: settings.serviceBaseUrl,
        proxyDirective: proxyDirective,
        proxyEnabled: proxyEnabled && !system.isIOS,
        directProxyDirective: directLease.proxyDirective,
        directTransport: directLease.directTransport,
        directPhysicalInterface: directLease.physicalInterfaceName,
        directUnavailableReason:
            directLease.supported ? null : directLease.unsupportedReason,
        coreKind: coreState.activeCore,
        routeLabel: proxyLabel,
        cancelToken: token,
      );
    } finally {
      if (ownsDirectLease) {
        await directLease.dispose();
      }
    }
  }

  void _cancelActive() {
    _cancelToken?.cancel();
    _cancelToken = null;
    if (mounted) {
      setState(() {
        _runningAll = false;
        _runningSingle = false;
        _progressLabel = '已取消当前检测任务';
      });
    }
  }

  Future<void> _runComprehensiveSuite() async {
    if (_runningAll || _runningSingle) return;
    if (!await _ensurePrivacyAccepted()) return;
    _cancelToken?.cancel();
    final token = _cancelToken = CancelToken();
    setState(() {
      _runningAll = true;
      _lastError = null;
      _progressLabel = '正在建立检测通道…';
    });

    final settings = ref.read(diagnosticsSettingsProvider);
    final lease = await _acquireLease();
    if (lease == null) {
      if (mounted) setState(() => _runningAll = false);
      return;
    }

    try {
      if (mounted) setState(() => _progressLabel = '1/5 检测出口 IP、双栈与国内外对比…');
      final exitFut = oneIpDiagnosticsClient.fetchCurrentExit(
        baseUrl: settings.serviceBaseUrl,
        proxyDirective: lease.proxyDirective,
        directTransport: lease.directTransport,
        physicalInterfaceName: lease.physicalInterfaceName,
        coreKind: lease.activeCore,
        routeMode: lease.routeMode,
        routeLabel: lease.routeLabel,
        includeNetworkBgp: true,
        includeDualStack: true,
        forceRefresh: true,
        cancelToken: token,
      );
      final dualFut = _runDualComparison(
        primaryLease: lease,
        settings: settings,
        token: token,
      );
      final ipv6Fut = oneIpDiagnosticsClient.checkIpv6(
        baseUrl: settings.serviceBaseUrl,
        proxyDirective: lease.proxyDirective,
        directTransport: lease.directTransport,
        physicalInterfaceName: lease.physicalInterfaceName,
        cancelToken: token,
      );

      final profile = await exitFut;
      final dual = await dualFut;
      final ipv6 = await ipv6Fut;
      if (token.isCancelled || !mounted) return;
      setState(() {
        _exitProfile = profile;
        _dualEgress = dual;
        _ipv6Report = ipv6;
        _progressLabel = '2/5 检测 DNS 泄漏与浏览器环境一致性…';
      });

      final dns = await oneIpDiagnosticsClient.checkDnsLeak(
        proxyDirective: lease.proxyDirective,
        cancelToken: token,
      );
      final localeTag = mounted
          ? Localizations.localeOf(context).toLanguageTag()
          : 'zh-CN';
      final env = await oneIpDiagnosticsClient.checkEnvironmentConsistency(
        baseUrl: settings.serviceBaseUrl,
        proxyDirective: lease.proxyDirective,
        exitProfile: profile,
        deviceLocale: localeTag,
        cancelToken: token,
      );
      if (token.isCancelled || !mounted) return;
      setState(() {
        _dnsLeak = dns;
        _envReport = env;
        _progressLabel = '3/5 检测 AI、流媒体、站点连通性与第三方状态…';
      });

      final aiFut = oneIpDiagnosticsClient.checkAiServices(
        proxyDirective: lease.proxyDirective,
        profile: profile,
        cancelToken: token,
      );
      final streamFut = oneIpDiagnosticsClient.checkStreamingServices(
        proxyDirective: lease.proxyDirective,
        cancelToken: token,
      );
      final siteFut = oneIpDiagnosticsClient.checkWebsiteConnectivity(
        proxyDirective: lease.proxyDirective,
        cancelToken: token,
      );
      final statusFut = oneIpDiagnosticsClient.checkThirdPartyStatuses(
        baseUrl: settings.serviceBaseUrl,
        proxyDirective: lease.proxyDirective,
        cancelToken: token,
      );

      final ai = await aiFut;
      final streaming = await streamFut;
      final sites = await siteFut;
      final statuses = await statusFut;
      if (token.isCancelled || !mounted) return;
      setState(() {
        _aiChecks = ai;
        _streamingChecks = streaming;
        _siteChecks = sites;
        _serviceStatuses = statuses;
        _progressLabel = '4/5 验证链式代理路径与本机配置安全…';
      });

      await _buildChainAndLocalChecks(profile, lease);
      if (token.isCancelled || !mounted) return;

      await ref.read(diagnosticsHistoryProvider.notifier).addEntry(
        DiagnosticHistoryEntry(
          id: 'full-${DateTime.now().millisecondsSinceEpoch}',
          kind: 'comprehensive',
          title: '一键综合网络诊断',
          exitIp: profile.ip,
          region: profile.locationText.isNotEmpty
              ? profile.locationText
              : profile.countryCode,
          coreName: lease.activeCore.displayName,
          routeLabel: lease.routeLabel,
          summary:
              '${profile.networkClass.label(isZh: true)} · 风险 ${profile.riskScore ?? '未知'} · IPv6 ${ipv6.ipv6Reachable ? '可用' : '不可用'} · DNS ${dns.potentialLeak == true ? '疑似泄漏' : '正常'}',
          timestamp: DateTime.now(),
        ),
      );
      if (mounted) {
        setState(() => _progressLabel = '综合检测完成');
      }
    } on DioException catch (e) {
      if (e.type != DioExceptionType.cancel && mounted) {
        setState(() => _lastError = '检测请求异常：${e.message ?? e.toString()}');
      }
    } catch (e) {
      if (mounted) setState(() => _lastError = '检测失败：$e');
    } finally {
      await lease.dispose();
      if (mounted) setState(() => _runningAll = false);
    }
  }

  Future<void> _buildChainAndLocalChecks(
    OneIpProfile? exitProfile,
    DiagnosticRouteLease lease,
  ) async {
    final coreState = ref.read(coreManagerProvider);
    final mixedPort = ref.read(patchClashConfigProvider).mixedPort;
    final (_, yaml) = await _readCurrentProfileFile(ref);
    final mainGroup = ref.read(currentMainGroupNameProvider);
    final landingName = _selectedNode ??
        (mainGroup != null
            ? ref.read(getProxyCardStateProvider(mainGroup)).proxyName
            : '');
    final settings = ref.read(diagnosticsSettingsProvider);

    ChainProxyInspectionReport? chain;
    if (landingName.isNotEmpty) {
      final rawHops = CoreDiagnosticsAdapter.buildConfiguredChain(
        landingNodeName: landingName,
        profileYaml: yaml,
        libraryNodes: ref.read(nodesProvider),
        targetHost: Uri.parse(settings.serviceBaseUrl).host,
      );
      final enrichedHops = <ChainHopNode>[
        for (final h in rawHops)
          if (h.role == '最终落地节点' && exitProfile != null)
            ChainHopNode(
              role: h.role,
              name: h.name,
              protocol: h.protocol,
              server: h.server,
              isConfiguredPathOnly: false,
              verifiedExitIp: exitProfile.ip,
              countryCode: exitProfile.countryCode,
              isp: exitProfile.isp,
              latencyMs: exitProfile.latencyMs,
              note: '经实测验证的最终公网落地 IP',
            )
          else
            h,
      ];
      chain = ChainProxyInspectionReport(
        hops: enrichedHops,
        finalLandingProfile: exitProfile,
        activeCore: coreState.activeCore,
        checkedAt: DateTime.now(),
      );
    }

    final localResults = <DiagCheckItem>[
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

    if (mounted) {
      setState(() {
        _chainReport = chain;
        _localItems = localResults;
      });
    }
  }

  Future<void> _runSingleAction(
    String label,
    Future<void> Function(
      DiagnosticRouteLease lease,
      DiagnosticsSettings settings,
      CancelToken token,
    )
    fn,
  ) async {
    if (_runningAll || _runningSingle) return;
    if (!await _ensurePrivacyAccepted()) return;
    _cancelToken?.cancel();
    final token = _cancelToken = CancelToken();
    setState(() {
      _runningSingle = true;
      _lastError = null;
      _progressLabel = label;
    });
    final settings = ref.read(diagnosticsSettingsProvider);
    final lease = await _acquireLease();
    if (lease == null) {
      if (mounted) setState(() => _runningSingle = false);
      return;
    }
    try {
      await fn(lease, settings, token);
      if (mounted && !token.isCancelled) {
        setState(() => _progressLabel = '$label 完成');
      }
    } on DioException catch (e) {
      if (e.type != DioExceptionType.cancel && mounted) {
        setState(() => _lastError = '$label 失败：${e.message ?? e.toString()}');
      }
    } catch (e) {
      if (mounted) setState(() => _lastError = '$label 失败：$e');
    } finally {
      await lease.dispose();
      if (mounted) setState(() => _runningSingle = false);
    }
  }

  Future<void> _openSettingsDialog() async {
    final settings = ref.read(diagnosticsSettingsProvider);
    final urlCtrl = TextEditingController(text: settings.serviceBaseUrl);
    var preset = settings.servicePreset;
    var maskIp = settings.maskSensitiveIp;
    var periodic = settings.autoPeriodicCheck;
    var interval = settings.periodicIntervalMinutes;

    final saved = await globalState.showCommonDialog<bool>(
      child: StatefulBuilder(
        builder: (context, setDialogState) => CommonDialog(
          title: '检测服务与隐私设置',
          actions: [
            TextButton(
              onPressed: () {
                preset = DiagnosticsServicePreset.defaultOneIp;
                urlCtrl.text = defaultDiagnosticsServiceUrl;
                setDialogState(() {});
              },
              child: const Text('恢复默认'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('保存'),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<DiagnosticsServicePreset>(
                initialValue: preset,
                decoration: const InputDecoration(
                  labelText: '出口与质量检测服务源',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final p in DiagnosticsServicePreset.values)
                    DropdownMenuItem(
                      value: p,
                      child: Text(p.label(isZh: true)),
                    ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setDialogState(() {
                    preset = v;
                    if (v == DiagnosticsServicePreset.defaultOneIp) {
                      urlCtrl.text = defaultDiagnosticsServiceUrl;
                    }
                  });
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: urlCtrl,
                onChanged: (value) {
                  final normalized = normalizeDiagnosticsBaseUrl(value);
                  final nextPreset = normalized == defaultDiagnosticsServiceUrl
                      ? DiagnosticsServicePreset.defaultOneIp
                      : DiagnosticsServicePreset.vynIpCustom;
                  if (nextPreset != preset) {
                    setDialogState(() => preset = nextPreset);
                  }
                },
                decoration: const InputDecoration(
                  labelText: '检测服务地址 (默认 ip.040130.xyz · 支持更换 VynIP)',
                  hintText: defaultDiagnosticsServiceUrl,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('敏感 IP 隐藏与导出脱敏'),
                subtitle: const Text('隐藏 IP 中段并在导出报告时自动打码'),
                value: maskIp,
                onChanged: (v) => setDialogState(() => maskIp = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('允许定时自动检测（默认关闭）'),
                subtitle: Text('每 $interval 分钟刷新一次首页出口 IP'),
                value: periodic,
                onChanged: (v) => setDialogState(() => periodic = v),
              ),
              if (periodic)
                Slider(
                  value: interval.toDouble(),
                  min: 5,
                  max: 60,
                  divisions: 11,
                  label: '$interval 分钟',
                  onChanged: (v) => setDialogState(() => interval = v.round()),
                ),
            ],
          ),
        ),
      ),
    );
    if (saved == true) {
      final notifier = ref.read(diagnosticsSettingsProvider.notifier);
      await notifier.setServiceBaseUrl(urlCtrl.text);
      if (maskIp != settings.maskSensitiveIp) {
        await notifier.toggleMaskIp();
      }
      await notifier.setAutoPeriodicCheck(periodic, intervalMinutes: interval);
      oneIpDiagnosticsClient.clearCache();
      globalState.showNotifier('检测设置已保存');
    }
    urlCtrl.dispose();
  }

  Future<void> _openHistorySheet() async {
    await showExtend(
      context,
      builder: (_, type) => AdaptiveSheetScaffold(
        type: type,
        title: '检测历史记录与脱敏导出',
        body: Consumer(
          builder: (context, ref, _) {
            final entries = ref.watch(diagnosticsHistoryProvider);
            final maskIp = ref.watch(diagnosticsSettingsProvider).maskSensitiveIp;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: entries.isEmpty
                            ? null
                            : () async {
                                final text = ref
                                    .read(diagnosticsHistoryProvider.notifier)
                                    .exportJson(maskIp: maskIp);
                                await Clipboard.setData(
                                  ClipboardData(text: text),
                                );
                                globalState.showNotifier(
                                  '已复制历史报告（${maskIp ? '已脱敏' : '原始 IP'}）',
                                );
                              },
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(maskIp ? '复制脱敏导出 JSON' : '复制历史 JSON'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: entries.isEmpty
                          ? null
                          : () => ref
                              .read(diagnosticsHistoryProvider.notifier)
                              .clear(),
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('清空历史'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 36),
                    child: Center(child: Text('暂无检测历史记录')),
                  )
                else
                  SectionContainer(
                    title: '共 ${entries.length} 条记录',
                    items: [
                      for (final e in entries)
                        ListItem(
                          title: Text('${e.title} · ${e.coreName}'),
                          subtitle: Text(
                            '${maskIp ? maskIpAddress(e.exitIp) : e.exitIp} (${e.region})\n${e.summary} · ${e.routeLabel}',
                          ),
                          trailing: Text(
                            '${e.timestamp.hour.toString().padLeft(2, '0')}:${e.timestamp.minute.toString().padLeft(2, '0')}',
                            style: context.textTheme.labelSmall,
                          ),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeaderControlBar(BuildContext context, bool isWide) {
    final scheme = context.colorScheme;
    final coreState = ref.watch(coreManagerProvider);
    final cap = CoreDiagnosticsCapability.forCore(coreState.activeCore);
    final settings = ref.watch(diagnosticsSettingsProvider);
    final groups = ref.watch(groupsProvider);
    final allNodes = <String>[];
    final seen = <String>{};
    for (final g in groups) {
      for (final p in g.all) {
        if (!groups.any((grp) => grp.name == p.name) && seen.add(p.name)) {
          allNodes.add(p.name);
        }
      }
    }
    final isBusy = _runningAll || _runningSingle;

    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(Icons.radar_rounded, color: scheme.primary, size: 20),
                Text(
                  'VynBox 网络检测中心',
                  style: context.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '内核: ${coreState.activeCore.displayName}',
                    style: context.textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    Uri.parse(settings.serviceBaseUrl).host,
                    style: context.textTheme.labelSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              cap.isolatedNodeNoteZh,
              style: context.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            // Route mode selector chips (switching clears old results & re-probes)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final mode in DiagnosticRouteMode.values)
                  ChoiceChip(
                    label: Text(mode.label(isZh: true)),
                    selected: _routeMode == mode,
                    onSelected: (_) {
                      if (_routeMode == mode) return;
                      _switchRouteSelection(nextMode: mode);
                    },
                  ),
              ],
            ),
            if ((_routeMode == DiagnosticRouteMode.specificNode ||
                    _routeMode == DiagnosticRouteMode.chainProxy) &&
                allNodes.isNotEmpty) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: allNodes.contains(_selectedNode)
                    ? _selectedNode
                    : allNodes.first,
                decoration: const InputDecoration(
                  labelText: '选择目标/落地节点',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final n in allNodes.take(120))
                    DropdownMenuItem(
                      value: n,
                      child: Text(n, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v == null || v == _selectedNode) return;
                  _switchRouteSelection(nextNode: v);
                },
              ),
            ],
            if (_routeMode == DiagnosticRouteMode.specificGroup &&
                groups.isNotEmpty) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: groups.any((g) => g.name == _selectedGroup)
                    ? _selectedGroup
                    : groups.first.name,
                decoration: const InputDecoration(
                  labelText: '选择策略组',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final g in groups)
                    DropdownMenuItem(
                      value: g.name,
                      child: Text(g.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v == null || v == _selectedGroup) return;
                  _switchRouteSelection(nextGroup: v);
                },
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: isBusy
                      ? _cancelActive
                      : () => unawaited(_runComprehensiveSuite()),
                  icon: Icon(
                    isBusy ? Icons.stop_rounded : Icons.play_arrow_rounded,
                    size: 18,
                  ),
                  label: Text(isBusy ? '取消检测' : '一键综合检测'),
                ),
                OutlinedButton.icon(
                  onPressed: () => unawaited(_openSettingsDialog()),
                  icon: const Icon(Icons.tune_rounded, size: 17),
                  label: const Text('服务与隐私'),
                ),
                OutlinedButton.icon(
                  onPressed: () => unawaited(_openHistorySheet()),
                  icon: const Icon(Icons.history_rounded, size: 17),
                  label: const Text('历史与导出'),
                ),
                OutlinedButton.icon(
                  onPressed: () => globalState.openUrl(officialWebsiteUrl),
                  icon: const Icon(Icons.language_rounded, size: 17),
                  label: const Text('VynBox 官网'),
                ),
              ],
            ),
            if (isBusy || _progressLabel.isNotEmpty) ...[
              const SizedBox(height: 8),
              if (isBusy) const LinearProgressIndicator(),
              if (_progressLabel.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  _progressLabel,
                  style: context.textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                  ),
                ),
              ],
            ],
            if (_lastError != null) ...[
              const SizedBox(height: 8),
              Text(
                _lastError!,
                style: context.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTabOverviewAndQuality(bool maskIp) {
    final p = _exitProfile;
    final dual = _dualEgress;
    final custom = _customIpProfile;
    final scheme = context.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Network Exit Overview + IP Quality
        SectionContainer(
          title: '1. 网络出口概览与 IP 质量检测',
          items: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(
                      _runSingleAction('出口与 IP 质量检测', (lease, settings, token) async {
                        final res = await oneIpDiagnosticsClient.fetchCurrentExit(
                          baseUrl: settings.serviceBaseUrl,
                          proxyDirective: lease.proxyDirective,
                          directTransport: lease.directTransport,
                          physicalInterfaceName: lease.physicalInterfaceName,
                          coreKind: lease.activeCore,
                          routeMode: lease.routeMode,
                          routeLabel: lease.routeLabel,
                          includeNetworkBgp: true,
                          includeDualStack: true,
                          forceRefresh: true,
                          cancelToken: token,
                        );
                        if (mounted) setState(() => _exitProfile = res);
                      }),
                    ),
                    icon: const Icon(Icons.public_rounded, size: 17),
                    label: const Text('检测当前路径出口'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(
                      _runSingleAction('国内外出口对比', (lease, settings, token) async {
                        final res = await _runDualComparison(
                          primaryLease: lease,
                          settings: settings,
                          token: token,
                        );
                        if (mounted) setState(() => _dualEgress = res);
                      }),
                    ),
                    icon: const Icon(Icons.compare_arrows_rounded, size: 17),
                    label: const Text('国内外出口对比'),
                  ),
                ],
              ),
            ),
            if (p != null) ...[
              ListItem(
                title: Text(
                  '${countryCodeToFlagEmoji(p.countryCode)} ${p.displayIp(masked: maskIp)}',
                  style: context.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  '${p.locationText.isNotEmpty ? p.locationText : '未知地区'} · ${p.asnLabel} ${p.isp}',
                ),
                trailing: Text(
                  '${p.latencyMs ?? '-'}ms',
                  style: context.textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ListItem(
                title: const Text('原生 / 广播与网络类型'),
                subtitle: Text(
                  '属性: ${p.broadcastKind.label(isZh: true)} · 类型: ${p.networkClass.label(isZh: true)} · RPKI: ${p.rpki ?? '未知'} · CIDR: ${p.cidr ?? '未知'}',
                ),
              ),
              ListItem(
                title: const Text('风控评分 / 纯净度 / 匿名标记'),
                subtitle: Text(
                  '风险分 ${p.riskScore ?? '未知'} (${p.riskLevel.label(isZh: true)}) · 纯净分 ${p.purityScore ?? '未知'} · 信任分 ${p.trustScore ?? '未知'}\nProxy: ${p.isProxy ?? '未知'} · VPN: ${p.isVpn ?? '未知'} · Tor: ${p.isTor ?? '未知'} · 滥用命中: ${p.abuseHitsCount}',
                ),
              ),
              ListItem(
                title: const Text('执行溯源（内核 / 路径 / 数据源）'),
                subtitle: Text(
                  '内核: ${p.coreKind?.displayName ?? '-'} · 路径: ${p.routeMode.label(isZh: true)} (${p.routeLabel}) · 服务: ${p.dataSource}',
                ),
              ),
              if (p.scenarios.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final sc in p.scenarios)
                        Chip(
                          label: Text(
                            '${sc.label(isZh: true)}: ${sc.score ?? '-'} (${sc.verdict})',
                            style: context.textTheme.labelSmall,
                          ),
                        ),
                    ],
                  ),
                ),
            ] else
              const ListItem(
                title: Text('尚未执行出口检测'),
                subtitle: Text('点击上方「一键综合检测」或「检测当前路径出口」开始真实探测'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        // 2. Direct vs Proxy Dual Egress
        if (dual != null) ...[
          SectionContainer(
            title: '2. 国内外 / 直连与代理出口对比',
            items: [
              ListItem(
                leading: const Icon(Icons.home_outlined),
                title: const Text('本地直连出口 (DIRECT)'),
                subtitle: Text(
                  dual.directExit != null
                      ? '${countryCodeToFlagEmoji(dual.directExit!.countryCode)} ${dual.directExit!.displayIp(masked: maskIp)} · ${dual.directExit!.locationText} · ${dual.directExit!.isp}'
                      : (dual.directError ?? '未获取到直连出口'),
                ),
              ),
              ListItem(
                leading: const Icon(Icons.vpn_key_outlined),
                title: const Text('代理出口 (PROXY)'),
                subtitle: Text(
                  dual.proxyExit != null
                      ? '${countryCodeToFlagEmoji(dual.proxyExit!.countryCode)} ${dual.proxyExit!.displayIp(masked: maskIp)} · ${dual.proxyExit!.locationText} · ${dual.proxyExit!.isp}'
                      : (dual.proxyError ?? '未获取到代理出口'),
                ),
              ),
              ListItem(
                title: const Text('出口分流结论'),
                trailing: Text(
                  dual.conclusionLabel(isZh: true),
                  style: context.textTheme.labelMedium?.copyWith(
                    color: dual.isSplitExit
                        ? const Color(0xFF16A34A)
                        : !dual.proxyEnabled
                        ? scheme.onSurfaceVariant
                        : scheme.tertiary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        // 3. Custom IP Lookup
        SectionContainer(
          title: '3. 任意 IP 地址查询与多源地理比对',
          items: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ipQueryCtrl,
                      decoration: const InputDecoration(
                        labelText: '输入 IPv4 / IPv6 地址（如 1.1.1.1）',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => unawaited(
                      _runSingleAction('IP 查询', (lease, settings, token) async {
                        final targetIp = _ipQueryCtrl.text.trim().isNotEmpty
                            ? _ipQueryCtrl.text.trim()
                            : (_exitProfile?.ip ?? '1.1.1.1');
                        final res = await oneIpDiagnosticsClient.lookupIp(
                          targetIp,
                          baseUrl: settings.serviceBaseUrl,
                          proxyDirective: lease.proxyDirective,
                          coreKind: lease.activeCore,
                          routeMode: lease.routeMode,
                          routeLabel: lease.routeLabel,
                          forceRefresh: true,
                          cancelToken: token,
                        );
                        if (mounted) setState(() => _customIpProfile = res);
                      }),
                    ),
                    child: const Text('查询'),
                  ),
                ],
              ),
            ),
            if (custom != null) ...[
              ListItem(
                title: Text(
                  '${countryCodeToFlagEmoji(custom.countryCode)} ${custom.displayIp(masked: maskIp)} · ${custom.locationText}',
                ),
                subtitle: Text(
                  '${custom.asnLabel} ${custom.isp} · ${custom.broadcastKind.label(isZh: true)} · ${custom.networkClass.label(isZh: true)} · 风险 ${custom.riskScore ?? '未知'} · rDNS: ${custom.rdns ?? '无'}',
                ),
              ),
              for (final src in custom.geoSources.take(4))
                ListItem(
                  title: Text(src.source),
                  trailing: Text(
                    [src.country, src.region, src.city]
                        .where((e) => e.isNotEmpty)
                        .join(' · '),
                    style: context.textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildTabLeaksAndBrowser(bool maskIp) {
    final settings = ref.watch(diagnosticsSettingsProvider);
    final scheme = context.colorScheme;
    final dns = _dnsLeak;
    final v6 = _ipv6Report;
    final env = _envReport;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionContainer(
          title: '4. DNS 泄漏检测与 IPv6 双栈检测',
          items: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(
                      _runSingleAction('DNS 泄漏检测', (lease, _, token) async {
                        final res = await oneIpDiagnosticsClient.checkDnsLeak(
                          proxyDirective: lease.proxyDirective,
                          cancelToken: token,
                        );
                        if (mounted) setState(() => _dnsLeak = res);
                      }),
                    ),
                    icon: const Icon(Icons.dns_rounded, size: 17),
                    label: const Text('运行 DNS 泄漏检测'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(
                      _runSingleAction('IPv6 双栈检测', (lease, settings, token) async {
                        final res = await oneIpDiagnosticsClient.checkIpv6(
                          baseUrl: settings.serviceBaseUrl,
                          proxyDirective: lease.proxyDirective,
                          cancelToken: token,
                        );
                        if (mounted) setState(() => _ipv6Report = res);
                      }),
                    ),
                    icon: const Icon(Icons.looks_6_rounded, size: 17),
                    label: const Text('运行 IPv6 检测'),
                  ),
                ],
              ),
            ),
            if (dns != null)
              ListItem(
                leading: Icon(
                  dns.potentialLeak == true
                      ? Icons.warning_amber_rounded
                      : Icons.verified_user_rounded,
                  color: dns.potentialLeak == true
                      ? scheme.error
                      : const Color(0xFF16A34A),
                ),
                title: Text(dns.summary),
                subtitle: Text(dns.detail),
              ),
            if (v6 != null) ...[
              ListItem(
                title: const Text('IPv4 连通性'),
                subtitle: Text(
                  v6.ipv4Address != null
                      ? (maskIp ? maskIpAddress(v6.ipv4Address!) : v6.ipv4Address!)
                      : '不可达或未分配',
                ),
                trailing: Text(
                  v6.ipv4Reachable ? '✓ ${v6.ipv4LatencyMs ?? '-'}ms' : '✗ 不可用',
                ),
              ),
              ListItem(
                title: const Text('IPv6 连通性'),
                subtitle: Text(
                  v6.ipv6Address != null
                      ? (maskIp ? maskIpAddress(v6.ipv6Address!) : v6.ipv6Address!)
                      : '不可达或当前节点未开启 IPv6',
                ),
                trailing: Text(
                  v6.ipv6Reachable ? '✓ ${v6.ipv6LatencyMs ?? '-'}ms' : '✗ 不可用',
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        SectionContainer(
          title: '5. WebRTC 泄漏、浏览器指纹与环境一致性检测',
          items: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(
                      _runSingleAction('环境一致性与 TLS 指纹检测', (
                        lease,
                        settings,
                        token,
                      ) async {
                        final localeTag = mounted
                            ? Localizations.localeOf(context).toLanguageTag()
                            : 'zh-CN';
                        final res = await oneIpDiagnosticsClient
                            .checkEnvironmentConsistency(
                              baseUrl: settings.serviceBaseUrl,
                              proxyDirective: lease.proxyDirective,
                              exitProfile: _exitProfile,
                              deviceLocale: localeTag,
                              cancelToken: token,
                            );
                        if (mounted) setState(() => _envReport = res);
                      }),
                    ),
                    icon: const Icon(Icons.fingerprint_rounded, size: 17),
                    label: const Text('检测环境一致性 / TLS'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        globalState.openUrl('${settings.serviceBaseUrl}/webrtc'),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('打开 WebRTC 浏览器检测'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        globalState.openUrl('${settings.serviceBaseUrl}/browser'),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('打开浏览器指纹检测'),
                  ),
                ],
              ),
            ),
            const ListItem(
              leading: Icon(Icons.info_outline_rounded),
              title: Text('检测范围与诚实边界说明'),
              subtitle: Text(
                'WebRTC ICE 候选地址泄漏与 Canvas/WebGL/Audio 浏览器指纹依赖真实浏览器引擎。原生应用层提供 TLS 指纹与语言/时区一致性分析；点击上方按钮可在浏览器中直接运行 one-ip 的真实 WebRTC 与指纹测试页。',
              ),
            ),
            if (env != null) ...[
              ListItem(
                title: const Text('TLS 指纹（由检测服务实测返回）'),
                subtitle: Text(
                  'TLS: ${env.tlsVersion ?? '未知'} · Cipher: ${env.tlsCipher ?? '未知'} · JA4: ${env.ja4 ?? '未知'}',
                ),
              ),
              for (final note in env.notes)
                ListItem(
                  leading: const Icon(Icons.check_circle_outline_rounded, size: 18),
                  title: Text(note, style: context.textTheme.bodySmall),
                ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildTabAccessibilityAndStatus(bool maskIp) {
    final scheme = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: () => unawaited(
                  _runSingleAction('AI 可访问性检测', (lease, _, token) async {
                    final res = await oneIpDiagnosticsClient.checkAiServices(
                      proxyDirective: lease.proxyDirective,
                      profile: _exitProfile,
                      cancelToken: token,
                    );
                    if (mounted) setState(() => _aiChecks = res);
                  }),
                ),
                child: const Text('测 AI 服务'),
              ),
              FilledButton.tonal(
                onPressed: () => unawaited(
                  _runSingleAction('流媒体解锁检测', (lease, _, token) async {
                    final res =
                        await oneIpDiagnosticsClient.checkStreamingServices(
                          proxyDirective: lease.proxyDirective,
                          cancelToken: token,
                        );
                    if (mounted) setState(() => _streamingChecks = res);
                  }),
                ),
                child: const Text('测流媒体'),
              ),
              FilledButton.tonal(
                onPressed: () => unawaited(
                  _runSingleAction('网站连通与出口路由检测', (lease, _, token) async {
                    final res =
                        await oneIpDiagnosticsClient.checkWebsiteConnectivity(
                          proxyDirective: lease.proxyDirective,
                          cancelToken: token,
                        );
                    if (mounted) setState(() => _siteChecks = res);
                  }),
                ),
                child: const Text('测网站与出口路由'),
              ),
              FilledButton.tonal(
                onPressed: () => unawaited(
                  _runSingleAction('第三方服务状态查询', (lease, settings, token) async {
                    final res =
                        await oneIpDiagnosticsClient.checkThirdPartyStatuses(
                          baseUrl: settings.serviceBaseUrl,
                          proxyDirective: lease.proxyDirective,
                          cancelToken: token,
                        );
                    if (mounted) setState(() => _serviceStatuses = res);
                  }),
                ),
                child: const Text('查第三方服务状态'),
              ),
            ],
          ),
        ),
        SectionContainer(
          title: '6. AI 服务可访问性',
          items: _aiChecks.isEmpty
              ? const [ListItem(title: Text('点击「测 AI 服务」或「一键综合检测」开始'))]
              : [
                  for (final item in _aiChecks)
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
        SectionContainer(
          title: '7. 流媒体可访问性',
          items: _streamingChecks.isEmpty
              ? const [ListItem(title: Text('点击「测流媒体」开始实测'))]
              : [
                  for (final item in _streamingChecks)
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
                          ? Text('地区: ${item.region}')
                          : null,
                      trailing: Text(
                        '${item.statusText}${item.latencyMs != null ? ' · ${item.latencyMs}ms' : ''}',
                        style: context.textTheme.labelSmall,
                      ),
                    ),
                ],
        ),
        const SizedBox(height: 12),
        SectionContainer(
          title: '8. 网站连通性与出口路由实测',
          items: _siteChecks.isEmpty
              ? const [ListItem(title: Text('点击「测网站与出口路由」开始实测'))]
              : [
                  for (final item in _siteChecks)
                    ListItem(
                      leading: Icon(
                        item.accessible == true
                            ? Icons.check_circle_rounded
                            : Icons.cancel_rounded,
                        color: item.accessible == true
                            ? const Color(0xFF16A34A)
                            : scheme.error,
                      ),
                      title: Text(item.name),
                      subtitle: item.egressIp != null
                          ? Text(
                              '实测出口: ${maskIp ? maskIpAddress(item.egressIp!) : item.egressIp!} ${item.region}',
                            )
                          : null,
                      trailing: Text(
                        '${item.statusText} · ${item.latencyMs ?? '-'}ms',
                        style: context.textTheme.labelSmall,
                      ),
                    ),
                ],
        ),
        const SizedBox(height: 12),
        SectionContainer(
          title: '9. 第三方服务运行状态查询',
          items: _serviceStatuses.isEmpty
              ? const [ListItem(title: Text('点击「查第三方服务状态」查询 AI / 云服务状态'))]
              : [
                  for (final s in _serviceStatuses)
                    ListItem(
                      leading: Icon(
                        s.indicator == 'none'
                            ? Icons.check_circle_rounded
                            : s.indicator == 'unknown'
                            ? Icons.help_outline_rounded
                            : Icons.warning_amber_rounded,
                        color: s.indicator == 'none'
                            ? const Color(0xFF16A34A)
                            : s.indicator == 'unknown'
                            ? scheme.onSurfaceVariant
                            : scheme.error,
                      ),
                      title: Text('${s.name} (${s.group})'),
                      subtitle: Text('${s.description} · 来源: ${s.dataSource}'),
                      trailing: const Icon(Icons.open_in_new_rounded, size: 16),
                      onTap: () => globalState.openUrl(s.pageUrl),
                    ),
                ],
        ),
      ],
    );
  }

  Widget _buildTabSpeedPingWhois() {
    final speed = _speedReport;
    final ping = _pingReport;
    final whois = _whoisReport;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionContainer(
          title: '10. 网络速度与抖动/丢包测试',
          items: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(
                      _runSingleAction('快捷下载测速', (lease, _, token) async {
                        final res = await oneIpDiagnosticsClient.runSpeedProbe(
                          proxyDirective: lease.proxyDirective,
                          cancelToken: token,
                        );
                        if (mounted) setState(() => _speedReport = res);
                      }),
                    ),
                    icon: const Icon(Icons.speed_rounded, size: 17),
                    label: const Text('运行快捷测速 (2MB)'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        BaseNavigator.push(context, const SpeedTestPage()),
                    icon: const Icon(Icons.open_in_full_rounded, size: 16),
                    label: const Text('打开专业测速页'),
                  ),
                ],
              ),
            ),
            if (speed != null)
              ListItem(
                title: Text(
                  speed.downloadMbps != null
                      ? '下行速率: ${speed.downloadMbps!.toStringAsFixed(2)} Mbps'
                      : (speed.error ?? '测速失败'),
                ),
                subtitle: Text(
                  '平均延迟: ${speed.avgLatencyMs ?? '-'}ms · 抖动: ${speed.jitterMs ?? '-'}ms · 丢包: ${speed.lossPercent?.toStringAsFixed(0) ?? '-'}%',
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SectionContainer(
          title: '11. 全球 Ping 检测（one-ip / Globalping）',
          items: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pingTargetCtrl,
                      decoration: const InputDecoration(
                        labelText: '目标 IP 或域名',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => unawaited(
                      _runSingleAction('全球 Ping 检测', (
                        lease,
                        settings,
                        token,
                      ) async {
                        final res = await oneIpDiagnosticsClient.runGlobalPing(
                          _pingTargetCtrl.text.trim(),
                          baseUrl: settings.serviceBaseUrl,
                          proxyDirective: lease.proxyDirective,
                          cancelToken: token,
                        );
                        if (mounted) setState(() => _pingReport = res);
                      }),
                    ),
                    child: const Text('开始 Ping'),
                  ),
                ],
              ),
            ),
            if (ping != null) ...[
              if (ping.error != null)
                ListItem(title: Text(ping.error!)),
              for (final pr in ping.probes)
                ListItem(
                  title: Text('${countryCodeToFlagEmoji(pr.country)} ${pr.country} · ${pr.city}'),
                  subtitle: Text(pr.network),
                  trailing: Text(
                    pr.avgMs != null
                        ? '${pr.avgMs!.toStringAsFixed(1)}ms (丢包 ${pr.lossPercent?.toStringAsFixed(0) ?? 0}%)'
                        : pr.status,
                  ),
                ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        SectionContainer(
          title: '12. WHOIS 与 ASN / BGP 路由查询',
          items: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _whoisQueryCtrl,
                      decoration: const InputDecoration(
                        labelText: '域名 / IP / AS 编号（如 cloudflare.com 或 AS13335）',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => unawaited(
                      _runSingleAction('WHOIS / ASN 查询', (
                        lease,
                        settings,
                        token,
                      ) async {
                        final res =
                            await oneIpDiagnosticsClient.queryWhoisOrAsn(
                              _whoisQueryCtrl.text.trim(),
                              baseUrl: settings.serviceBaseUrl,
                              proxyDirective: lease.proxyDirective,
                              cancelToken: token,
                            );
                        if (mounted) setState(() => _whoisReport = res);
                      }),
                    ),
                    child: const Text('查询'),
                  ),
                ],
              ),
            ),
            if (whois != null) ...[
              if (whois.error != null)
                ListItem(title: Text(whois.error!))
              else ...[
                ListItem(
                  title: Text('${whois.query} (${whois.kind.toUpperCase()})'),
                  subtitle: Text(
                    '名称: ${whois.name ?? '未知'} · Handle: ${whois.handle ?? '未知'} · 注册/机构: ${whois.registrarOrRegistry ?? '未知'} · 来源: ${whois.dataSource}',
                  ),
                ),
                if (whois.nameservers.isNotEmpty)
                  ListItem(
                    title: const Text('Name Servers'),
                    subtitle: Text(whois.nameservers.join(', ')),
                  ),
                if (whois.events.isNotEmpty)
                  ListItem(
                    title: const Text('生命周期事件'),
                    subtitle: Text(whois.events.join('\n')),
                  ),
                for (final peer in whois.bgpUpstreams.take(6))
                  ListItem(
                    title: Text('上游 AS${peer.asn} · ${peer.name}'),
                    trailing: Text(
                      '${peer.sharePercent?.toStringAsFixed(1) ?? '-'}%${peer.tier1 ? ' · Tier-1' : ''}',
                    ),
                  ),
              ],
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildTabChainAndLocalSafety(bool maskIp) {
    final scheme = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_chainReport != null) ...[
          ChainProxyPathCard(report: _chainReport!, maskIp: maskIp),
          const SizedBox(height: 12),
        ] else
          SectionContainer(
            title: '链式代理与落地中转可视化验证',
            items: [
              ListItem(
                title: const Text('尚未生成链式代理验证路径'),
                subtitle: const Text(
                  '选择顶部「链式代理」或「指定节点」后点击「一键综合检测」即可解析 dialer-proxy / 静态 ISP 中转路径并实测最终落地 IP。',
                ),
              ),
            ],
          ),
        const SizedBox(height: 12),
        SectionContainer(
          title: '本机代理端口、DNS、TCP 与配置安全环路自检',
          items: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                children: [
                  TextField(
                    controller: _dnsCtrl,
                    decoration: const InputDecoration(
                      labelText: 'DNS 解析目标域名',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _tcpHostCtrl,
                          decoration: const InputDecoration(
                            labelText: 'TCP 目标主机',
                            border: OutlineInputBorder(),
                            isDense: true,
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
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () => unawaited(
                        _runSingleAction('本机配置与端口安全自检', (lease, _, _) async {
                          await _buildChainAndLocalChecks(_exitProfile, lease);
                        }),
                      ),
                      icon: const Icon(Icons.security_rounded, size: 17),
                      label: const Text('运行本机端口与配置安全自检'),
                    ),
                  ),
                ],
              ),
            ),
            for (final item in _localItems)
              ListItem(
                leading: Icon(
                  switch (item.status) {
                    DiagStatus.pass => Icons.check_circle_rounded,
                    DiagStatus.warn => Icons.warning_amber_rounded,
                    DiagStatus.fail => Icons.cancel_rounded,
                    DiagStatus.skipped => Icons.remove_circle_outline_rounded,
                  },
                  color: switch (item.status) {
                    DiagStatus.pass => scheme.primary,
                    DiagStatus.warn => scheme.tertiary,
                    DiagStatus.fail => scheme.error,
                    DiagStatus.skipped => scheme.onSurfaceVariant,
                  },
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final maskIp = ref.watch(diagnosticsSettingsProvider).maskSensitiveIp;
    const tabs = [
      (label: '出口与质量', icon: Icons.public_rounded),
      (label: '泄漏与指纹', icon: Icons.shield_outlined),
      (label: 'AI / 流媒体 / 站点', icon: Icons.travel_explore_rounded),
      (label: '测速 / Ping / WHOIS', icon: Icons.speed_rounded),
      (label: '链式与安全自检', icon: Icons.account_tree_rounded),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 820;
        return ScrollEdgeRise(
          builder: (context, rise) => ListView(
            padding: EdgeInsets.only(
              left: isWide ? 24 : 14,
              right: isWide ? 24 : 14,
              top: 12 + rise,
              bottom: 28 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              _buildHeaderControlBar(context, isWide),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < tabs.length; i++) ...[
                      ChoiceChip(
                        avatar: Icon(tabs[i].icon, size: 16),
                        label: Text(tabs[i].label),
                        selected: _tabIndex == i,
                        onSelected: (_) => setState(() => _tabIndex = i),
                      ),
                      if (i < tabs.length - 1) const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              switch (_tabIndex) {
                0 => _buildTabOverviewAndQuality(maskIp),
                1 => _buildTabLeaksAndBrowser(maskIp),
                2 => _buildTabAccessibilityAndStatus(maskIp),
                3 => _buildTabSpeedPingWhois(),
                _ => _buildTabChainAndLocalSafety(maskIp),
              },
            ],
          ),
        );
      },
    );
  }
}
