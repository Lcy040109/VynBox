import 'package:bett_box/features/phase5/profile_guard.dart';
import 'package:bett_box/features/cross_core/session.dart';
import 'package:file_picker/file_picker.dart' show FilePicker;

import 'dart:convert';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/features/phase5/proxy_import.dart';
import 'package:bett_box/features/phase5/route_plan.dart';
import 'package:bett_box/features/phase5/route_transaction.dart';
import 'package:flutter/services.dart';

import 'dart:async';
import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/phase5/phase5.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

part 'phase5_apply.dart';
part 'phase5_library.dart';
part 'phase5_import.dart';
part 'phase5_editor.dart';
part 'phase5_cross_core.dart';
part 'phase5_diagnostics.dart';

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

Future<void> _atomicWriteAndApplyProfile(
  String path,
  String updatedYaml,
) async {
  await guardProfileRefresh(path);
  final file = File(path);
  final previous = await file.exists() ? await file.readAsString() : null;
  final tmp = File('$path.vynbox.tmp');
  try {
    await tmp.writeAsString(updatedYaml, flush: true);
    await tmp.rename(path);
    await globalState.appController.applyProfile();
  } catch (e) {
    if (previous != null) {
      await file.writeAsString(previous, flush: true);
    }
    rethrow;
  } finally {
    if (await tmp.exists()) {
      try {
        await tmp.delete();
      } catch (_) {}
    }
  }
}

Future<String> _phase5StorageDir() async {
  final home = await appPath.homeDirPath;
  return p.join(home, 'vynbox_phase5');
}

/// 3. Multi-Subscription Aggregation & Primary/Backup Failover Center.
class SubAggregatorView extends ConsumerStatefulWidget {
  final SubAggregatorStore? storeForTest;

  const SubAggregatorView({super.key, this.storeForTest});

  @override
  ConsumerState<SubAggregatorView> createState() => _SubAggregatorViewState();
}

