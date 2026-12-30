import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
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

/// Pure decision plan for Home's actual egress detection.
/// Ensures node selection while disconnected NEVER probes a proxy exit.
class HomeEgressProbePlan {
  final bool shouldWait;
  final DiagnosticRouteMode targetMode;
  final bool requiresProxyPortVerification;
  final String routeLabel;

  const HomeEgressProbePlan({
    this.shouldWait = false,
    required this.targetMode,
    required this.requiresProxyPortVerification,
    required this.routeLabel,
  });
}

HomeEgressProbePlan decideHomeEgressPlan({
  required bool isProxyRunning,
  required bool isCoreBusy,
  required Mode outboundMode,
  required CoreKind activeCore,
  required String activeNodeName,
  required bool isIOS,
}) {
  if (isCoreBusy) {
    return const HomeEgressProbePlan(
      shouldWait: true,
      targetMode: DiagnosticRouteMode.localDirect,
      requiresProxyPortVerification: false,
      routeLabel: '内核切换中',
    );
  }
  if (!isProxyRunning || outboundMode == Mode.direct) {
    return const HomeEgressProbePlan(
      targetMode: DiagnosticRouteMode.localDirect,
      requiresProxyPortVerification: false,
      routeLabel: '本地网络直连',
    );
  }
  final label = activeNodeName.trim().isNotEmpty
      ? '${activeCore.displayName} · ${activeNodeName.trim()}'
      : activeCore.displayName;
  return HomeEgressProbePlan(
    targetMode: DiagnosticRouteMode.currentProxy,
    requiresProxyPortVerification: !isIOS,
    routeLabel: label,
  );
}

/// Validates whether a chain proxy's detected exit IP accidentally matches the
/// relay hop's literal IP instead of a distinct landing server IP.
String? detectChainRelayLeakWarning({
  required String detectedExitIp,
  required List<ChainHopNode> chainHops,
}) {
  if (chainHops.length < 4 || detectedExitIp.trim().isEmpty) return null;
  final relayHop = chainHops.where((h) => h.role == '前置中转节点').firstOrNull;
  final landingHop = chainHops.where((h) => h.role == '最终落地节点').firstOrNull;
  if (relayHop == null || landingHop == null) return null;
  String hostOf(String serverPort) {
    final s = serverPort.trim();
    if (s.startsWith('[')) {
      final end = s.indexOf(']');
      return end > 1 ? s.substring(1, end) : s;
    }
    final idx = s.lastIndexOf(':');
    return idx > 0 ? s.substring(0, idx) : s;
  }

  final relayHost = hostOf(relayHop.server);
  final landingHost = hostOf(landingHop.server);
  if (relayHost.isNotEmpty &&
      relayHost == detectedExitIp.trim() &&
      landingHost.isNotEmpty &&
      landingHost != relayHost) {
    return '实测出口 IP 与前置中转节点（${relayHop.name}）一致，未观察到独立落地出口，请检查链式代理配置';
  }
  return null;
}

/// Live state for Entry Point #1: Home Real-Time Actual Exit IP Card.
///
/// Strictly tracks the device's *actual* public egress IP (never pre-populated
/// from an unconnected node selection or manual node quality check).
class HomeExitCardState {
  final bool isLoading;
  final ActualEgressMode actualMode;
  final OneIpProfile? profile;
  final String? verifiedCoreName;
  final String? verifiedNodeName;
  final String? statusNotice;
  final String? error;
  final List<ChainHopNode> activeChain;
  final String? chainWarning;

  const HomeExitCardState({
    this.isLoading = false,
    this.actualMode = ActualEgressMode.localDirect,
    this.profile,
    this.verifiedCoreName,
    this.verifiedNodeName,
    this.statusNotice,
    this.error,
    this.activeChain = const [],
    this.chainWarning,
  });

  bool get isVerifiedProxy =>
      actualMode == ActualEgressMode.verifiedProxy && profile != null;

  HomeExitCardState copyWith({
    bool? isLoading,
    ActualEgressMode? actualMode,
    OneIpProfile? profile,
    bool clearProfile = false,
    String? verifiedCoreName,
    bool clearVerifiedCore = false,
    String? verifiedNodeName,
    bool clearVerifiedNode = false,
    String? statusNotice,
    bool clearStatusNotice = false,
    String? error,
    bool clearError = false,
    List<ChainHopNode>? activeChain,
    String? chainWarning,
    bool clearChainWarning = false,
  }) {
    return HomeExitCardState(
      isLoading: isLoading ?? this.isLoading,
      actualMode: actualMode ?? this.actualMode,
      profile: clearProfile ? null : (profile ?? this.profile),
      verifiedCoreName: clearVerifiedCore
          ? null
          : (verifiedCoreName ?? this.verifiedCoreName),
      verifiedNodeName: clearVerifiedNode
          ? null
          : (verifiedNodeName ?? this.verifiedNodeName),
      statusNotice:
          clearStatusNotice ? null : (statusNotice ?? this.statusNotice),
      error: clearError ? null : (error ?? this.error),
      activeChain: activeChain ?? this.activeChain,
      chainWarning:
          clearChainWarning ? null : (chainWarning ?? this.chainWarning),
    );
  }
}

