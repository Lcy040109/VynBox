import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core_diagnostics_adapter.dart';
import 'diagnostics_models.dart';
import 'one_ip_client.dart';

/// Persisted diagnostics preferences (custom URL, IP masking, privacy consent,
/// opt-in periodic checks).
class DiagnosticsSettingsNotifier extends Notifier<DiagnosticsSettings> {
  @override
  DiagnosticsSettings build() {
    unawaited(_load());
    return const DiagnosticsSettings();
  }

  Future<void> _load() async {
    try {
      final prefs = await preferences.sharedPreferencesCompleter.future;
      final raw = prefs?.getString(diagnosticsSettingsPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        state = DiagnosticsSettings.fromJson(decoded);
      }
    } catch (_) {}
  }

  Future<void> _save(DiagnosticsSettings next) async {
    state = next;
    try {
      final prefs = await preferences.sharedPreferencesCompleter.future;
      await prefs?.setString(
        diagnosticsSettingsPrefKey,
        jsonEncode(next.toJson()),
      );
    } catch (_) {}
  }

  Future<void> acceptPrivacyNotice() =>
      _save(state.copyWith(privacyNoticeAccepted: true));

  Future<void> toggleMaskIp() =>
      _save(state.copyWith(maskSensitiveIp: !state.maskSensitiveIp));

  Future<void> setServiceBaseUrl(String rawUrl) => _save(
    state.copyWith(serviceBaseUrl: normalizeDiagnosticsBaseUrl(rawUrl)),
  );

  Future<void> setAutoPeriodicCheck(bool enabled, {int? intervalMinutes}) =>
      _save(
        state.copyWith(
          autoPeriodicCheck: enabled,
          periodicIntervalMinutes:
              intervalMinutes ?? state.periodicIntervalMinutes,
        ),
      );
}

final diagnosticsSettingsProvider =
    NotifierProvider<DiagnosticsSettingsNotifier, DiagnosticsSettings>(
      DiagnosticsSettingsNotifier.new,
    );

/// Local history of diagnostic runs (persisted in SharedPreferences, clearable).
class DiagnosticsHistoryNotifier extends Notifier<List<DiagnosticHistoryEntry>> {
  static const _maxEntries = 50;

  @override
  List<DiagnosticHistoryEntry> build() {
    unawaited(_load());
    return const [];
  }

  Future<void> _load() async {
    try {
      final prefs = await preferences.sharedPreferencesCompleter.future;
      final raw = prefs?.getString(diagnosticsHistoryPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        state = decoded
            .whereType<Map<String, dynamic>>()
            .map(DiagnosticHistoryEntry.fromJson)
            .toList(growable: false);
      }
    } catch (_) {}
  }

