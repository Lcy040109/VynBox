import 'dart:async';
import 'dart:math' as math;

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/pages/speed_test.dart';
import 'package:bett_box/pages/toolbox/traffic_stats.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/connection/connections.dart';
import 'package:bett_box/views/core_manager.dart';
import 'package:bett_box/views/profiles/add_profile.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show Intl;
import 'package:material_ui/material_ui.dart';

import 'core_status_dialog.dart';
import 'country_landmark_art.dart';
import 'profile_info.dart';
import 'quick_options.dart';
import 'start_button.dart';
import 'traffic_beat_chart.dart';

/// Shared live telemetry snapshot read by all fused dashboard styles.
class _FusedDashboardData {
  final bool isStart;
  final bool displayStart;
  final bool isBusy;
  final bool isSmartStopped;
  final bool hasProfile;
  final bool canPress;
  final CoreKind activeCore;
  final CoreConfigMode configMode;
  final String? profileName;
  final Mode outboundMode;
  final String? groupName;
  final String nodeName;
  final int? delayMs;
  final bool tunEnabled;
  final bool systemProxyEnabled;
  final int mixedPort;

  const _FusedDashboardData({
    required this.isStart,
    required this.displayStart,
    required this.isBusy,
    required this.isSmartStopped,
    required this.hasProfile,
    required this.canPress,
    required this.activeCore,
    required this.configMode,
    required this.profileName,
    required this.outboundMode,
    required this.groupName,
    required this.nodeName,
    required this.delayMs,
    required this.tunEnabled,
    required this.systemProxyEnabled,
    required this.mixedPort,
  });

  String intakeLabel(bool isZh) {
    if (system.isAndroid || system.isIOS) {
      return tunEnabled ? 'VPN' : (isZh ? '代理 :$mixedPort' : 'Proxy :$mixedPort');
    }
    if (tunEnabled && systemProxyEnabled) {
      return 'TUN + ${isZh ? '系统代理' : 'Proxy'}';
    }
    if (tunEnabled) return 'TUN';
    if (systemProxyEnabled) {
      return '${isZh ? '系统代理' : 'System Proxy'} :$mixedPort';
    }
    return ':$mixedPort';
  }
}