class HomeExitCardNotifier extends Notifier<HomeExitCardState> {
  CancelToken? _cancelToken;
  Timer? _periodicTimer;
  Timer? _debounceTimer;
  int _generation = 0;

  @override
  HomeExitCardState build() {
    ref.listen<DiagnosticsSettings>(diagnosticsSettingsProvider, (_, next) {
      _syncPeriodicTimer(next);
    });

    // Rule 3 & 6: React to actual proxy start / stop transitions.
    ref.listen<bool>(
      runTimeProvider.select((t) => t != null),
      (prev, isRunning) {
        if (prev == isRunning) return;
        if (!isRunning) {
          onProxyStopped();
        } else {
          scheduleActualExitCheck(
            delay: const Duration(milliseconds: 750),
            clearStaleProxy: false,
            force: true,
          );
        }
      },
    );

    // Rule 4 & 7: Wait for core switch (or rollback) to finish before probing.
    ref.listen<(CoreKind, bool)>(
      coreManagerProvider.select((s) => (s.activeCore, s.isBusy)),
      (prev, next) {
        final (nextCore, nextBusy) = next;
        final prevBusy = prev?.$2 ?? false;
        final prevCore = prev?.$1;
        if (nextBusy) {
          _cancelActiveProbe();
          return;
        }
        if (prevBusy || (prevCore != null && prevCore != nextCore)) {
          scheduleActualExitCheck(
            delay: const Duration(milliseconds: 800),
            clearStaleProxy: true,
            force: true,
          );
        }
      },
    );

    // Rule 4: Re-verify when outbound mode / mixedPort changes while active.
    ref.listen<(Mode, int)>(
      patchClashConfigProvider.select((s) => (s.mode, s.mixedPort)),
      (prev, next) {
        if (prev == null || prev == next) return;
        final isRunning = ref.read(runTimeProvider) != null;
        if (isRunning || next.$1 == Mode.direct) {
          scheduleActualExitCheck(
            delay: const Duration(milliseconds: 650),
            clearStaleProxy: true,
            force: true,
          );
        }
      },
    );

    ref.onDispose(() {
      _debounceTimer?.cancel();
      _cancelToken?.cancel();
      _periodicTimer?.cancel();
    });

    // Rule 1: Automatically probe real local public IP on app startup
    // (never waiting for proxy start, never using selected node state).
    _debounceTimer = Timer(
      const Duration(milliseconds: 900),
      () => unawaited(refresh(force: false)),
    );

    return const HomeExitCardState(
      isLoading: true,
      actualMode: ActualEgressMode.localDirect,
    );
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

  void _cancelActiveProbe() {
    _generation++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _cancelToken?.cancel();
    _cancelToken = null;
  }

  void cancel() {
    _cancelActiveProbe();
    if (state.isLoading) {
      state = state.copyWith(isLoading: false);
    }
  }

  /// Rule 6: Called immediately when proxy stops — invalidates stale proxy exit
  /// and restores real local public IP + quality detection immediately.
  void onProxyStopped() {
    _cancelActiveProbe();
    state = const HomeExitCardState(
      isLoading: true,
      actualMode: ActualEgressMode.localDirect,
      statusNotice: '代理已停止，正在恢复本地网络出口检测…',
    );
    unawaited(refresh(force: true));
  }

  /// Rule 4: Called ONLY after a node/group switch has actually succeeded.
  /// Rule 2: Ignored completely when proxy is NOT running!
  void onProxyRouteSwitched() {
    final isRunning = ref.read(runTimeProvider) != null;
    if (!isRunning) return;
    scheduleActualExitCheck(
      delay: const Duration(milliseconds: 700),
      clearStaleProxy: false,
      force: true,
    );
  }

  /// Rule 7: Called when proxy start fails or core switch fails/rolls back —
  /// clears any stale proxy exit and re-confirms real network state.
  void onRuntimeFailure(String reason) {
    _cancelActiveProbe();
    state = HomeExitCardState(
      isLoading: true,
      actualMode: ActualEgressMode.localDirect,
      statusNotice: '$reason，正在重新确认真实网络出口…',
    );
    scheduleActualExitCheck(
      delay: const Duration(milliseconds: 350),
      clearStaleProxy: true,
      force: true,
    );
  }

  void scheduleActualExitCheck({
    Duration delay = const Duration(milliseconds: 700),
    bool clearStaleProxy = false,
    bool force = true,
  }) {
    _debounceTimer?.cancel();
    if (clearStaleProxy && state.actualMode == ActualEgressMode.verifiedProxy) {
      state = state.copyWith(
        clearProfile: true,
        clearVerifiedNode: true,
        clearChainWarning: true,
        isLoading: true,
      );
    }
    _debounceTimer = Timer(delay, () => unawaited(refresh(force: force)));
  }

  Future<bool> _verifyLocalProxySocket(int port) async {
    if (port < 1 || port > 65535) return false;
    try {
      final sock = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 1200),
      );
      sock.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> refresh({bool force = false}) async {
    _cancelActiveProbe();
    final gen = _generation;
    final token = _cancelToken = CancelToken();

    final settings = ref.read(diagnosticsSettingsProvider);
    final coreState = ref.read(coreManagerProvider);
    final isRunning = ref.read(runTimeProvider) != null;
    final patchCfg = ref.read(patchClashConfigProvider);
    final mainGroup = ref.read(currentMainGroupNameProvider);
    final activeNode = (patchCfg.mode == Mode.direct)
        ? ''
        : (mainGroup != null
              ? ref.read(getProxyCardStateProvider(mainGroup)).proxyName
              : '');

    final plan = decideHomeEgressPlan(
      isProxyRunning: isRunning,
      isCoreBusy: coreState.isBusy,
      outboundMode: patchCfg.mode,
      activeCore: coreState.activeCore,
      activeNodeName: activeNode,
      isIOS: system.isIOS,
    );
    if (plan.shouldWait) return;

    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearChainWarning: true,
      // Never retain stale proxy profile when probing local direct!
      clearProfile: plan.targetMode == DiagnosticRouteMode.localDirect &&
          state.actualMode == ActualEgressMode.verifiedProxy,
      clearVerifiedNode: plan.targetMode == DiagnosticRouteMode.localDirect,
    );

    // Build configured chain ONLY when proxy is genuinely running (for Rule 5).
    List<ChainHopNode> chainHops = const [];
    if (plan.targetMode == DiagnosticRouteMode.currentProxy &&
        activeNode.isNotEmpty) {
      try {
        final profileId = ref.read(currentProfileIdProvider);
        String? yaml;
        if (profileId != null && profileId.isNotEmpty) {
          final file = File(await appPath.getProfilePath(profileId));
          if (await file.exists()) yaml = await file.readAsString();
        }
        chainHops = CoreDiagnosticsAdapter.buildConfiguredChain(
          landingNodeName: activeNode,
          profileYaml: yaml,
          libraryNodes: ref.read(nodesProvider),
          targetHost: Uri.parse(settings.serviceBaseUrl).host,
        );
      } catch (_) {}
    }

    // Path A: Proxy is active -> MUST verify port/tunnel AND real proxy egress!
    if (plan.targetMode == DiagnosticRouteMode.currentProxy) {
      var proxyReady = true;
      if (plan.requiresProxyPortVerification) {
        proxyReady = await _verifyLocalProxySocket(patchCfg.mixedPort);
      }
      if (gen != _generation || token.isCancelled) return;

      if (proxyReady) {
        final proxyDirective = system.isIOS
            ? 'DIRECT' // iOS PacketTunnel routes system sockets via NE VPN
            : 'PROXY 127.0.0.1:${patchCfg.mixedPort}';
        try {
          final profile = await oneIpDiagnosticsClient.fetchCurrentExit(
            baseUrl: settings.serviceBaseUrl,
            proxyDirective: proxyDirective,
            coreKind: coreState.activeCore,
            routeMode: chainHops.length >= 4
                ? DiagnosticRouteMode.chainProxy
                : DiagnosticRouteMode.currentProxy,
            routeLabel: plan.routeLabel,
            includeDualStack: true,
            forceRefresh: force,
            cancelToken: token,
          );
          if (gen != _generation || token.isCancelled) return;
          final chainWarn = detectChainRelayLeakWarning(
            detectedExitIp: profile.ip,
            chainHops: chainHops,
          );
          state = HomeExitCardState(
            isLoading: false,
            actualMode: ActualEgressMode.verifiedProxy,
            profile: profile,
            verifiedCoreName: coreState.activeCore.displayName,
            verifiedNodeName: activeNode.isNotEmpty ? activeNode : null,
            activeChain: chainHops,
            chainWarning: chainWarn,
          );
          unawaited(_recordHomeHistory(profile, coreState.activeCore, plan.routeLabel));
          return;
        } on DioException catch (e) {
          if (e.type == DioExceptionType.cancel || gen != _generation) return;
          // Fall through to Rule 7 real-network confirmation below!
        } catch (_) {
          if (gen != _generation) return;
          // Fall through to Rule 7 real-network confirmation below!
        }
      }

      // Rule 7: Proxy port wasn't ready OR proxy exit probe failed!
      // NEVER keep showing stale proxy exit — confirm real DIRECT network state!
      try {
        final directFallback = await oneIpDiagnosticsClient.fetchCurrentExit(
          baseUrl: settings.serviceBaseUrl,
          proxyDirective: 'DIRECT',
          coreKind: coreState.activeCore,
          routeMode: DiagnosticRouteMode.localDirect,
          routeLabel: '本地网络直连（代理验证未通过）',
          includeDualStack: true,
          forceRefresh: true,
          cancelToken: token,
        );
        if (gen != _generation || token.isCancelled) return;
        state = HomeExitCardState(
          isLoading: false,
          actualMode: ActualEgressMode.proxyFallbackLocal,
          profile: directFallback,
          verifiedCoreName: coreState.activeCore.displayName,
          statusNotice: proxyReady
              ? '代理出口探测超时或失败，已重新确认当前真实本地网络出口'
              : '本机代理端口 ${patchCfg.mixedPort} 未就绪，当前展示实测本地网络出口',
          activeChain: const [],
        );
        return;
      } catch (e) {
        if (gen != _generation || token.isCancelled) return;
        state = HomeExitCardState(
          isLoading: false,
          actualMode: ActualEgressMode.networkOffline,
          error: '代理与本地网络均无法连接检测服务，请检查网络状态',
          statusNotice: '已清除失效出口信息',
          activeChain: const [],
        );
        return;
      }
    }

    // Path B: Proxy is NOT running (or Mode.direct) -> ALWAYS probe real local DIRECT!
    try {
      final localProfile = await oneIpDiagnosticsClient.fetchCurrentExit(
        baseUrl: settings.serviceBaseUrl,
        proxyDirective: 'DIRECT',
        coreKind: coreState.activeCore,
        routeMode: DiagnosticRouteMode.localDirect,
        routeLabel: '本地网络直连',
        includeDualStack: true,
        forceRefresh: force,
        cancelToken: token,
      );
      if (gen != _generation || token.isCancelled) return;
      state = HomeExitCardState(
        isLoading: false,
        actualMode: ActualEgressMode.localDirect,
        profile: localProfile,
        verifiedCoreName: coreState.activeCore.displayName,
        activeChain: const [],
      );
      unawaited(_recordHomeHistory(localProfile, coreState.activeCore, '本地网络直连'));
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || gen != _generation) return;
      state = HomeExitCardState(
        isLoading: false,
        actualMode: ActualEgressMode.networkOffline,
        error: '无法获取本地公网出口：${e.message ?? '网络异常'}',
        activeChain: const [],
      );
    } catch (e) {
      if (gen != _generation) return;
      state = HomeExitCardState(
        isLoading: false,
        actualMode: ActualEgressMode.networkOffline,
        error: '无法获取本地公网出口：$e',
        activeChain: const [],
      );
    }
  }

  Future<void> _recordHomeHistory(
    OneIpProfile profile,
    CoreKind core,
    String routeLabel,
  ) async {
    await ref.read(diagnosticsHistoryProvider.notifier).addEntry(
      DiagnosticHistoryEntry(
        id: 'exit-${DateTime.now().millisecondsSinceEpoch}',
        kind: 'home_exit',
        title: profile.routeMode == DiagnosticRouteMode.localDirect
            ? '首页本地出口检测'
            : '首页代理出口检测',
        exitIp: profile.ip,
        region: profile.locationText.isNotEmpty
            ? profile.locationText
            : profile.countryCode,
        coreName: core.displayName,
        routeLabel: routeLabel,
        summary:
            '${profile.asnLabel} ${profile.isp} · ${profile.networkClass.label(isZh: true)} · 风险 ${profile.riskScore ?? '未知'} · 纯净 ${profile.purityScore ?? '未知'}',
        timestamp: profile.checkedAt,
      ),
    );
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