  Future<void> addEntry(DiagnosticHistoryEntry entry) async {
    final next = [entry, ...state].take(_maxEntries).toList(growable: false);
    state = next;
    try {
      final prefs = await preferences.sharedPreferencesCompleter.future;
      await prefs?.setString(
        diagnosticsHistoryPrefKey,
        jsonEncode(next.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> clear() async {
    state = const [];
    try {
      final prefs = await preferences.sharedPreferencesCompleter.future;
      await prefs?.remove(diagnosticsHistoryPrefKey);
    } catch (_) {}
  }

  String exportJson({required bool maskIp}) {
    return const JsonEncoder.withIndent('  ').convert(
      state.map((e) => e.toJson(maskIp: maskIp)).toList(),
    );
  }
}

final diagnosticsHistoryProvider =
    NotifierProvider<DiagnosticsHistoryNotifier, List<DiagnosticHistoryEntry>>(
      DiagnosticsHistoryNotifier.new,
    );

/// Live state for Entry Point #1: Home Real-Time Exit IP Card & Landmark sync.
class HomeExitCardState {
  final bool isLoading;
  final OneIpProfile? profile;
  final String? error;
  final List<ChainHopNode> activeChain;

  const HomeExitCardState({
    this.isLoading = false,
    this.profile,
    this.error,
    this.activeChain = const [],
  });

  HomeExitCardState copyWith({
    bool? isLoading,
    OneIpProfile? profile,
    String? error,
    bool clearError = false,
    List<ChainHopNode>? activeChain,
  }) {
    return HomeExitCardState(
      isLoading: isLoading ?? this.isLoading,
      profile: profile ?? this.profile,
      error: clearError ? null : (error ?? this.error),
      activeChain: activeChain ?? this.activeChain,
    );
  }
}

class HomeExitCardNotifier extends Notifier<HomeExitCardState> {
  CancelToken? _cancelToken;
  Timer? _periodicTimer;

  @override
  HomeExitCardState build() {
    ref.listen<DiagnosticsSettings>(diagnosticsSettingsProvider, (_, next) {
      _syncPeriodicTimer(next);
    });
    ref.onDispose(() {
      _cancelToken?.cancel();
      _periodicTimer?.cancel();
    });
    return const HomeExitCardState();
  }

  void _syncPeriodicTimer(DiagnosticsSettings settings) {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    if (!settings.autoPeriodicCheck) return;
    _periodicTimer = Timer.periodic(
      Duration(minutes: settings.periodicIntervalMinutes),
      (_) => unawaited(refresh(force: true)),
    );
  }

  void cancel() {
    _cancelToken?.cancel();
    _cancelToken = null;
    if (state.isLoading) {
      state = state.copyWith(isLoading: false);
    }
  }

  Future<void> refresh({bool force = false}) async {
    _cancelToken?.cancel();
    final token = _cancelToken = CancelToken();
    state = state.copyWith(isLoading: true, clearError: true);

    final settings = ref.read(diagnosticsSettingsProvider);
    final coreState = ref.read(coreManagerProvider);
    final running = ref.read(runTimeProvider) != null;
    final outboundMode = ref.read(patchClashConfigProvider).mode;
    final mixedPort = ref.read(patchClashConfigProvider).mixedPort;
    final mainGroup = ref.read(currentMainGroupNameProvider);
    final activeNode = (outboundMode == Mode.direct)
        ? 'DIRECT'
        : (mainGroup != null
              ? ref.read(getProxyCardStateProvider(mainGroup)).proxyName
              : '');

    final routeMode = (!running || outboundMode == Mode.direct)
        ? DiagnosticRouteMode.localDirect
        : DiagnosticRouteMode.currentProxy;

    final lease = await CoreDiagnosticsAdapter.acquireRoute(
      activeCore: coreState.activeCore,
      coreRunning: running,
      mixedPort: mixedPort,
      mode: routeMode,
      activeOutboundNodeName: activeNode,
    );

    List<ChainHopNode> chainHops = const [];
    try {
      if (activeNode.isNotEmpty && activeNode != 'DIRECT') {
        final profileId = ref.read(currentProfileIdProvider);
        String? yaml;
        if (profileId != null && profileId.isNotEmpty) {
          final path = await appPath.getProfilePath(profileId);
          final file = File(path);
          if (await file.exists()) {
            yaml = await file.readAsString();
          }
        }
        chainHops = CoreDiagnosticsAdapter.buildConfiguredChain(
          landingNodeName: activeNode,
          profileYaml: yaml,
          libraryNodes: ref.read(nodesProvider),
          targetHost: Uri.parse(settings.serviceBaseUrl).host,
        );
      }
    } catch (_) {}

    try {
      final profile = await oneIpDiagnosticsClient.fetchCurrentExit(
        baseUrl: settings.serviceBaseUrl,
        proxyDirective: lease.proxyDirective,
        coreKind: coreState.activeCore,
        routeMode: routeMode,
        routeLabel: activeNode.isNotEmpty ? activeNode : lease.routeLabel,
        includeDualStack: true,
        forceRefresh: force,
        cancelToken: token,
      );
      if (token.isCancelled) return;
      state = HomeExitCardState(
        isLoading: false,
        profile: profile,
        activeChain: chainHops,
      );
      await ref.read(diagnosticsHistoryProvider.notifier).addEntry(
        DiagnosticHistoryEntry(
          id: 'exit-${DateTime.now().millisecondsSinceEpoch}',
          kind: 'home_exit',
          title: '首页出口检测',
          exitIp: profile.ip,
          region: profile.locationText.isNotEmpty
              ? profile.locationText
              : profile.countryCode,
          coreName: coreState.activeCore.displayName,
          routeLabel: activeNode.isNotEmpty ? activeNode : lease.routeLabel,
          summary:
              '${profile.asnLabel} ${profile.isp} · ${profile.networkClass.label(isZh: true)} · 风险 ${profile.riskScore ?? '未知'}',
          timestamp: profile.checkedAt,
        ),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      state = state.copyWith(
        isLoading: false,
        error: '检测失败：${e.message ?? '网络不可达'}',
        activeChain: chainHops,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: '检测失败：$e',
        activeChain: chainHops,
      );
    } finally {
      await lease.dispose();
    }
  }
}

final homeExitCardProvider =
    NotifierProvider<HomeExitCardNotifier, HomeExitCardState>(
      HomeExitCardNotifier.new,
    );

/// Cached per-node quality reports for Entry Point #2 (Node List & Batch Compare).
class NodeQualityCacheNotifier
    extends Notifier<Map<String, NodeQualityReport>> {
  @override
  Map<String, NodeQualityReport> build() => const {};

  void put(NodeQualityReport report) {
    state = {...state, report.nodeName: report};
  }

  void clear() => state = const {};
}

final nodeQualityCacheProvider =
    NotifierProvider<NodeQualityCacheNotifier, Map<String, NodeQualityReport>>(
      NodeQualityCacheNotifier.new,
    );

/// Runs a complete single-node IP quality + chain + AI + streaming + latency
/// report without disturbing the user's active proxy connection.
Future<NodeQualityReport> runSingleNodeQualityCheck(
  WidgetRef ref, {
  required String nodeName,
  String nodeType = '',
  bool includeAi = true,
  bool includeStreaming = true,
  CancelToken? cancelToken,
}) async {
  final settings = ref.read(diagnosticsSettingsProvider);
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
    mode: DiagnosticRouteMode.specificNode,
    targetNodeName: nodeName,
    activeOutboundNodeName: activeNode,
  );

  // Build configured chain path (including dialer-proxy / static ISP hops).
  List<ChainHopNode> configuredHops = const [];
  try {
    final profileId = ref.read(currentProfileIdProvider);
    String? yaml;
    if (profileId != null && profileId.isNotEmpty) {
      final file = File(await appPath.getProfilePath(profileId));
      if (await file.exists()) yaml = await file.readAsString();
    }
    configuredHops = CoreDiagnosticsAdapter.buildConfiguredChain(
      landingNodeName: nodeName,
      profileYaml: yaml,
      libraryNodes: ref.read(nodesProvider),
      targetHost: Uri.parse(settings.serviceBaseUrl).host,
    );
  } catch (_) {}

  if (!lease.supported) {
    final unsupported = NodeQualityReport(
      nodeName: nodeName,
      nodeType: nodeType,
      activeCore: coreState.activeCore,
      routeMode: DiagnosticRouteMode.specificNode,
      chainReport: configuredHops.isNotEmpty
          ? ChainProxyInspectionReport(
              hops: configuredHops,
              activeCore: coreState.activeCore,
              checkedAt: DateTime.now(),
              warning: lease.unsupportedReason,
            )
          : null,
      checkedAt: DateTime.now(),
      limitationNote: lease.unsupportedReason,
      error: lease.unsupportedReason,
    );
    ref.read(nodeQualityCacheProvider.notifier).put(unsupported);
    return unsupported;
  }

  try {
    final profile = await oneIpDiagnosticsClient.fetchCurrentExit(
      baseUrl: settings.serviceBaseUrl,
      proxyDirective: lease.proxyDirective,
      coreKind: coreState.activeCore,
      routeMode: DiagnosticRouteMode.specificNode,
      routeLabel: nodeName,
      includeNetworkBgp: true,
      forceRefresh: true,
      cancelToken: cancelToken,
    );

    final latFuture = oneIpDiagnosticsClient.measureLatencyLoss(
      proxyDirective: lease.proxyDirective,
      attempts: 4,
      cancelToken: cancelToken,
    );
    final aiFuture = includeAi
        ? oneIpDiagnosticsClient.checkAiServices(
            proxyDirective: lease.proxyDirective,
            profile: profile,
            cancelToken: cancelToken,
          )
        : Future.value(const <ServiceReachabilityItem>[]);
    final streamFuture = includeStreaming
        ? oneIpDiagnosticsClient.checkStreamingServices(
            proxyDirective: lease.proxyDirective,
            cancelToken: cancelToken,
          )
        : Future.value(const <ServiceReachabilityItem>[]);

    final lat = await latFuture;
    final aiChecks = await aiFuture;
    final streamingChecks = await streamFuture;

    // Stamp the verified final landing IP on the final landing hop in chain!
    final enrichedHops = <ChainHopNode>[
      for (final hop in configuredHops)
        if (hop.role == '最终落地节点')
          ChainHopNode(
            role: hop.role,
            name: hop.name,
            protocol: hop.protocol,
            server: hop.server,
            isConfiguredPathOnly: false,
            verifiedExitIp: profile.ip,
            countryCode: profile.countryCode,
            isp: profile.isp,
            latencyMs: lat.avgMs ?? profile.latencyMs,
            note: '经实测确认的最终公网落地 IP',
          )
        else
          hop,
    ];

    final report = NodeQualityReport(
      nodeName: nodeName,
      nodeType: nodeType,
      activeCore: coreState.activeCore,
      routeMode: configuredHops.length >= 4
          ? DiagnosticRouteMode.chainProxy
          : DiagnosticRouteMode.specificNode,
      profile: profile,
      aiChecks: aiChecks,
      streamingChecks: streamingChecks,
      avgLatencyMs: lat.avgMs ?? profile.latencyMs,
      packetLossPercent: lat.lossPercent,
      chainReport: enrichedHops.isNotEmpty
          ? ChainProxyInspectionReport(
              hops: enrichedHops,
              finalLandingProfile: profile,
              activeCore: coreState.activeCore,
              checkedAt: DateTime.now(),
            )
          : null,
      checkedAt: DateTime.now(),
    );

    ref.read(nodeQualityCacheProvider.notifier).put(report);
    await ref.read(diagnosticsHistoryProvider.notifier).addEntry(
      DiagnosticHistoryEntry(
        id: 'node-${DateTime.now().millisecondsSinceEpoch}',
        kind: 'node_quality',
        title: '节点检测 · $nodeName',
        exitIp: profile.ip,
        region: profile.locationText.isNotEmpty
            ? profile.locationText
            : profile.countryCode,
        coreName: coreState.activeCore.displayName,
        routeLabel: lease.routeLabel,
        summary:
            '${profile.broadcastKind.label(isZh: true)} · ${profile.networkClass.label(isZh: true)} · 风险 ${profile.riskScore ?? '未知'} · 延迟 ${report.avgLatencyMs ?? '-'}ms',
        timestamp: report.checkedAt,
      ),
    );
    return report;
  } catch (e) {
    final failed = NodeQualityReport(
      nodeName: nodeName,
      nodeType: nodeType,
      activeCore: coreState.activeCore,
      routeMode: DiagnosticRouteMode.specificNode,
      checkedAt: DateTime.now(),
      error: e.toString(),
    );
    ref.read(nodeQualityCacheProvider.notifier).put(failed);
    return failed;
  } finally {
    await lease.dispose();
  }
}
