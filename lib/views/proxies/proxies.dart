import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/common.dart';
import 'package:bett_box/models/profile.dart';
import 'package:bett_box/models/widget.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/diagnostics/node_quality_sheet.dart';
import 'package:bett_box/views/proxies/list.dart';
import 'package:bett_box/views/proxies/native_core_proxies.dart';
import 'package:bett_box/views/proxies/providers.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../profiles/managed_options.dart' show showManagedOptions;
import '../profiles/script_options.dart'
    show showGroupSwitchOptions, showScriptCustomOptions;
import 'advanced_settings.dart';
import 'delay_stability.dart';
import 'setting.dart';
import 'tab.dart';
import 'unified_proxies.dart';

class ProxiesView extends ConsumerStatefulWidget {
  const ProxiesView({super.key});

  @override
  ConsumerState<ProxiesView> createState() => _ProxiesViewState();
}

class _ProxiesViewState extends ConsumerState<ProxiesView> {
  final GlobalKey<ProxiesTabViewState> _proxiesTabKey = GlobalKey();
  final GlobalKey<ProxiesListViewState> _proxiesListKey = GlobalKey();
  bool _hasProviders = false;
  bool _isTab = false;
  String? _lastAutoRefreshKey;

  List<Widget> _buildActions() {
    final (autoStickyHeader, showHiddenItems, hideTimeoutProxies) = ref.watch(
      proxiesStyleSettingProvider.select(
        (state) => (
          state.autoStickyHeader,
          state.showHiddenItems,
          state.hideTimeoutProxies,
        ),
      ),
    );
    final compatible = ref.watch(
      currentProfileScriptProvider.select(
        (script) => script?.compatible ?? false,
      ),
    );
    final managed = ref.watch(
      currentProfileProvider.select((p) => p?.isManaged ?? false),
    );
    final hasScriptCustom = managed || compatible;
    final hasGroupCustom =
        !hasScriptCustom && ref.read(currentProfileIdProvider) != null;
    final hasCustom = hasScriptCustom || hasGroupCustom;
    return [
      if (_isTab)
        IconButton(
          onPressed: () {
            _proxiesTabKey.currentState?.scrollToGroupSelected();
          },
          tooltip: appLocalizations.locate,
          icon: const AppIcon(Icons.adjust, weight: 1),
        ),
      if (hasCustom)
        IconButton(
          onPressed: _handleCustomOptions,
          icon: const AppIcon(Icons.tune),
          tooltip: appLocalizations.custom,
        ),
      CommonPopupBox(
        targetBuilder: (open) {
          return IconButton(
            onPressed: () {
              open(offset: const Offset(0, 20));
            },
            tooltip: appLocalizations.more,
            icon: const AppIcon(Icons.more_vert),
          );
        },
        popup: CommonPopupMenu(
          items: [
            PopupMenuItemData(
              icon: Icons.tune,
              label: appLocalizations.settings,
              onPressed: () {
                showSheet(
                  context: context,
                  props: SheetProps(isScrollControlled: true),
                  builder: (_, type) {
                    return AdaptiveSheetScaffold(
                      type: type,
                      body: const ProxiesSetting(),
                      title: appLocalizations.settings,
                    );
                  },
                );
              },
            ),
            if (_hasProviders)
              PopupMenuItemData(
                icon: Icons.poll_outlined,
                label: appLocalizations.providers,
                onPressed: () {
                  showExtend(
                    context,
                    builder: (_, type) {
                      return ProvidersView(type: type);
                    },
                  );
                },
              ),
            PopupMenuItemData(
              icon: Icons.settings_suggest,
              label: appLocalizations.advancedSettings,
              onPressed: () {
                showExtend(
                  context,
                  builder: (_, type) {
                    return AdaptiveSheetScaffold(
                      type: type,
                      body: const ProxiesAdvancedSettings(),
                      title: appLocalizations.advancedSettings,
                    );
                  },
                );
              },
            ),
            PopupMenuItemData(
              icon: Icons.radar_rounded,
              label: '批量 IP 质量检测与对比',
              onPressed: () {
                final groups = ref.read(groupsProvider);
                final seen = <String>{};
                final nodes = <Proxy>[];
                for (final g in groups) {
                  for (final p in g.all) {
                    if (groups.any((grp) => grp.name == p.name)) continue;
                    final upper = p.name.toUpperCase();
                    if (upper == 'DIRECT' || upper == 'REJECT' || upper == 'REJECT-DROP') {
                      continue;
                    }
                    if (seen.add(p.name)) nodes.add(p);
                  }
                }
                if (nodes.isEmpty) {
                  globalState.showNotifier('当前配置中暂无可检测的代理节点');
                  return;
                }
                showBatchNodeQualitySheet(context, proxies: nodes);
              },
            ),
            PopupMenuItemData(
              icon: Icons.monitor_heart_outlined,
              label: appLocalizations.historyHealth,
              onPressed: () => showDelayHealth(context),
            ),
            if (!_isTab)
              PopupMenuItemData(
                icon: autoStickyHeader
                    ? Icons.check_circle_rounded
                    : Icons.circle_outlined,
                checked: autoStickyHeader,
                label: appLocalizations.autoStickyHeader,
                onPressed: () {
                  ref
                      .read(proxiesStyleSettingProvider.notifier)
                      .updateState(
                        (state) =>
                            state.copyWith(autoStickyHeader: !autoStickyHeader),
                      );
                },
              ),
            PopupMenuItemData(
              icon: showHiddenItems
                  ? Icons.check_circle_rounded
                  : Icons.circle_outlined,
              checked: showHiddenItems,
              label: appLocalizations.showHiddenItems,
              onPressed: () {
                ref
                    .read(proxiesStyleSettingProvider.notifier)
                    .updateState(
                      (state) =>
                          state.copyWith(showHiddenItems: !showHiddenItems),
                    );
              },
            ),
            PopupMenuItemData(
              icon: hideTimeoutProxies
                  ? Icons.check_circle_rounded
                  : Icons.circle_outlined,
              checked: hideTimeoutProxies,
              label: appLocalizations.hideTimeoutProxies,
              onPressed: () {
                ref
                    .read(proxiesStyleSettingProvider.notifier)
                    .updateState(
                      (state) => state.copyWith(
                        hideTimeoutProxies: !hideTimeoutProxies,
                      ),
                    );
                globalState.appController.addSortNum();
              },
            ),
          ],
        ),
      ),
    ];
  }