mixin _FusedDashboardMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T>, StartToggleMixin<T> {
  int _connectionsTotal = 0;
  int _connectionsTcp = 0;
  int _connectionsUdp = 0;
  int _memoryBytes = 0;
  bool _pollingTelemetry = false;
  bool _testingDelay = false;
  Timer? _initPollTimer;

  @override
  void initState() {
    super.initState();
    dashboardRefreshManager.tick2s.addListener(_pollRuntimeTelemetry);
    _initPollTimer = Timer(
      const Duration(milliseconds: 600),
      _pollRuntimeTelemetry,
    );
  }

  @override
  void dispose() {
    _initPollTimer?.cancel();
    dashboardRefreshManager.tick2s.removeListener(_pollRuntimeTelemetry);
    super.dispose();
  }

  Future<void> _pollRuntimeTelemetry() async {
    if (!mounted || _pollingTelemetry) return;
    if (!TickerMode.getValuesNotifier(context).value.enabled) return;
    final running = ref.read(runTimeProvider) != null;
    if (!running) {
      if (_connectionsTotal != 0 || _memoryBytes != 0) {
        setState(() {
          _connectionsTotal = 0;
          _connectionsTcp = 0;
          _connectionsUdp = 0;
          _memoryBytes = 0;
        });
      }
      return;
    }
    _pollingTelemetry = true;
    try {
      final summary = await clashCore.getConnectionsSummary();
      final mem = await clashCore.getMemory();
      if (!mounted) return;
      if (summary.total != _connectionsTotal ||
          summary.tcp != _connectionsTcp ||
          summary.udp != _connectionsUdp ||
          (mem > 0 && mem != _memoryBytes)) {
        setState(() {
          _connectionsTotal = summary.total;
          _connectionsTcp = summary.tcp;
          _connectionsUdp = summary.udp;
          if (mem > 0) _memoryBytes = mem;
        });
      }
    } catch (_) {
      // Keep last valid real reading; never fabricate values.
    } finally {
      _pollingTelemetry = false;
    }
  }

  _FusedDashboardData watchDashboardData() {
    final startState = ref.watch(startButtonSelectorStateProvider);
    final isSmartStopped = ref.watch(isSmartStoppedProvider);
    final isRestarting = ref.watch(isRestartingCoreProvider);
    final isStart = ref.watch(runTimeProvider.select((t) => t != null));
    final displayStart = isSmartStopped ? false : (optimisticStart ?? isStart);
    final isBusy = !startState.isInit || isToggling || isRestarting;
    final canPress =
        startState.isInit && startState.hasProfile && !isToggling && !isRestarting;

    final coreState = ref.watch(coreManagerProvider);
    final profile = ref.watch(currentProfileProvider);
    final outboundMode = ref.watch(
      patchClashConfigProvider.select((s) => s.mode),
    );
    final mixedPort = ref.watch(
      patchClashConfigProvider.select((s) => s.mixedPort),
    );
    final tunEnabled = system.isAndroid
        ? ref.watch(vpnSettingProvider.select((s) => s.enable))
        : ref.watch(patchClashConfigProvider.select((s) => s.tun.enable));
    final systemProxyEnabled = system.isAndroid
        ? ref.watch(vpnSettingProvider.select((s) => s.systemProxy))
        : ref.watch(networkSettingProvider.select((s) => s.systemProxy));

    final groupName = ref.watch(currentMainGroupNameProvider);
    String nodeName;
    int? delayMs;
    if (outboundMode == Mode.direct) {
      nodeName = appLocalizations.direct;
      delayMs = null;
    } else if (groupName != null) {
      nodeName = ref.watch(
        getProxyCardStateProvider(groupName).select((s) => s.proxyName),
      );
      delayMs = ref.watch(getDelayProvider(proxyName: groupName));
    } else {
      nodeName = profile?.label ?? appLocalizations.checkOrAddProfile;
      delayMs = null;
    }

    return _FusedDashboardData(
      isStart: isStart,
      displayStart: displayStart,
      isBusy: isBusy,
      isSmartStopped: isSmartStopped,
      hasProfile: startState.hasProfile,
      canPress: canPress,
      activeCore: coreState.activeCore,
      configMode: coreState.configMode,
      profileName: profile?.label ?? profile?.id,
      outboundMode: outboundMode,
      groupName: groupName,
      nodeName: nodeName.isEmpty ? (groupName ?? appLocalizations.proxies) : nodeName,
      delayMs: delayMs,
      tunEnabled: tunEnabled,
      systemProxyEnabled: systemProxyEnabled,
      mixedPort: mixedPort,
    );
  }

  String formatRunTime(int? timeStamp) {
    if (timeStamp == null) return '00:00:00';
    final diff = timeStamp / 1000;
    var inHours = (diff / 3600).floor();
    var inMinutes = (diff / 60 % 60).floor();
    var inSeconds = (diff % 60).floor();
    if (inHours > 999) {
      inHours = 999;
      inMinutes = 59;
      inSeconds = 59;
    }
    final h = inHours < 100
        ? inHours.toString().padLeft(2, '0')
        : inHours.toString().padLeft(3, '0');
    return '$h:${inMinutes.toString().padLeft(2, '0')}:${inSeconds.toString().padLeft(2, '0')}';
  }

  void handlePrimaryPowerTap(_FusedDashboardData data) {
    if (data.isBusy) return;
    if (data.canPress) {
      unawaited(toggleStart());
      return;
    }
    if (!data.hasProfile) {
      showExtend(
        context,
        builder: (_, type) => AdaptiveSheetScaffold(
          type: type,
          body: AddProfileView(context: context),
          title: appLocalizations.add,
        ),
      );
    }
  }

  void openCoreManager() {
    showExtend(
      context,
      props: const ExtendProps(forceFull: true),
      builder: (_, type) => AdaptiveSheetScaffold(
        type: type,
        title: appLocalizations.coreManagement,
        body: const CoreManagerView(),
      ),
    );
  }

  void openConnections() {
    showExtend(
      context,
      builder: (_, _) => const ConnectionsView(respectCurrentPage: false),
    );
  }

  void openActiveNodePicker(_FusedDashboardData data) {
    if (data.groupName != null && data.outboundMode != Mode.direct) {
      showGroupProxySheet(context, data.groupName!);
    } else {
      globalState.appController.toPage(PageLabel.proxies);
    }
  }

  Future<void> triggerDelayTest(_FusedDashboardData data) async {
    if (_testingDelay || data.groupName == null || data.outboundMode == Mode.direct) {
      return;
    }
    final appController = globalState.appController;
    final cardState = appController.getProxyCardState(data.groupName!);
    if (cardState.proxyName.isEmpty) return;
    final url = appController.getRealTestUrl(cardState.testUrl);
    setState(() => _testingDelay = true);
    try {
      appController.setDelay(
        Delay(url: url, name: cardState.proxyName, value: 0),
      );
      final delay = await clashCore.getDelay(url, cardState.proxyName);
      appController.setDelay(delay);
    } catch (_) {
      // Keep error silent; real timeout state will show.
    } finally {
      if (mounted) setState(() => _testingDelay = false);
    }
  }
}

// =============================================================================
// 1. LANDMARK PANORAMA DASHBOARD (城市地标全景)
// =============================================================================

class LandmarkDashboardView extends ConsumerStatefulWidget {
  final double topRise;
  final double bottomReserve;

  const LandmarkDashboardView({
    super.key,
    required this.topRise,
    required this.bottomReserve,
  });

  @override
  ConsumerState<LandmarkDashboardView> createState() =>
      _LandmarkDashboardViewState();
}

