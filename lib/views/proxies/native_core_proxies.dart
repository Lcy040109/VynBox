import 'dart:async';
import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/providers/core_manager.dart';
import 'package:bett_box/providers/state.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Bettbox-native proxy management view for sing-box / Xray-core Native JSON mode.
///
/// Parses real outbounds and selector/balancer groups from the user's bound
/// native JSON file, supports search, real TCP latency testing, and one-tap
/// node switching with automatic precheck & safe reload.
class NativeCoreProxiesView extends ConsumerStatefulWidget {
  final CoreKind activeCore;
  final String? nativeConfigPath;
  final NativeCoreProxySnapshot? unified;
  final Future<void> Function(String, String)? onUnifiedSelect;

  const NativeCoreProxiesView({
    super.key,
    required this.activeCore,
    this.nativeConfigPath,
    this.unified,
    this.onUnifiedSelect,
  });

  @override
  ConsumerState<NativeCoreProxiesView> createState() =>
      _NativeCoreProxiesViewState();
}

enum _NativeSortMode { defaultOrder, byName, byDelay }

class _NativeCoreProxiesViewState extends ConsumerState<NativeCoreProxiesView> {
  NativeCoreProxySnapshot? _snapshot;
  final Map<String, int> _delays = {};
  bool _testing = false;
  _NativeSortMode _sortMode = _NativeSortMode.defaultOrder;

  @override
  void initState() {
    super.initState();
    _loadSnapshot();
  }

  @override
  void didUpdateWidget(covariant NativeCoreProxiesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.unified != widget.unified ||
        oldWidget.activeCore != widget.activeCore ||
        oldWidget.nativeConfigPath != widget.nativeConfigPath) {
      _loadSnapshot();
    }
  }

  void _loadSnapshot() {
    if (widget.unified != null) {
      _snapshot = widget.unified;
      return;
    }
    final path = widget.nativeConfigPath;
    if (path == null || path.isEmpty || !File(path).existsSync()) {
      _snapshot = NativeCoreProxySnapshot(
        core: widget.activeCore,
        error: '原生配置模式下尚未绑定 ${widget.activeCore.displayName} 的本地 JSON 文件。',
      );
      return;
    }
    try {
      final raw = File(path).readAsStringSync();
      _snapshot = NativeCoreProxyAdapter.parse(widget.activeCore, raw);
    } catch (e) {
      _snapshot = NativeCoreProxySnapshot(
        core: widget.activeCore,
        error: '读取原生配置失败：$e',
      );
    }
  }

  Future<void> _testGroupDelays(NativeCoreGroup group) async {
    if (_testing || _snapshot == null) return;
    setState(() => _testing = true);
    try {
      final targets = group.members
          .map((t) => _snapshot!.outbounds[t])
          .whereType<NativeCoreOutbound>()
          .where((o) => o.canProbeTcp)
          .toList();
      for (final ob in targets) {
        if (!mounted) return;
        final ms = await NativeCoreProxyAdapter.probeTcpLatency(
          ob.server,
          ob.port,
        );
        if (!mounted) return;
        setState(() => _delays[ob.tag] = ms);
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _selectNode(NativeCoreGroup group, String member) async {
    if (!group.editable) {
      globalState.showNotifier('${group.name} 为只读列表，请在兼容的手选策略组中切换。');
      return;
    }
    if (widget.unified != null) {
      await widget.onUnifiedSelect?.call(group.name, member);
      return;
    }
    final ok = await ref
        .read(coreManagerProvider.notifier)
        .selectNativeOutbound(groupName: group.name, proxyName: member);
    if (ok && mounted) {
      setState(_loadSnapshot);
    }
  }

  Widget _buildDelayLabel(BuildContext context, NativeCoreOutbound? ob) {
    if (ob == null || !ob.canProbeTcp) return const SizedBox.shrink();
    final ms = _delays[ob.tag];
    if (ms == null) return const SizedBox.shrink();
    final isTimeout = ms < 0;
    return Text(
      isTimeout ? 'TCP 超时' : 'TCP ${ms}ms',
      style: context.textTheme.labelSmall?.copyWith(
        color: isTimeout
            ? context.colorScheme.error
            : context.colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  void _cycleSortMode() {
    setState(() {
      _sortMode = switch (_sortMode) {
        _NativeSortMode.defaultOrder => _NativeSortMode.byName,
        _NativeSortMode.byName => _NativeSortMode.byDelay,
        _NativeSortMode.byDelay => _NativeSortMode.defaultOrder,
      };
    });
  }

  List<String> _sortedFilteredMembers(List<String> members, String query) {
    final list = members
        .where((m) => query.isEmpty || m.toLowerCase().contains(query))
        .toList();
    switch (_sortMode) {
      case _NativeSortMode.defaultOrder:
        return list;
      case _NativeSortMode.byName:
        list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        return list;
      case _NativeSortMode.byDelay:
        int rank(String tag) {
          final ms = _delays[tag];
          if (ms == null) return 999998;
          if (ms < 0) return 999999;
          return ms;
        }
        list.sort((a, b) => rank(a).compareTo(rank(b)));
        return list;
    }
  }

  String get _sortTooltip => switch (_sortMode) {
    _NativeSortMode.defaultOrder => '排序：默认顺序',
    _NativeSortMode.byName => '排序：按名称',
    _NativeSortMode.byDelay => '排序：按延迟',
  };

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(queryProvider).trim().toLowerCase();
    final isBusy = ref.watch(coreManagerProvider.select((s) => s.isBusy));

    final snap = _snapshot;
    if (snap == null || snap.error != null || !snap.hasProxies) {
      return NullStatus(
        label: widget.activeCore.displayName,
        icon: Icons.description_outlined,
        description: snap?.error ?? '未在原生 JSON 中检测到可用出站节点。',
      );
    }

    return ScrollEdgeRise(
      builder: (context, rise) => ListView(
        padding: EdgeInsets.only(
          bottom: 24.0 + MediaQuery.paddingOf(context).bottom,
          top: 8 + rise,
        ),
        children: [
          for (final group in snap.groups)
            SectionContainer(
              title: '${group.name} · ${group.type.toUpperCase()}',
              actions: [
                IconButton(
                  tooltip: _sortTooltip,
                  onPressed: _cycleSortMode,
                  icon: AppIcon(
                    _sortMode == _NativeSortMode.byDelay
                        ? Icons.speed_rounded
                        : Icons.sort_rounded,
                    size: 18,
                  ),
                ),
                IconButton(
                  tooltip: appLocalizations.startTest,
                  onPressed: _testing ? null : () => unawaited(_testGroupDelays(group)),
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const AppIcon(Icons.bolt_outlined, size: 18),
                ),
              ],
              items: [
                for (final member in _sortedFilteredMembers(group.members, query))
                  Builder(
                    builder: (context) {
                      final ob = snap.outbounds[member];
                      final selected = group.selected == member;
                      final proto = ob?.protocol.toUpperCase() ?? 'GROUP';
                      final ep = (ob != null && ob.server.isNotEmpty)
                          ? '$proto · ${ob.server}:${ob.port}'
                          : proto;
                      return ListItem(
                        leading: AppIcon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.dns_outlined,
                          color: selected
                              ? context.colorScheme.primary
                              : context.colorScheme.onSurfaceVariant,
                        ),
                        title: Text(member),
                        subtitle: Text(ep),
                        trailing: _buildDelayLabel(context, ob),
                        onTap: isBusy
                            ? null
                            : () => unawaited(_selectNode(group, member)),
                      );
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