class _SubAggregatorViewState extends ConsumerState<SubAggregatorView> {
  SubAggregatorStore? _store;
  List<AggregatedSubSource> _sources = const [];
  SubAggregateResult? _lastResult;
  bool _loading = true;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    if (widget.storeForTest != null) {
      _store = widget.storeForTest;
      _sources = widget.storeForTest!.loadSync();
      _loading = false;
    } else {
      unawaited(_init());
    }
  }

  Future<void> _init() async {
    final store =
        widget.storeForTest ?? SubAggregatorStore(await _phase5StorageDir());
    late List<AggregatedSubSource> list;
    try {
      list = await store.load();
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
        globalState.showNotifier('无法解密订阅源，请检查系统凭据。未覆盖原文件。');
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _store = store;
      _sources = list;
      _loading = false;
    });
  }

  Future<void> _runAggregation() async {
    final store = _store;
    if (store == null || _running) return;
    setState(() => _running = true);
    try {
      final id = ref.read(currentProfileIdProvider);
      final active = RouteBook(store.storageDir)
          .load()
          .where((r) => r.enabled && r.profile == id)
          .toList();
      final res = await _downloadSources(context, ref, _sources, active);
      if (res == null || !mounted) return;
      await store.save(res.updatedSources);
      if (res.success && res.mergedYaml != null) {
        final home = await appPath.homeDirPath;
        final outFile = File(p.join(home, 'vynbox_aggregated.yaml'));
        await outFile.writeAsString(res.mergedYaml!, flush: true);
        final (currentPath, _) = await _readCurrentProfileFile(ref);
        if (active.isNotEmpty || ref.read(currentProfileIdProvider) != id) {
          globalState.showNotifier('聚合已另存为 vynbox_aggregated.yaml，保留当前订阅和代理链。');
          return;
        }
        if (currentPath != null) {
          await _atomicWriteAndApplyProfile(currentPath, res.mergedYaml!);
        }
        globalState.showNotifier(
          res.usedFallback
              ? '主订阅不可用，已自动故障切换至备订阅（共 ${res.totalNodes} 个节点，保留 ${res.preservedRejectRules} 条 REJECT 规则）'
              : '聚合成功（共 ${res.totalNodes} 个节点，保留 ${res.preservedRejectRules} 条 REJECT 规则）',
        );
      } else {
        globalState.showNotifier('聚合中止：${res.errors.join('；')}');
      }
      if (mounted) {
        setState(() {
          _sources = res.updatedSources;
          _lastResult = res;
        });
      }
    } catch (_) {
      globalState.showNotifier('聚合失败，请检查代理出口和订阅状态。');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _showAddSourceDialog() async {
    final store = _store;
    if (store == null) return;
    final nameCtrl = TextEditingController();
    final uriCtrl = TextEditingController();
    final prefixCtrl = TextEditingController();
    var role = SubSourceRole.primary;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('新增订阅源（支持主/备/补充）'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: '来源名称'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<SubSourceRole>(
                  initialValue: role,
                  decoration: const InputDecoration(labelText: '角色（主备故障切换）'),
                  items: [
                    for (final r in SubSourceRole.values)
                      DropdownMenuItem(value: r, child: Text(r.label)),
                  ],
                  onChanged: (v) =>
                      setLocal(() => role = v ?? SubSourceRole.primary),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: uriCtrl,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: '订阅 URL 或本地文件路径',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: prefixCtrl,
                  decoration: const InputDecoration(
                    labelText: '节点前缀（防止重名冲突，如 Main）',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );
    if (ok == true &&
        nameCtrl.text.trim().isNotEmpty &&
        uriCtrl.text.trim().isNotEmpty) {
      final next = [
        ..._sources,
        AggregatedSubSource(
          id: 'sub-${DateTime.now().microsecondsSinceEpoch}',
          name: nameCtrl.text.trim(),
          role: role,
          uriOrPath: uriCtrl.text.trim(),
          prefix: prefixCtrl.text.trim(),
        ),
      ];
      await store.save(next);
      if (mounted) setState(() => _sources = next);
    }
    nameCtrl.dispose();
    uriCtrl.dispose();
    prefixCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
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
            title: '多订阅聚合与主备源（${_sources.length}）',
            actions: [
              IconButton(
                tooltip: '添加订阅源',
                onPressed: () => unawaited(_showAddSourceDialog()),
                icon: const AppIcon(Icons.add_rounded, size: 20),
              ),
            ],
            items: _sources.isEmpty
                ? [
                    ListItem(
                      leading: const AppIcon(Icons.layers_outlined),
                      title: const Text('尚未配置多订阅源'),
                      subtitle: const Text(
                        '添加主订阅与备订阅后，主订阅拉取失败会自动切换至备订阅并完整保留 REJECT 规则。',
                      ),
                      onTap: () => unawaited(_showAddSourceDialog()),
                    ),
                  ]
                : [
                    for (final s in _sources)
                      ListItem(
                        leading: const AppIcon(Icons.rss_feed_rounded),
                        title: Text('${s.name} · ${s.role.label}'),
                        subtitle: Text(
                          '${s.prefix.isNotEmpty ? '前缀 [${s.prefix}] · ' : ''}'
                          '${s.lastNodeCount > 0 ? '${s.lastNodeCount} 节点' : '待拉取'}'
                          '${s.lastError != null ? ' · 上次失败：${s.lastError}' : ''}',
                        ),
                        trailing: IconButton(
                          tooltip: '移除',
                          onPressed: () async {
                            final next = _sources
                                .where((x) => x.id != s.id)
                                .toList();
                            await _store!.save(next);
                            if (mounted) setState(() => _sources = next);
                          },
                          icon: const AppIcon(
                            Icons.delete_outline_rounded,
                            size: 18,
                          ),
                        ),
                      ),
                  ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: (_running || _sources.isEmpty)
                ? null
                : () => unawaited(_runAggregation()),
            icon: const AppIcon(Icons.merge_type_rounded, size: 18),
            label: Text(_running ? '正在拉取并聚合校验…' : '执行多订阅聚合（支持主备自动故障切换）'),
          ),
          if (_lastResult != null) ...[
            const SizedBox(height: 12),
            SectionContainer(
              title: _lastResult!.success ? '最近一次聚合结果' : '聚合失败（原配置未改动）',
              items: [
                ListItem(
                  leading: AppIcon(
                    _lastResult!.success
                        ? Icons.verified_outlined
                        : Icons.error_outline_rounded,
                  ),
                  title: Text(
                    _lastResult!.success
                        ? '活跃源：${_lastResult!.activeSourceNames.join('、')}'
                        : '聚合已安全中止',
                  ),
                  subtitle: Text(
                    _lastResult!.success
                        ? '总节点：${_lastResult!.totalNodes} · 保留 REJECT 规则：${_lastResult!.preservedRejectRules}'
                              '${_lastResult!.usedFallback ? '\n已触发主备故障切换' : ''}'
                        : _lastResult!.errors.join('\n'),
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