class _LandmarkDashboardViewState extends ConsumerState<LandmarkDashboardView>
    with StartToggleMixin, _FusedDashboardMixin {
  @override
  Widget build(BuildContext context) {
    final data = watchDashboardData();
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final accent = scheme.primary;

    return ValueListenableBuilder<NetworkDetectionState>(
      valueListenable: detectionState.state,
      builder: (context, netState, _) {
        final countryCode = resolveLandmarkCountryCode(
          liveCountryCode: netState.ipInfo?.countryCode,
          activeNodeName: data.nodeName,
          useProxyExit: data.outboundMode != Mode.direct,
        );
        final flag = countryCodeToFlagEmoji(countryCode);
        final cityLabel = landmarkCityLabel(countryCode, isZh: isZh);
        final statusColor = data.displayStart
            ? (isDark ? const Color(0xFF34D399) : const Color(0xFF15803D))
            : scheme.outline;
        final statusLabel = data.isSmartStopped
            ? appLocalizations.coreSuspended
            : data.isBusy
            ? (isZh ? '正在切换…' : 'Updating…')
            : data.displayStart
            ? (isZh ? '已连接' : 'Connected')
            : !data.hasProfile
            ? appLocalizations.checkOrAddProfile
            : (isZh ? '待连接' : 'Ready');

        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;
            final maxWidth = math.min(constraints.maxWidth, 1080.0);

            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: SingleChildScrollView(
                  padding: EdgeInsets.only(
                    top: widget.topRise,
                    bottom: 20 + widget.bottomReserve,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Panoramic tinted sky + hero header + city skyline
                      Container(
                        margin: EdgeInsets.symmetric(horizontal: isWide ? 16 : 0),
                        decoration: BoxDecoration(
                          borderRadius: isWide
                              ? BorderRadius.circular(28)
                              : const BorderRadius.vertical(
                                  bottom: Radius.circular(0),
                                ),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              accent.withValues(alpha: isDark ? 0.16 : 0.10),
                              accent.withValues(alpha: isDark ? 0.05 : 0.03),
                              scheme.surface,
                            ],
                            stops: const [0.0, 0.55, 1.0],
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                              child: Row(
                                children: [
                                  // Status + Node info
                                  Expanded(
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(14),
                                      onTap: () => openActiveNodePicker(data),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 4,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                _StatusDot(
                                                  color: statusColor,
                                                  pulsing: data.displayStart,
                                                ),
                                                const SizedBox(width: 7),
                                                Text(
                                                  statusLabel,
                                                  style: context
                                                      .textTheme
                                                      .labelMedium
                                                      ?.copyWith(
                                                        color: statusColor,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                ),
                                                const SizedBox(width: 8),
                                                if (data.displayStart)
                                                  ValueListenableBuilder<int>(
                                                    valueListenable:
                                                        dashboardRefreshManager
                                                            .tick1s,
                                                    builder: (_, _, _) => Text(
                                                      formatRunTime(
                                                        ref.read(
                                                          runTimeProvider,
                                                        ),
                                                      ),
                                                      style: context
                                                          .textTheme
                                                          .labelMedium
                                                          ?.copyWith(
                                                            color: scheme
                                                                .onSurfaceVariant,
                                                            fontFeatures: const [
                                                              FontFeature
                                                                  .tabularFigures(),
                                                            ],
                                                          ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                if (flag.isNotEmpty) ...[
                                                  Text(
                                                    flag,
                                                    style: const TextStyle(
                                                      fontSize: 20,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                ],
                                                Flexible(
                                                  child: EmojiText(
                                                    data.nodeName,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: context
                                                        .textTheme
                                                        .headlineSmall
                                                        ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          letterSpacing: -0.3,
                                                        ),
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                                Icon(
                                                  Icons.chevron_right_rounded,
                                                  size: 20,
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                Text(
                                                  cityLabel,
                                                  style: context
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: scheme
                                                            .onSurfaceVariant,
                                                      ),
                                                ),
                                                VynBoxLatencyBadge(
                                                  delayMs: data.delayMs,
                                                  testing: _testingDelay,
                                                  onTap: () => unawaited(
                                                    triggerDelayTest(data),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  // Pill Connect / Disconnect Action
                                  _PillPowerButton(
                                    connected: data.displayStart,
                                    busy: data.isBusy,
                                    hasProfile: data.hasProfile,
                                    onTap: () => handlePrimaryPowerTap(data),
                                  ),
                                ],
                              ),
                            ),
                            // Full-bleed panoramic city skyline
                            CountryLandmarkArt(
                              countryCode: countryCode,
                              accentColor: accent,
                              isDark: isDark,
                              connected: data.displayStart,
                              height: isWide ? 196 : 168,
                            ),
                          ],
                        ),
                      ),
                      // Continuous rounded telemetry deck overlapping the skyline floor
                      Transform.translate(
                        offset: const Offset(0, -18),
                        child: Container(
                          margin: EdgeInsets.symmetric(
                            horizontal: isWide ? 16 : 12,
                          ),
                          padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(
                              color: scheme.outlineVariant.withValues(
                                alpha: isDark ? 0.36 : 0.55,
                              ),
                            ),
                            boxShadow: isDark
                                ? null
                                : [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.04,
                                      ),
                                      blurRadius: 18,
                                      offset: const Offset(0, 6),
                                    ),
                                  ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Dynamic 5-core strip + intake pill
                              Row(
                                children: [
                                  Expanded(
                                    child: VynBoxCoreCapabilityStrip(
                                      activeCore: data.activeCore,
                                      configMode: data.configMode,
                                      onTap: openCoreManager,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _CompactMetaPill(
                                    icon: Icons.vpn_lock_rounded,
                                    label: data.intakeLabel(isZh),
                                    onTap: () => showNetworkSheet(context),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              // Outbound mode segmented control
                              _OutboundModeSegmentBar(
                                current: data.outboundMode,
                              ),
                              const SizedBox(height: 14),
                              if (isWide)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 6,
                                      child: _LiveSpeedAndChartPanel(
                                        chartHeight: 96,
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      flex: 5,
                                      child: Column(
                                        children: [
                                          _EgressIpStrip(
                                            netState: netState,
                                            compact: false,
                                          ),
                                          const SizedBox(height: 10),
                                          _ProfileQuickRow(
                                            profileName: data.profileName,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                )
                              else ...[
                                _LiveSpeedAndChartPanel(chartHeight: 84),
                                const SizedBox(height: 12),
                                _EgressIpStrip(
                                  netState: netState,
                                  compact: false,
                                ),
                                const SizedBox(height: 10),
                                _ProfileQuickRow(profileName: data.profileName),
                              ],
                              const SizedBox(height: 14),
                              Divider(
                                height: 1,
                                color: scheme.outlineVariant.withValues(
                                  alpha: 0.35,
                                ),
                              ),
                              const SizedBox(height: 12),
                              _TelemetryFooterRow(
                                connectionsTotal: _connectionsTotal,
                                connectionsTcp: _connectionsTcp,
                                connectionsUdp: _connectionsUdp,
                                memoryBytes: _memoryBytes,
                                onOpenConnections: openConnections,
                                onOpenMemory: () =>
                                    showCoreStatusDialog(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

// =============================================================================
// 2. SPOTLIGHT HERO DASHBOARD (沉浸聚光)
// =============================================================================

class SpotlightDashboardView extends ConsumerStatefulWidget {
  final double topRise;
  final double bottomReserve;

  const SpotlightDashboardView({
    super.key,
    required this.topRise,
    required this.bottomReserve,
  });

  @override
  ConsumerState<SpotlightDashboardView> createState() =>
      _SpotlightDashboardViewState();
}

class _SpotlightDashboardViewState extends ConsumerState<SpotlightDashboardView>
    with StartToggleMixin, _FusedDashboardMixin {
  @override
  Widget build(BuildContext context) {
    final data = watchDashboardData();
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    return ValueListenableBuilder<NetworkDetectionState>(
      valueListenable: detectionState.state,
      builder: (context, netState, _) {
        final countryCode = resolveLandmarkCountryCode(
          liveCountryCode: netState.ipInfo?.countryCode,
          activeNodeName: data.nodeName,
          useProxyExit: data.outboundMode != Mode.direct,
        );
        final flag = countryCodeToFlagEmoji(countryCode);
        final statusColor = data.displayStart
            ? scheme.primary
            : scheme.onSurfaceVariant;

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                widget.topRise + 8,
                16,
                20 + widget.bottomReserve,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Upper ambient radial spotlight stage
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(30),
                      gradient: RadialGradient(
                        center: const Alignment(0, -0.15),
                        radius: 0.92,
                        colors: [
                          scheme.primary.withValues(
                            alpha: data.displayStart
                                ? (isDark ? 0.24 : 0.16)
                                : (isDark ? 0.10 : 0.06),
                          ),
                          scheme.surfaceContainerLow,
                        ],
                      ),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(
                          alpha: isDark ? 0.36 : 0.50,
                        ),
                      ),
                    ),
                    child: Column(
                      children: [
                        // Top status + active core pill
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _StatusDot(
                                  color: statusColor,
                                  pulsing: data.displayStart,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  data.displayStart
                                      ? (isZh ? '代理运行中' : 'Connected')
                                      : data.isBusy
                                      ? (isZh ? '正在切换…' : 'Switching…')
                                      : (isZh ? '点击开启连接' : 'Tap to Connect'),
                                  style: context.textTheme.labelLarge?.copyWith(
                                    color: statusColor,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            _CompactMetaPill(
                              icon: Icons.memory_rounded,
                              label: data.activeCore.displayName,
                              onTap: openCoreManager,
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        // 3D layered frosted prism power hero
                        _SpotlightPowerPrism(
                          connected: data.displayStart,
                          busy: data.isBusy,
                          onTap: () => handlePrimaryPowerTap(data),
                        ),
                        const SizedBox(height: 18),
                        // Large tabular uptime readout
                        ValueListenableBuilder<int>(
                          valueListenable: dashboardRefreshManager.tick1s,
                          builder: (_, _, _) {
                            final runTime = ref.read(runTimeProvider);
                            return Text(
                              data.displayStart
                                  ? formatRunTime(runTime)
                                  : '00:00:00',
                              style: context.textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.2,
                                color: data.displayStart
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant.withValues(
                                        alpha: 0.55,
                                      ),
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          children: [
                            _CompactMetaPill(
                              icon: Icons.vpn_lock_rounded,
                              label: data.intakeLabel(isZh),
                              onTap: () => showNetworkSheet(context),
                            ),
                            if (netState.ipInfo != null)
                              _CompactMetaPill(
                                icon: Icons.public_rounded,
                                label:
                                    '${countryCodeToFlagEmoji(netState.ipInfo!.countryCode)} ${netState.ipInfo!.ip}',
                                onTap: () {
                                  final raw = detectionState.rawIpInfo;
                                  if (raw != null) {
                                    showIpDetailDialog(
                                      context,
                                      raw.ip,
                                      preloaded: raw,
                                      showRisk:
                                          detectionState.riskyIp.value ==
                                          raw.ip,
                                    );
                                  }
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Lower elevated telemetry deck
                  Container(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(
                          alpha: isDark ? 0.36 : 0.52,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Active node + flag + delay card
                        Material(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: isDark ? 0.45 : 0.60,
                          ),
                          borderRadius: BorderRadius.circular(18),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => openActiveNodePicker(data),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    flag.isNotEmpty ? flag : '🌐',
                                    style: const TextStyle(fontSize: 22),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          data.profileName ??
                                              appLocalizations.currentSelection,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.textTheme.labelSmall
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                        const SizedBox(height: 2),
                                        EmojiText(
                                          data.nodeName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.textTheme.titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  VynBoxLatencyBadge(
                                    delayMs: data.delayMs,
                                    testing: _testingDelay,
                                    onTap: () =>
                                        unawaited(triggerDelayTest(data)),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        VynBoxCoreCapabilityStrip(
                          activeCore: data.activeCore,
                          configMode: data.configMode,
                          onTap: openCoreManager,
                        ),
                        const SizedBox(height: 14),
                        _OutboundModeSegmentBar(current: data.outboundMode),
                        const SizedBox(height: 14),
                        _LiveSpeedAndChartPanel(chartHeight: 88),
                        const SizedBox(height: 12),
                        Divider(
                          height: 1,
                          color: scheme.outlineVariant.withValues(alpha: 0.35),
                        ),
                        const SizedBox(height: 12),
                        _TelemetryFooterRow(
                          connectionsTotal: _connectionsTotal,
                          connectionsTcp: _connectionsTcp,
                          connectionsUdp: _connectionsUdp,
                          memoryBytes: _memoryBytes,
                          onOpenConnections: openConnections,
                          onOpenMemory: () => showCoreStatusDialog(context),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// =============================================================================
// 3. MINIMAL SWISS LIST DASHBOARD (极简列表)
// =============================================================================

class MinimalDashboardView extends ConsumerStatefulWidget {
  final double topRise;
  final double bottomReserve;

  const MinimalDashboardView({
    super.key,
    required this.topRise,
    required this.bottomReserve,
  });

  @override
  ConsumerState<MinimalDashboardView> createState() =>
      _MinimalDashboardViewState();
}

class _MinimalDashboardViewState extends ConsumerState<MinimalDashboardView>
    with StartToggleMixin, _FusedDashboardMixin {
  @override
  Widget build(BuildContext context) {
    final data = watchDashboardData();
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final cap = CoreRegistry.adapterFor(data.activeCore).capability;
    final capSummary = VynBoxCoreCapabilityStrip.capabilityTags(
      cap,
      data.configMode,
      isZh: isZh,
    ).join(' · ');

    return ValueListenableBuilder<NetworkDetectionState>(
      valueListenable: detectionState.state,
      builder: (context, netState, _) {
        final countryCode = resolveLandmarkCountryCode(
          liveCountryCode: netState.ipInfo?.countryCode,
          activeNodeName: data.nodeName,
          useProxyExit: data.outboundMode != Mode.direct,
        );
        final flag = countryCodeToFlagEmoji(countryCode);
        final dividerColor = scheme.outlineVariant.withValues(
          alpha: isDark ? 0.34 : 0.55,
        );

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                widget.topRise + 10,
                20,
                24 + widget.bottomReserve,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Swiss typographic top header + circular power trigger
                  ValueListenableBuilder<int>(
                    valueListenable: dashboardRefreshManager.tick1s,
                    builder: (_, _, _) {
                      final traffics = ref.read(trafficsProvider).list;
                      final last = traffics.isEmpty ? Traffic() : traffics.last;
                      final runTime = ref.read(runTimeProvider);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        _StatusDot(
                                          color: data.displayStart
                                              ? scheme.primary
                                              : scheme.outline,
                                          pulsing: data.displayStart,
                                        ),
                                        const SizedBox(width: 7),
                                        Text(
                                          data.displayStart
                                              ? formatRunTime(runTime)
                                              : (isZh ? '未连接' : 'Disconnected'),
                                          style: context.textTheme.labelMedium
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Text(
                                          last.down.showValue,
                                          style: context.textTheme.displaySmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: -1.0,
                                                height: 1.0,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '${last.down.showUnit}/s',
                                          style: context.textTheme.titleSmall
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                        const SizedBox(width: 14),
                                        Text(
                                          '↑ ${last.up.showValue} ${last.up.showUnit}/s',
                                          style: context.textTheme.bodySmall
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              // Circular 56dp power trigger
                              Material(
                                color: data.displayStart
                                    ? scheme.primary
                                    : scheme.surfaceContainerHighest,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () => handlePrimaryPowerTap(data),
                                  child: SizedBox.square(
                                    dimension: 56,
                                    child: Center(
                                      child: data.isBusy
                                          ? SizedBox.square(
                                              dimension: 22,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.4,
                                                color: data.displayStart
                                                    ? scheme.onPrimary
                                                    : scheme.primary,
                                              ),
                                            )
                                          : Icon(
                                              data.displayStart
                                                  ? Icons.power_settings_new
                                                  : Icons.play_arrow_rounded,
                                              size: 28,
                                              color: data.displayStart
                                                  ? scheme.onPrimary
                                                  : scheme.primary,
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          GestureDetector(
                            onTap: () => BaseNavigator.push(
                              context,
                              const SpeedTestPage(),
                            ),
                            child: VynBoxTrafficBeatChart(
                              history: traffics,
                              height: 76,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  _OutboundModeSegmentBar(current: data.outboundMode),
                  const SizedBox(height: 12),
                  Divider(height: 1, color: dividerColor),
                  // Instrument rows
                  _MinimalRow(
                    label: isZh ? '当前内核' : 'Active Core',
                    value: data.activeCore.displayName,
                    subtitle: capSummary,
                    accentValue: true,
                    onTap: openCoreManager,
                  ),
                  Divider(height: 1, color: dividerColor),
                  _MinimalRow(
                    label: isZh ? '当前节点' : 'Node',
                    value: '${flag.isNotEmpty ? '$flag ' : ''}${data.nodeName}',
                    trailing: VynBoxLatencyBadge(
                      delayMs: data.delayMs,
                      testing: _testingDelay,
                      onTap: () => unawaited(triggerDelayTest(data)),
                    ),
                    onTap: () => openActiveNodePicker(data),
                  ),
                  Divider(height: 1, color: dividerColor),
                  _MinimalRow(
                    label: appLocalizations.profile,
                    value: data.profileName ?? appLocalizations.checkOrAddProfile,
                    onTap: () => showProfileSwitchSheet(context),
                  ),
                  Divider(height: 1, color: dividerColor),
                  _MinimalRow(
                    label: isZh ? '出口 IP' : 'Egress IP',
                    value: netState.isLoading
                        ? (isZh ? '检测中…' : 'Checking…')
                        : netState.ipInfo != null
                        ? '${countryCodeToFlagEmoji(netState.ipInfo!.countryCode)} ${netState.ipInfo!.ip}'
                        : (isZh ? '未获取' : 'Unavailable'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 17,
                          onPressed: detectionState.toggleIpPrivacy,
                          icon: Icon(
                            detectionState.isIpMasked
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 17,
                          onPressed: detectionState.manualRefresh,
                          icon: Icon(
                            Icons.refresh_rounded,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    onTap: () {
                      final raw = detectionState.rawIpInfo;
                      if (raw != null) {
                        showIpDetailDialog(
                          context,
                          raw.ip,
                          preloaded: raw,
                          showRisk: detectionState.riskyIp.value == raw.ip,
                        );
                      } else {
                        detectionState.manualRefresh();
                      }
                    },
                  ),
                  Divider(height: 1, color: dividerColor),
                  _MinimalRow(
                    label: appLocalizations.network,
                    value: data.intakeLabel(isZh),
                    onTap: () => showNetworkSheet(context),
                  ),
                  Divider(height: 1, color: dividerColor),
                  ValueListenableBuilder<int>(
                    valueListenable: dashboardRefreshManager.tick1s,
                    builder: (_, _, _) {
                      final total = ref.read(totalTrafficProvider);
                      final combined = TrafficValue(
                        value: total.up.value + total.down.value,
                      );
                      return _MinimalRow(
                        label: appLocalizations.trafficUsage,
                        value: combined.show,
                        subtitle: '↓ ${total.down.show}  ·  ↑ ${total.up.show}',
                        onTap: () => BaseNavigator.push(
                          context,
                          const TrafficStatsPage(),
                        ),
                      );
                    },
                  ),
                  Divider(height: 1, color: dividerColor),
                  _MinimalRow(
                    label: appLocalizations.connection,
                    value: '$_connectionsTotal',
                    subtitle: 'TCP $_connectionsTcp · UDP $_connectionsUdp',
                    onTap: openConnections,
                  ),
                  Divider(height: 1, color: dividerColor),
                  _MinimalRow(
                    label: appLocalizations.memoryInfo,
                    value: _memoryBytes > 0
                        ? TrafficValue(value: _memoryBytes).show
                        : '--',
                    onTap: () => showCoreStatusDialog(context),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// =============================================================================
// SHARED FUSED UI BUILDING BLOCKS
// =============================================================================

class _StatusDot extends StatelessWidget {
  final Color color;
  final bool pulsing;

  const _StatusDot({required this.color, required this.pulsing});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        boxShadow: pulsing
            ? [
                BoxShadow(
                  color: color.withValues(alpha: 0.45),
                  blurRadius: 7,
                  spreadRadius: 1.5,
                ),
              ]
            : null,
      ),
    );
  }
}

class _PillPowerButton extends StatelessWidget {
  final bool connected;
  final bool busy;
  final bool hasProfile;
  final VoidCallback onTap;

  const _PillPowerButton({
    required this.connected,
    required this.busy,
    required this.hasProfile,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final bg = connected ? scheme.primary : scheme.surfaceContainerHigh;
    final fg = connected ? scheme.onPrimary : scheme.primary;
    final label = !hasProfile
        ? (isZh ? '添加订阅' : 'Add')
        : connected
        ? (isZh ? '断开' : 'Stop')
        : (isZh ? '连接' : 'Connect');

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      elevation: connected ? 2 : 0,
      shadowColor: scheme.primary.withValues(alpha: 0.35),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: connected
                ? null
                : Border.all(color: scheme.primary.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: fg,
                  ),
                )
              else
                Icon(
                  connected
                      ? Icons.power_settings_new_rounded
                      : Icons.play_arrow_rounded,
                  size: 20,
                  color: fg,
                ),
              const SizedBox(width: 6),
              Text(
                label,
                style: context.textTheme.labelLarge?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpotlightPowerPrism extends StatelessWidget {
  final bool connected;
  final bool busy;
  final VoidCallback onTap;

  const _SpotlightPowerPrism({
    required this.connected,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final accent = scheme.primary;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedScale(
        scale: connected ? 1.04 : 1.0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutBack,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 280),
          width: 112,
          height: 112,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: connected
                  ? [
                      accent,
                      Color.lerp(accent, scheme.tertiary, 0.32) ?? accent,
                    ]
                  : [
                      scheme.surfaceContainerHighest,
                      scheme.surfaceContainerHigh,
                    ],
            ),
            border: Border.all(
              color: connected
                  ? Colors.white.withValues(alpha: isDark ? 0.24 : 0.45)
                  : scheme.outlineVariant.withValues(alpha: 0.55),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: connected
                    ? accent.withValues(alpha: isDark ? 0.44 : 0.34)
                    : Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
                blurRadius: connected ? 28 : 14,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Center(
            child: busy
                ? SizedBox.square(
                    dimension: 34,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: connected ? scheme.onPrimary : accent,
                    ),
                  )
                : Icon(
                    Icons.power_settings_new_rounded,
                    size: 46,
                    color: connected ? scheme.onPrimary : accent,
                  ),
          ),
        ),
      ),
    );
  }
}

class _OutboundModeSegmentBar extends StatelessWidget {
  final Mode current;

  const _OutboundModeSegmentBar({required this.current});

  IconData _iconFor(Mode mode) => switch (mode) {
    Mode.rule => Icons.alt_route_rounded,
    Mode.global => Icons.language_rounded,
    Mode.direct => Icons.east_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(
          alpha: isDark ? 0.55 : 0.65,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          for (final mode in Mode.values)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  if (system.isAndroid) {
                    HapticFeedback.selectionClick();
                  }
                  globalState.appController.changeMode(mode);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 8,
                  ),
                  decoration: BoxDecoration(
                    color: mode == current
                        ? scheme.surface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: mode == current && !isDark
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        _iconFor(mode),
                        size: 16,
                        color: mode == current
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          Intl.message(mode.name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.labelMedium?.copyWith(
                            color: mode == current
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            fontWeight: mode == current
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LiveSpeedAndChartPanel extends ConsumerWidget {
  final double chartHeight;

  const _LiveSpeedAndChartPanel({required this.chartHeight});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = context.colorScheme;
    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: dashboardRefreshManager.tick1s,
        builder: (_, _, _) {
          final traffics = ref.read(trafficsProvider).list;
          final last = traffics.isEmpty ? Traffic() : traffics.last;
          return InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => BaseNavigator.push(context, const SpeedTestPage()),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _SpeedMetricBlock(
                        icon: Icons.arrow_downward_rounded,
                        label: appLocalizations.download,
                        value: last.down,
                        accent: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _SpeedMetricBlock(
                        icon: Icons.arrow_upward_rounded,
                        label: appLocalizations.upload,
                        value: last.up,
                        accent: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                VynBoxTrafficBeatChart(history: traffics, height: chartHeight),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SpeedMetricBlock extends StatelessWidget {
  final IconData icon;
  final String label;
  final TrafficValue value;
  final Color accent;

  const _SpeedMetricBlock({
    required this.icon,
    required this.label,
    required this.value,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: accent),
            const SizedBox(width: 4),
            Text(
              label,
              style: context.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                value.showValue,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.05,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '${value.showUnit}/s',
              style: context.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EgressIpStrip extends StatelessWidget {
  final NetworkDetectionState netState;
  final bool compact;

  const _EgressIpStrip({required this.netState, required this.compact});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final info = netState.ipInfo;
    final flag = info != null ? countryCodeToFlagEmoji(info.countryCode) : '';

    return Material(
      color: scheme.surfaceContainerHighest.withValues(
        alpha: isDark ? 0.42 : 0.55,
      ),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          final raw = detectionState.rawIpInfo;
          if (raw != null) {
            showIpDetailDialog(
              context,
              raw.ip,
              preloaded: raw,
              showRisk: detectionState.riskyIp.value == raw.ip,
            );
          } else {
            detectionState.manualRefresh();
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              Text(
                flag.isNotEmpty ? flag : '🌍',
                style: const TextStyle(fontSize: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      netState.isLoading
                          ? (isZh ? '正在检测出口 IP…' : 'Detecting egress IP…')
                          : info != null
                          ? info.ip
                          : (isZh ? '点击检测出口 IP' : 'Tap to detect IP'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (info != null && info.countryCode.isNotEmpty)
                      Text(
                        info.countryCode.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 17,
                tooltip: appLocalizations.ipPrivacyProtection,
                onPressed: detectionState.toggleIpPrivacy,
                icon: Icon(
                  detectionState.isIpMasked
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 17,
                tooltip: appLocalizations.manualRefreshIp,
                onPressed: detectionState.manualRefresh,
                icon: Icon(
                  Icons.refresh_rounded,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileQuickRow extends StatelessWidget {
  final String? profileName;

  const _ProfileQuickRow({required this.profileName});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(
        alpha: isDark ? 0.36 : 0.45,
      ),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => showProfileSwitchSheet(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                Icons.description_outlined,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: EmojiText(
                  profileName ?? appLocalizations.nullProfileDesc,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(
                Icons.unfold_more_rounded,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TelemetryFooterRow extends ConsumerWidget {
  final int connectionsTotal;
  final int connectionsTcp;
  final int connectionsUdp;
  final int memoryBytes;
  final VoidCallback onOpenConnections;
  final VoidCallback onOpenMemory;

  const _TelemetryFooterRow({
    required this.connectionsTotal,
    required this.connectionsTcp,
    required this.connectionsUdp,
    required this.memoryBytes,
    required this.onOpenConnections,
    required this.onOpenMemory,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<int>(
      valueListenable: dashboardRefreshManager.tick1s,
      builder: (_, _, _) {
        final total = ref.read(totalTrafficProvider);
        final sum = TrafficValue(value: total.up.value + total.down.value);
        return Row(
          children: [
            Expanded(
              child: _FooterMetricTap(
                icon: Icons.data_usage_rounded,
                label: appLocalizations.trafficUsage,
                value: sum.show,
                onTap: () => BaseNavigator.push(
                  context,
                  const TrafficStatsPage(),
                ),
              ),
            ),
            Expanded(
              child: _FooterMetricTap(
                icon: Icons.cable_rounded,
                label: appLocalizations.connection,
                value: '$connectionsTotal',
                onTap: onOpenConnections,
              ),
            ),
            Expanded(
              child: _FooterMetricTap(
                icon: Icons.memory_rounded,
                label: appLocalizations.memoryInfo,
                value: memoryBytes > 0
                    ? TrafficValue(value: memoryBytes).show
                    : '--',
                onTap: onOpenMemory,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FooterMetricTap extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  const _FooterMetricTap({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13, color: scheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactMetaPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _CompactMetaPill({
    required this.icon,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(
        alpha: isDark ? 0.65 : 0.78,
      ),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: scheme.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MinimalRow extends StatelessWidget {
  final String label;
  final String value;
  final String? subtitle;
  final Widget? trailing;
  final bool accentValue;
  final VoidCallback? onTap;

  const _MinimalRow({
    required this.label,
    required this.value,
    this.subtitle,
    this.trailing,
    this.accentValue = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          children: [
            SizedBox(
              width: 88,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EmojiText(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: accentValue ? scheme.primary : scheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ] else if (onTap != null)
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
          ],
        ),
      ),
    );
  }
}
