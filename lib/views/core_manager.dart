import 'dart:async';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/providers/core_manager.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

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
        value: kind == CoreKind.mihomoSmart ? 'alpha-smart' : 'v1.19.35',
        hintText: 'e.g. alpha-smart-1348c4d / v1.19.35',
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

  Future<void> _handleCompatibilityCheck() async {
    final notifier = ref.read(coreManagerProvider.notifier);
    final stdReport = await notifier.checkCurrentProfileCompatibility(
      targetCore: CoreKind.mihomo,
    );
    final smartReport = await notifier.checkCurrentProfileCompatibility(
      targetCore: CoreKind.mihomoSmart,
    );
    if (!mounted) return;

    final lines = <String>[];
    if (stdReport != null) {
      lines.add(
        'Mihomo (${appLocalizations.coreDefaultBadge}): '
        '${stdReport.compatible ? "PASS" : "BLOCKED"}',
      );
      for (final err in stdReport.errors) {
        lines.add('  • [Error] $err');
      }
      for (final warn in stdReport.warnings) {
        lines.add('  • [Warn] $warn');
      }
    }
    if (smartReport != null) {
      lines.add('');
      lines.add(
        'Mihomo Smart (${appLocalizations.coreVariantBadge}): '
        '${smartReport.compatible ? "PASS" : "BLOCKED"}',
      );
      if (smartReport.detectedSmartGroups.isNotEmpty) {
        lines.add(
          '  • Smart groups: ${smartReport.detectedSmartGroups.join(", ")}',
        );
      }
      for (final err in smartReport.errors) {
        lines.add('  • [Error] $err');
      }
      for (final warn in smartReport.warnings) {
        lines.add('  • [Warn] $warn');
      }
    }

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

  void _showCapabilityDetail(CoreCapability cap) {
    final lines = [
      '${cap.kind.displayName} (${cap.verifiedUpstreamVersion})',
      'Repo: https://github.com/${cap.upstreamRepo}',
      'License: ${cap.license}',
      'Smart Group: ${cap.supportsSmartGroup ? "Yes" : "No"}',
      'TUN: ${cap.supportsTun ? "Yes" : "No"}',
      'dialer-proxy: ${cap.supportsDialerProxy ? "Yes" : "No"}',
      'Legacy relay group: ${cap.supportsLegacyRelayGroup ? "Yes" : "No (removed)"}',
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
    final badge = activeCap.isVariantOfMihomo
        ? appLocalizations.coreVariantBadge
        : appLocalizations.coreDefaultBadge;

    final items = <Widget>[
      ListItem(
        leading: const AppIcon(Icons.memory_outlined),
        title: Text('${state.activeCore.displayName} · $badge'),
        subtitle: Text(
          rec != null
              ? '${rec.version} · SHA-256: ${rec.shortSha256}'
              : activeCap.verifiedUpstreamVersion,
        ),
        trailing: state.isBusy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : IconButton(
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
        onTap: () => _showCapabilityDetail(activeCap),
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

  Widget _buildDualCoreSection(BuildContext context, CoreManagerState state) {
    final items = <Widget>[];
    for (final cap in CoreRegistry.phase3SelectableCapabilities) {
      final isActive = state.activeCore == cap.kind;
      final installedRec = state.installed[cap.kind];
      final badge = cap.isVariantOfMihomo
          ? appLocalizations.coreVariantBadge
          : appLocalizations.coreDefaultBadge;
      final statusText = isActive
          ? appLocalizations.coreCurrentInUse
          : (installedRec != null
                ? '${appLocalizations.coreInstalled} (${installedRec.version})'
                : appLocalizations.coreNotInstalled);

      final canSwitch =
          !isActive &&
          !state.isBusy &&
          !state.versionLocked &&
          state.isDesktopDynamicSwitchSupported &&
          installedRec != null;

      items.add(
        ListItem(
          leading: AppIcon(
            isActive ? Icons.check_circle_outline : Icons.developer_board_outlined,
          ),
          title: Text('${cap.kind.displayName} · $badge'),
          subtitle: Text(
            '${cap.upstreamRepo} · ${cap.license} · $statusText',
          ),
          trailing: isActive
              ? Chip(
                  label: Text(
                    appLocalizations.coreCurrentInUse,
                    style: context.textTheme.labelSmall,
                  ),
                )
              : (state.isDesktopDynamicSwitchSupported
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

    return SectionContainer(
      title: appLocalizations.coreDualSection,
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
      ListItem<CoreChannel>.options(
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
      if (state.isDesktopDynamicSwitchSupported) ...[
        ListItem(
          leading: const AppIcon(Icons.file_upload_outlined),
          title: Text('${appLocalizations.coreImportBinary} (Mihomo Smart)'),
          subtitle: Text(appLocalizations.coreImportBinaryDesc),
          onTap: state.isBusy || state.versionLocked
              ? null
              : () => unawaited(_handleImportBinary(CoreKind.mihomoSmart)),
        ),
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
            '${cap.upstreamRepo} · ${cap.license} · '
            '${cap.status == CoreIntegrationStatus.experimentalPhase6 ? appLocalizations.coreExperimentalBadge : appLocalizations.corePlannedBadge}',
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
          _buildDualCoreSection(context, state),
          _buildControlSection(context, state),
          _buildHistorySection(context, state),
          _buildUpcomingMatrixSection(context),
        ],
      ),
    );
  }
}
