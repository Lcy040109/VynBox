import 'dart:async';
import 'package:bett_box/apple/tunnel.dart';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/providers/core_manager.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/core_capability_matrix.dart';
import 'package:bett_box/views/dashboard/widgets/traffic_beat_chart.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// Bettbox-native Core Management Center for VynBox.
///
/// Strictly reuses Bettbox's native SectionContainer, ListItem, AppIcon,
/// ScrollEdgeRise, and dialog components without introducing foreign UI styles.
class CoreManagerView extends ConsumerStatefulWidget {
  const CoreManagerView({super.key});

  @override
  ConsumerState<CoreManagerView> createState() => _CoreManagerViewState();
}

class _CoreManagerViewState extends ConsumerState<CoreManagerView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(coreManagerProvider.notifier).refresh());
    });
  }

  String _badgeFor(CoreCapability cap) {
    if (cap.status == CoreIntegrationStatus.activeBuiltIn) {
      return appLocalizations.coreDefaultBadge;
    }
    if (cap.isVariantOfMihomo) {
      return appLocalizations.coreVariantBadge;
    }
    if (cap.status == CoreIntegrationStatus.optionalReady) {
      return appLocalizations.coreOptionalBadge;
    }
    if (cap.status == CoreIntegrationStatus.experimentalPhase6) {
      return appLocalizations.coreExperimentalBadge;
    }
    return appLocalizations.corePlannedBadge;
  }

  String _defaultVersionHint(CoreKind kind) {
    return switch (kind) {
      CoreKind.mihomo => 'v1.19.35',
      CoreKind.mihomoSmart => 'alpha-smart-1348c4d',
      CoreKind.singBox => 'v1.14.9',
      CoreKind.xray => 'v26.11.9',
      CoreKind.concord => 'v0.1.1+3',
    };
  }

  Future<void> _handleSwitchCore(CoreKind target) async {
    final notifier = ref.read(coreManagerProvider.notifier);
    final result = await notifier.switchCore(target);
    if (!mounted) return;
    if (result.success) {
      globalState.showNotifier(result.message);
      return;
    }
    await globalState.showMessage(
      title: appLocalizations.coreSwitchAction,
      message: TextSpan(text: result.message),
      cancelable: false,
    );
  }

  Future<void> _handleImportBinary(CoreKind kind) async {
    final state = ref.read(coreManagerProvider);
    if (state.versionLocked) {
      globalState.showNotifier(appLocalizations.coreVersionLockDesc);
      return;
    }
    final picked = await picker.pickerFile();
    final path = picked?.path;
    if (path == null || path.isEmpty || !mounted) return;

    final versionLabel = await globalState.showCommonDialog<String>(
      child: InputDialog(
        title: '${appLocalizations.coreImportBinary} (${kind.displayName})',
        value: _defaultVersionHint(kind),
        hintText: 'e.g. ${_defaultVersionHint(kind)}',
      ),
    );
    if (versionLabel == null || !mounted) return;

    try {
      final record = await ref
          .read(coreManagerProvider.notifier)
          .importCoreBinary(
            kind: kind,
            sourceFilePath: path,
            versionLabel: versionLabel,
          );
      if (!mounted) return;
      globalState.showNotifier(
        '${kind.displayName} (${record.version}) SHA-256: ${record.shortSha256}',
      );
    } catch (e) {
      if (!mounted) return;
      await globalState.showMessage(
        title: appLocalizations.coreImportBinary,
        message: TextSpan(text: e.toString()),
        cancelable: false,
      );
    }
  }

  Future<void> _handlePickNativeConfig(CoreKind kind) async {
    final picked = await picker.pickerFile();
    final path = picked?.path;
    if (path == null || path.isEmpty || !mounted) return;
    await ref
        .read(coreManagerProvider.notifier)
        .setNativeConfigPath(kind, path);
    if (!mounted) return;
    globalState.showNotifier('${kind.displayName}: ${p.basename(path)}');
  }

  Future<void> _handleCompatibilityCheck() async {
    final notifier = ref.read(coreManagerProvider.notifier);
    final lines = <String>[];

    for (final cap in CoreRegistry.selectableCapabilities) {
      final report = await notifier.checkCurrentProfileCompatibility(
        targetCore: cap.kind,
      );
      if (report == null) continue;
      if (lines.isNotEmpty) lines.add('');
      lines.add(
        '${cap.kind.displayName} (${_badgeFor(cap)}): '
        '${report.compatible ? "PASS" : "BLOCKED"}',
      );
      if (report.detectedSmartGroups.isNotEmpty) {
        lines.add(
          '  • Smart groups: ${report.detectedSmartGroups.join(", ")}',
        );
      }
      for (final err in report.errors) {
        lines.add('  • [Error] $err');
      }
      for (final warn in report.warnings) {
        lines.add('  • [Warn] $warn');
      }
    }

    if (!mounted) return;
    await globalState.showMessage(
      title: appLocalizations.coreCheckCompatibility,
      message: TextSpan(text: lines.join('\n')),
      cancelable: false,
    );
  }

  Future<void> _handleRollback(CoreBinaryRecord record) async {
    final confirm = await globalState.showMessage(
      title: appLocalizations.coreRollbackAction,
      message: TextSpan(
        text:
            '${record.kind.displayName} ${record.version}\nSHA-256: ${record.sha256}',
      ),
    );
    if (confirm != true || !mounted) return;

    final result = await ref
        .read(coreManagerProvider.notifier)
        .rollbackToHistory(record.id);
    if (!mounted) return;
    if (result.success) {
      globalState.showNotifier(result.message);
    } else {
      await globalState.showMessage(
        title: appLocalizations.coreRollbackAction,
        message: TextSpan(text: result.message),
        cancelable: false,
      );
    }
  }

  Future<void> _handleResetDefault() async {
    final confirm = await globalState.showMessage(
      title: appLocalizations.coreResetDefault,
      message: TextSpan(text: appLocalizations.coreResetDefaultDesc),
    );
    if (confirm != true || !mounted) return;

    final result = await ref
        .read(coreManagerProvider.notifier)
        .resetToBundledDefault();
    if (!mounted) return;
    globalState.showNotifier(result.message);
  }

  void _openCapabilityMatrix(BuildContext context) {
    showExtend(
      context,
      props: const ExtendProps(forceFull: true),
      builder: (_, type) => AdaptiveSheetScaffold(
        type: type,
        title: appLocalizations.coreCapabilityMatrix,
        body: const CoreCapabilityMatrixView(),
      ),
    );
  }

  void _showCapabilityDetail(CoreCapability cap) {
    final lines = [
      '${cap.kind.displayName} (${cap.verifiedUpstreamVersion})',
      'Repo: https://github.com/${cap.upstreamRepo}',
      'License: ${cap.license}',
      'Smart Group: ${cap.supportsSmartGroup ? "Yes" : "No"}',
      'TUN: ${cap.supportsTun ? "Yes" : "No"}',
      'dialer-proxy: ${cap.supportsDialerProxy ? "Yes" : "No"}',
      'Legacy relay group: ${cap.supportsLegacyRelayGroup ? "Yes" : "No (removed)"}',
      'Native IPC: ${cap.supportsNativeIpc ? "Yes" : "No (External CLI Runner)"}',
      'Protocols: ${cap.protocols.join(", ")}',
    ];
    unawaited(
      globalState.showMessage(
        title: cap.kind.displayName,
        message: TextSpan(text: lines.join('\n')),
        cancelable: false,
      ),
    );
  }

  Widget _buildActiveCoreSection(BuildContext context, CoreManagerState state) {
    final activeCap = CoreRegistry.adapterFor(state.activeCore).capability;
    final rec = state.activeRecord;
    final badge = _badgeFor(activeCap);
    final runtime = ref.read(coreManagerProvider.notifier).externalRuntimeSnapshot;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final externalRuntimeSubtitle = runtime.running &&
            runtime.core == state.activeCore
        ? (isZh
            ? '进程运行中 · PID ${runtime.pid ?? "-"} · 端口 127.0.0.1:${runtime.port ?? "-"}'
            : 'Running · PID ${runtime.pid ?? "-"} · 127.0.0.1:${runtime.port ?? "-"}')
        : null;

    final items = <Widget>[
      ListItem(
        leading: const AppIcon(Icons.memory_outlined),
        title: Text('${state.activeCore.displayName} · $badge'),
        subtitle: Text(
          [
            rec != null
                ? '${rec.version} · SHA-256: ${rec.shortSha256}'
                : activeCap.verifiedUpstreamVersion,
            ?externalRuntimeSubtitle,
          ].join('\n'),
        ),
        trailing: state.isBusy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (system.isDesktop)
                    IconButton(
                      tooltip: isZh ? '查看内核运行日志' : 'Core Logs',
                      icon: const AppIcon(Icons.article_outlined, size: 18),
                      onPressed: () {
                        final logs = ref
                            .read(coreManagerProvider.notifier)
                            .externalRuntimeSnapshot
                            .logs;
                        unawaited(
                          globalState.showMessage(
                            title: '${state.activeCore.displayName} ${isZh ? "运行日志" : "Logs"}',
                            message: TextSpan(
                              text: logs.isEmpty
                                  ? (isZh
                                      ? '当前无外部进程日志（Mihomo 进程内日志请前往日志页面查看）。'
                                      : 'No external core process logs recorded yet.')
                                  : logs.join('\n'),
                            ),
                            cancelable: false,
                          ),
                        );
                      },
                    ),
                  IconButton(
                    tooltip: 'Copy SHA-256',
                    icon: const AppIcon(Icons.copy_outlined, size: 18),
                    onPressed: rec == null
                        ? null
                        : () {
                            unawaited(
                              Clipboard.setData(ClipboardData(text: rec.sha256)),
                            );
                            globalState.showNotifier('SHA-256 copied');
                          },
                  ),
                ],
              ),
        onTap: system.isIOS ? null : () => _showCapabilityDetail(activeCap),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: VynBoxCoreCapabilityStrip(
          activeCore: state.activeCore,
          configMode: state.configMode,
          compact: false,
        ),
      ),
      if (state.platformRestrictionNote.isNotEmpty)
        ListItem(
          leading: const AppIcon(Icons.info_outline),
          title: Text(state.platformRestrictionNote),
        ),
      if (state.lastError != null && state.lastError!.isNotEmpty)
        ListItem(
          leading: Icon(
            Icons.warning_amber_outlined,
            color: context.colorScheme.error,
          ),
          title: Text(
            state.lastError!,
            style: context.textTheme.bodyMedium?.copyWith(
              color: context.colorScheme.error,
            ),
          ),
        ),
    ];

    return SectionContainer(
      title: appLocalizations.coreActiveSection,
      items: items,
    );
  }

  Widget _buildSelectableCoresSection(
    BuildContext context,
    CoreManagerState state,
  ) {
    final items = <Widget>[];
    for (final cap in CoreRegistry.selectableCapabilities) {
      final isActive = state.activeCore == cap.kind;
      if (system.isIOS) {
        if (!AppleTunnel.engines.contains(cap.kind)) continue;
        items.add(ListItem(
          leading: AppIcon(isActive ? Icons.check_circle_outline : Icons.developer_board_outlined),
          title: Text(cap.kind.displayName),
          subtitle: Text(
            cap.kind == CoreKind.singBox
                ? '实验性出站 · 全主流协议 / Hysteria2 / TUIC / REALITY / 前置链'
                : '默认出站 · 支持全协议与前置节点',
          ),
          trailing: isActive ? const Text('已选择') : TextButton(
            onPressed: state.isBusy ? null : () => unawaited(_handleSwitchCore(cap.kind)),
            child: Text(appLocalizations.coreSwitchAction),
          ),
        ));
        continue;
      }
      final installedRec = state.installed[cap.kind];
      final badge = _badgeFor(cap);
      final statusText = isActive
          ? appLocalizations.coreCurrentInUse
          : (installedRec != null
                ? '${installedRec.isBundled ? '${appLocalizations.builtIn} · ' : ''}'
                    '${appLocalizations.coreInstalled} (${installedRec.version})'
                : appLocalizations.coreNotInstalled);

      final canSwitch =
          !isActive &&
          !state.isBusy &&
          !state.versionLocked &&
          installedRec != null;

      items.add(
        ListItem(
          leading: AppIcon(
            isActive
                ? Icons.check_circle_outline
                : Icons.developer_board_outlined,
          ),
          title: Text('${cap.kind.displayName} · $badge'),
          subtitle: Text(
            '${cap.upstreamRepo} · ${cap.license} · $statusText',
          ),
          trailing: isActive && (state.isDesktopDynamicSwitchSupported || cap.kind == CoreKind.mihomo)
              ? Chip(
                  label: Text(
                    appLocalizations.coreCurrentInUse,
                    style: context.textTheme.labelSmall,
                  ),
                )
              : (state.isDesktopDynamicSwitchSupported || installedRec != null
                    ? TextButton(
                        onPressed: state.isBusy || state.versionLocked
                            ? null
                            : () {
                                if (installedRec != null) {
                                  unawaited(_handleSwitchCore(cap.kind));
                                } else {
                                  unawaited(_handleImportBinary(cap.kind));
                                }
                              },
                        child: Text(
                          installedRec != null
                              ? appLocalizations.coreSwitchAction
                              : appLocalizations.coreImportBinary,
                        ),
                      )
                    : null),
          onTap: canSwitch
              ? () => unawaited(_handleSwitchCore(cap.kind))
              : () => _showCapabilityDetail(cap),
        ),
      );
    }

    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final dynamicTitle = isZh
        ? '已支持内核（${items.length} 个内核）'
        : 'Supported Cores (${items.length})';

    return SectionContainer(
      title: dynamicTitle,
      items: items,
    );
  }

  Widget _buildControlSection(BuildContext context, CoreManagerState state) {
    final notifier = ref.read(coreManagerProvider.notifier);
    final items = <Widget>[
      ListItem.switchItem(
        leading: const AppIcon(Icons.lock_outline),
        title: Text(appLocalizations.coreVersionLock),
        subtitle: Text(appLocalizations.coreVersionLockDesc),
        delegate: SwitchDelegate(
          value: state.versionLocked,
          onChanged: state.isBusy
              ? null
              : (value) => unawaited(notifier.setVersionLocked(value)),
        ),
      ),
      ListItem<CoreConfigMode>.options(
        leading: const AppIcon(Icons.tune_outlined),
        title: Text(appLocalizations.coreConfigMode),
        subtitle: Text(
          state.configMode == CoreConfigMode.unified
              ? appLocalizations.coreConfigModeUnified
              : appLocalizations.coreConfigModeNative,
        ),
        delegate: OptionsDelegate<CoreConfigMode>(
          title: appLocalizations.coreConfigMode,
          options: CoreConfigMode.values,
          value: state.configMode,
          textBuilder: (m) => m == CoreConfigMode.unified
              ? appLocalizations.coreConfigModeUnified
              : appLocalizations.coreConfigModeNative,
          onChanged: (m) {
            if (m != null) unawaited(notifier.setConfigMode(m));
          },
        ),
      ),
      if (state.isDesktopDynamicSwitchSupported) ListItem<CoreChannel>.options(
        leading: const AppIcon(Icons.track_changes_outlined),
        title: Text(appLocalizations.coreChannel),
        subtitle: Text(
          state.channel == CoreChannel.stable
              ? appLocalizations.coreChannelStable
              : appLocalizations.coreChannelBeta,
        ),
        delegate: OptionsDelegate<CoreChannel>(
          title: appLocalizations.coreChannel,
          options: CoreChannel.values,
          value: state.channel,
          textBuilder: (c) => c == CoreChannel.stable
              ? appLocalizations.coreChannelStable
              : appLocalizations.coreChannelBeta,
          onChanged: (c) {
            if (c != null) unawaited(notifier.setChannel(c));
          },
        ),
      ),
      ListItem(
        leading: const AppIcon(Icons.fact_check_outlined),
        title: Text(appLocalizations.coreCheckCompatibility),
        subtitle: Text(appLocalizations.coreCheckCompatibilityDesc),
        onTap: state.isBusy ? null : () => unawaited(_handleCompatibilityCheck()),
      ),
      ListItem(
        leading: const AppIcon(Icons.grid_view_outlined),
        title: Text(appLocalizations.coreCapabilityMatrix),
        subtitle: Text(appLocalizations.coreCapabilityMatrixDesc),
        trailing: const AppIcon(Icons.chevron_right),
        onTap: () => _openCapabilityMatrix(context),
      ),
      if (state.configMode == CoreConfigMode.native) ...[
        for (final kind in const [CoreKind.singBox, CoreKind.xray])
          ListItem(
            leading: const AppIcon(Icons.description_outlined),
            title: Text(
              '${appLocalizations.coreImportNativeConfig} (${kind.displayName})',
            ),
            subtitle: Text(
              state.nativeConfigPaths[kind] ??
                  appLocalizations.coreImportNativeConfigDesc,
            ),
            onTap: state.isBusy
                ? null
                : () => unawaited(_handlePickNativeConfig(kind)),
          ),
      ],
      if (state.isDesktopDynamicSwitchSupported) ...[
        ListItem(
          leading: const AppIcon(Icons.restore_outlined),
          title: Text(appLocalizations.coreResetDefault),
          subtitle: Text(appLocalizations.coreResetDefaultDesc),
          onTap: state.isBusy || state.versionLocked
              ? null
              : () => unawaited(_handleResetDefault()),
        ),
      ],
    ];

    return SectionContainer(
      title: appLocalizations.coreControlSection,
      items: items,
    );
  }

  Widget _buildHistorySection(BuildContext context, CoreManagerState state) {
    final fmt = DateFormat('yyyy-MM-dd HH:mm');
    final items = state.history.isEmpty
        ? <Widget>[
            ListItem(
              leading: const AppIcon(Icons.history_outlined),
              title: Text(appLocalizations.coreNoHistory),
            ),
          ]
        : <Widget>[
            for (final rec in state.history)
              ListItem(
                leading: const AppIcon(Icons.history_outlined),
                title: Text('${rec.kind.displayName} · ${rec.version}'),
                subtitle: Text(
                  '${fmt.format(rec.installedAt.toLocal())} · SHA-256: ${rec.shortSha256}',
                ),
                trailing: state.isDesktopDynamicSwitchSupported
                    ? TextButton(
                        onPressed: state.isBusy || state.versionLocked
                            ? null
                            : () => unawaited(_handleRollback(rec)),
                        child: Text(appLocalizations.coreRollbackAction),
                      )
                    : null,
              ),
          ];

    return SectionContainer(
      title: appLocalizations.coreHistorySection,
      items: items,
    );
  }

  Widget _buildUpcomingMatrixSection(BuildContext context) {
    final items = <Widget>[
      for (final cap in CoreRegistry.upcomingCapabilities)
        ListItem(
          leading: const AppIcon(Icons.extension_outlined),
          title: Text('${cap.kind.displayName} (${cap.verifiedUpstreamVersion})'),
          subtitle: Text(
            '${cap.upstreamRepo} · ${cap.license} · ${_badgeFor(cap)}',
          ),
          onTap: () => _showCapabilityDetail(cap),
        ),
    ];

    return SectionContainer(
      title: appLocalizations.coreUpcomingSection,
      items: items,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(coreManagerProvider);

    return ScrollEdgeRise(
      builder: (context, rise) => ListView(
        padding: EdgeInsets.only(
          bottom: 20.0 + MediaQuery.paddingOf(context).bottom,
          top: 8 + rise,
        ),
        children: [
          _buildActiveCoreSection(context, state),
          _buildSelectableCoresSection(context, state),
          if (!system.isIOS) _buildControlSection(context, state),
          if (system.isIOS)
            SectionContainer(
              title: appLocalizations.coreControlSection,
              items: [
                ListItem(
                  leading: const AppIcon(Icons.grid_view_outlined),
                  title: Text(appLocalizations.coreCapabilityMatrix),
                  subtitle: Text(appLocalizations.coreCapabilityMatrixDesc),
                  trailing: const AppIcon(Icons.chevron_right),
                  onTap: () => _openCapabilityMatrix(context),
                ),
              ],
            ),
          _buildHistorySection(context, state),
          if (system.isIOS)
            SectionContainer(
              title: appLocalizations.coreUpcomingSection,
              items: const [
                ListItem(
                  leading: AppIcon(Icons.extension_outlined),
                  title: Text('Mihomo Smart'),
                  subtitle: Text('iOS / iPadOS 暂未集成'),
                ),
                ListItem(
                  leading: AppIcon(Icons.extension_outlined),
                  title: Text('Xray-core'),
                  subtitle: Text('iOS / iPadOS 暂未集成（需单独评估 MPL-2.0 与 GPL-3.0 链接边界）'),
                ),
                ListItem(
                  leading: AppIcon(Icons.extension_outlined),
                  title: Text('Concord'),
                  subtitle: Text('iOS / iPadOS 暂未打包静态库（官方源码含 bins/ios，需独立构建与 50MB 内存验证）'),
                ),
              ],
            ),
          if (!system.isIOS && CoreRegistry.upcomingCapabilities.isNotEmpty)
            _buildUpcomingMatrixSection(context),
        ],
      ),
    );
  }
}