  Widget? _buildFAB() {
    if (!_isTab || globalState.isAndroidTV) return null;
    return Consumer(
      builder: (_, ref, _) {
        final isMobileView = ref.watch(isMobileViewProvider);
        final currentGroupName = ref.watch(
          proxiesTabControllerStateProvider.select((state) => state.b),
        );
        return Padding(
          padding: EdgeInsets.only(
            bottom: isMobileView
                ? getFloatingBottomBarFABReserveHeight(context)
                : 0,
          ),
          child: DelayTestButton(
            groupName: currentGroupName ?? '',
            onClick: () async {
              await _proxiesTabKey.currentState?.delayTestCurrentGroup();
            },
          ),
        );
      },
    );
  }

  void _collapseAllGroups() {
    _proxiesListKey.currentState?.collapseAll();
  }

  void _onSearch(String value) {
    ref.read(queryProvider.notifier).value = value;
  }

  Future<void> _handleCustomOptions() async {
    final profile = ref.read(currentProfileProvider);
    if (profile?.isManaged ?? false) {
      await showManagedOptions(context);
      return;
    }
    final script = ref.read(currentProfileScriptProvider);
    if (script != null && script.compatible) {
      await showScriptCustomOptions(context, script: script);
      return;
    }
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId != null) {
      await showGroupSwitchOptions(context, profileId: profileId);
    }
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(providersProvider.select((state) => state.isNotEmpty), (
      prev,
      next,
    ) {
      if (prev != next) {
        setState(() {
          _hasProviders = next;
        });
      }
    }, fireImmediately: true);
    ref.listenManual(
      proxiesStyleSettingProvider.select(
        (state) => state.type == ProxiesType.tab,
      ),
      (prev, next) {
        if (prev != next) {
          setState(() {
            _isTab = next;
          });
        }
      },
      fireImmediately: true,
    );
  }

  Widget _buildActiveCoreStrip(
    BuildContext context, {
    required CoreKind activeCore,
    required CoreConfigMode configMode,
    required bool isBusy,
  }) {
    final isNative =
        (activeCore == CoreKind.singBox || activeCore == CoreKind.xray) &&
        configMode == CoreConfigMode.native;
    final modeLabel = isNative ? '原生 JSON 模式' : '统一自动同步';
    final detail = isBusy
        ? '正在预检并安全重载 ${activeCore.displayName}…'
        : (activeCore == CoreKind.xray && !isNative
              ? '当前内核：Xray-core（$modeLabel · 切换节点自动重载；不支持 Hysteria2/TUIC）'
              : '当前内核：${activeCore.displayName}（$modeLabel · 切换节点自动预检并同步）');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: CommonCard(
        radius: 16,
        type: CommonCardType.filled,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              if (isBusy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                AppIcon(
                  Icons.memory_outlined,
                  size: 16,
                  color: context.colorScheme.primary,
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  detail,
                  style: context.textTheme.labelMedium?.copyWith(
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final coreState = ref.watch(coreManagerProvider);
    final active = coreState.activeCore;
    final useNativeProxies =
        (active == CoreKind.singBox || active == CoreKind.xray) &&
        coreState.configMode == CoreConfigMode.native;

    if (useNativeProxies) {
      return CommonScaffold(
        title: appLocalizations.proxies,
        searchState: AppBarSearchState(onSearch: _onSearch),
        body: Column(
          children: [
            _buildActiveCoreStrip(
              context,
              activeCore: active,
              configMode: coreState.configMode,
              isBusy: coreState.isBusy,
            ),
            Expanded(
              child: NativeCoreProxiesView(
                activeCore: active,
                nativeConfigPath: coreState.nativeConfigPaths[active],
              ),
            ),
          ],
        ),
      );
    }

    final (proxiesType, autoStickyHeader) = ref.watch(
      proxiesStyleSettingProvider.select(
        (state) => (state.type, state.autoStickyHeader),
      ),
    );
    final hasGroups = ref.watch(
      groupsProvider.select((state) => state.isNotEmpty),
    );
    final isDirect = ref.watch(
      patchClashConfigProvider.select((state) => state.mode == Mode.direct),
    );
    ref.watch(appSettingProvider.select((state) => state.locale));

    final currentProfile = ref.watch(currentProfileProvider);
    final isRunning = ref.watch(runTimeProvider) != null;
    if (!hasGroups && currentProfile != null) {
      final refreshKey = '${active.id}:${currentProfile.id}:$isRunning';
      if (_lastAutoRefreshKey != refreshKey) {
        _lastAutoRefreshKey = refreshKey;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            globalState.appController.updateGroupsDebounce();
          }
        });
      }
    } else if (hasGroups) {
      _lastAutoRefreshKey = null;
    }

    final proxyBody = switch (hasGroups) {
      false when active == CoreKind.singBox || active == CoreKind.xray =>
        UnifiedProxiesView(activeCore: active),
      false when currentProfile != null => NullStatus(
        label: appLocalizations.noProxy,
        icon: Icons.cloud_off_outlined,
        description:
            '当前已选配置尚未读取到 ${active.displayName} 的可用节点或策略组，请点击刷新重试或在内核管理中心检查配置兼容性。',
        action: Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: () {
                _lastAutoRefreshKey = null;
                globalState.appController.updateGroups();
              },
              icon: const AppIcon(Icons.refresh, size: 18),
              label: const Text('刷新节点'),
            ),
            OutlinedButton.icon(
              onPressed: globalState.appController.toProfiles,
              icon: const AppIcon(Icons.folder_open_outlined, size: 18),
              label: Text(appLocalizations.profiles),
            ),
          ],
        ),
      ),
      false => NullStatus(
        label: appLocalizations.noProxy,
        icon: Icons.cloud_off_outlined,
        description: appLocalizations.noProxyDesc,
        action: FilledButton.tonalIcon(
          onPressed: globalState.appController.toProfiles,
          icon: const AppIcon(Icons.add, size: 18),
          label: Text(appLocalizations.addProfile),
        ),
      ),
      true when isDirect => NullStatus(
        label: appLocalizations.directModeNoProxy,
        icon: Icons.cloud_off_outlined,
      ),
      true => switch (proxiesType) {
        ProxiesType.tab => ProxiesTabView(key: _proxiesTabKey),
        ProxiesType.list => ProxiesListView(key: _proxiesListKey),
      },
    };

    return CommonScaffold(
      floatingActionButton: _buildFAB(),
      actions: _buildActions(),
      title: appLocalizations.proxies,
      scrollEdgeFade: proxiesType == ProxiesType.list && !autoStickyHeader,
      onAppBarDoubleTap: proxiesType == ProxiesType.list
          ? _collapseAllGroups
          : null,
      searchState: AppBarSearchState(onSearch: _onSearch),
      body: active == CoreKind.mihomo
          ? proxyBody
          : Column(
              children: [
                _buildActiveCoreStrip(
                  context,
                  activeCore: active,
                  configMode: coreState.configMode,
                  isBusy: coreState.isBusy,
                ),
                Expanded(child: proxyBody),
              ],
            ),
    );
  }
}
