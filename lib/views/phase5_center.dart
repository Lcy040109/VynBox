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

Future<(String? path, String? yaml)> _readCurrentProfileFile(WidgetRef ref) async {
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

/// 1. Visual Multi-Hop Chain Proxy Editor (`dialer-proxy` + DFS cycle guard).
class ChainProxyView extends ConsumerStatefulWidget {
  final String? initialYamlForTest;

  const ChainProxyView({super.key, this.initialYamlForTest});

  @override
  ConsumerState<ChainProxyView> createState() => _ChainProxyViewState();
}

class _ChainProxyViewState extends ConsumerState<ChainProxyView> {
  String? _profilePath;
  String? _rawYaml;
  List<ChainNodeSummary> _nodes = const [];
  String? _frontNode;
  String? _relayNode;
  String? _landingNode;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialYamlForTest != null) {
      _rawYaml = widget.initialYamlForTest;
      _nodes = ChainProxyEngine.parseProxies(widget.initialYamlForTest!);
      _loading = false;
    } else {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (widget.initialYamlForTest != null) {
      final nodes = ChainProxyEngine.parseProxies(widget.initialYamlForTest!);
      if (!mounted) return;
      setState(() {
        _rawYaml = widget.initialYamlForTest;
        _nodes = nodes;
        _loading = false;
      });
      return;
    }
    final (path, yaml) = await _readCurrentProfileFile(ref);
    final nodes = yaml == null ? const <ChainNodeSummary>[] : ChainProxyEngine.parseProxies(yaml);
    if (!mounted) return;
    setState(() {
      _profilePath = path;
      _rawYaml = yaml;
      _nodes = nodes;
      _loading = false;
    });
  }

  Future<void> _applyChain(CoreKind activeCore) async {
    if (_saving || _rawYaml == null || _profilePath == null) return;
    setState(() => _saving = true);
    try {
      final spec = ChainRouteSpec(
        frontNode: _frontNode,
        relayNode: _relayNode,
        landingNode: _landingNode ?? '',
      );
      final updated = ChainProxyEngine.applyChainToYaml(
        yamlContent: _rawYaml!,
        spec: spec,
        targetCore: activeCore,
      );
      await _atomicWriteAndApplyProfile(_profilePath!, updated);
      globalState.showNotifier('链式代理已校验并应用（无环路）：${spec.orderedHops.join(' → ')}');
      await _load();
    } catch (e) {
      globalState.showNotifier('链式代理应用失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearNodeChain(String nodeName) async {
    if (_saving || _rawYaml == null || _profilePath == null) return;
    setState(() => _saving = true);
    try {
      final updated = ChainProxyEngine.clearChainOnNode(
        yamlContent: _rawYaml!,
        nodeName: nodeName,
      );
      await _atomicWriteAndApplyProfile(_profilePath!, updated);
      globalState.showNotifier('已清除节点「$nodeName」的 dialer-proxy 绑定。');
      await _load();
    } catch (e) {
      globalState.showNotifier('清除失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildHopCard(BuildContext context, String role, String value, IconData icon) {
    final cs = context.colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 18, color: cs.primary),
            const SizedBox(height: 4),
            Text(role, style: context.textTheme.labelSmall),
            const SizedBox(height: 2),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeCore = ref.watch(coreManagerProvider.select((s) => s.activeCore));
    final coreBlocker = ChainProxyEngine.coreSupportBlocker(activeCore);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_rawYaml == null || _nodes.isEmpty) {
      return const NullStatus(
        label: '可视化链式代理',
        icon: Icons.hub_outlined,
        description: '当前未选中包含内联节点（proxies）的配置文件，请先导入并选中订阅后再配置代理链。',
      );
    }

    final names = _nodes.map((n) => n.name).toList();
    final spec = ChainRouteSpec(
      frontNode: _frontNode,
      relayNode: _relayNode,
      landingNode: _landingNode ?? '',
    );
    final previewValidation = (_landingNode != null && (_frontNode != null || _relayNode != null))
        ? ChainProxyEngine.validateChain(
            spec: spec,
            availableNodes: _nodes,
            targetCore: activeCore,
          )
        : null;
    final activeChains = _nodes.where((n) => n.dialerProxy != null).toList();

    return ScrollEdgeRise(
      builder: (context, rise) => ListView(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12 + rise,
          bottom: 28 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (coreBlocker != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SectionContainer(
                title: '当前内核边界（${activeCore.displayName}）',
                items: [
                  ListItem(
                    leading: const AppIcon(Icons.info_outline_rounded),
                    title: Text(coreBlocker, style: context.textTheme.bodySmall),
                  ),
                ],
              ),
            ),
          SectionContainer(
            title: '实时拓扑链路预览',
            items: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
                child: Row(
                  children: [
                    _buildHopCard(context, '前置代理', _frontNode ?? '未指定', Icons.login_rounded),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: AppIcon(Icons.arrow_forward_rounded, size: 16),
                    ),
                    _buildHopCard(context, '中转代理', _relayNode ?? '不中转', Icons.alt_route_rounded),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: AppIcon(Icons.arrow_forward_rounded, size: 16),
                    ),
                    _buildHopCard(context, '静态落地', _landingNode ?? '未选择', Icons.public_rounded),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SectionContainer(
            title: '配置多跳节点（dialer-proxy）',
            items: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(
                  children: [
                    DropdownButtonFormField<String?>(
                      initialValue: names.contains(_frontNode) ? _frontNode : null,
                      decoration: const InputDecoration(
                        labelText: '1. 前置代理（Front / 入口跳）',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('无（直接进入下一跳）')),
                        for (final n in names) DropdownMenuItem<String?>(value: n, child: Text(n, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() => _frontNode = v),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: names.contains(_relayNode) ? _relayNode : null,
                      decoration: const InputDecoration(
                        labelText: '2. 中转代理（Relay / 可选）',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('不中转（两跳直达落地）')),
                        for (final n in names) DropdownMenuItem<String?>(value: n, child: Text(n, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() => _relayNode = v),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: names.contains(_landingNode) ? _landingNode : null,
                      decoration: const InputDecoration(
                        labelText: '3. 落地代理（Landing / 静态 ISP 出口）',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('请选择落地节点')),
                        for (final n in names) DropdownMenuItem<String?>(value: n, child: Text(n, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() => _landingNode = v),
                    ),
                    if (previewValidation != null) ...[
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          previewValidation.valid
                              ? '环路检测通过：${previewValidation.hopOrder.join(' → ')}'
                              : '校验拦截：${previewValidation.errors.join('；')}',
                          style: context.textTheme.bodySmall?.copyWith(
                            color: previewValidation.valid
                                ? context.colorScheme.primary
                                : context.colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: (_saving ||
                                coreBlocker != null ||
                                previewValidation == null ||
                                !previewValidation.valid ||
                                _profilePath == null)
                            ? null
                            : () => unawaited(_applyChain(activeCore)),
                        icon: const AppIcon(Icons.check_circle_outline_rounded, size: 18),
                        label: Text(_saving ? '正在校验并应用…' : '校验无环路并应用到当前配置'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SectionContainer(
            title: '当前已生效的链式绑定（${activeChains.length}）',
            items: activeChains.isEmpty
                ? [
                    const ListItem(
                      title: Text('暂无节点配置 dialer-proxy'),
                      subtitle: Text('在上方选择前置/中转与落地节点后可一键建立多跳链路。'),
                    ),
                  ]
                : [
                    for (final n in activeChains)
                      ListItem(
                        leading: const AppIcon(Icons.link_rounded),
                        title: Text(n.name),
                        subtitle: Text('dialer-proxy → ${n.dialerProxy}（${n.type.toUpperCase()}）'),
                        trailing: IconButton(
                          tooltip: '解除链路',
                          onPressed: _saving ? null : () => unawaited(_clearNodeChain(n.name)),
                          icon: const AppIcon(Icons.link_off_rounded, size: 18),
                        ),
                      ),
                  ],
          ),
        ],
      ),
    );
  }
}

/// 2. Static ISP & Dedicated IP Resource Center.
class StaticIspView extends ConsumerStatefulWidget {
  final StaticIspStore? storeForTest;

  const StaticIspView({super.key, this.storeForTest});

  @override
  ConsumerState<StaticIspView> createState() => _StaticIspViewState();
}

class _StaticIspViewState extends ConsumerState<StaticIspView> {
  StaticIspStore? _store;
  List<StaticIspEntry> _entries = const [];
  final Set<String> _probing = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (widget.storeForTest != null) {
      _store = widget.storeForTest;
      _entries = widget.storeForTest!.loadSync();
      _loading = false;
    } else {
      unawaited(_init());
    }
  }

  Future<void> _init() async {
    final store = widget.storeForTest ?? StaticIspStore(await _phase5StorageDir());
    final list = await store.load();
    if (!mounted) return;
    setState(() {
      _store = store;
      _entries = list;
      _loading = false;
    });
  }

  Future<void> _probe(StaticIspEntry entry) async {
    final store = _store;
    if (store == null || _probing.contains(entry.id)) return;
    setState(() => _probing.add(entry.id));
    try {
      final ms = await store.probeTcp(entry);
      final updated = await store.upsert(entry.copyWith(lastLatencyMs: ms));
      if (!mounted) return;
      setState(() => _entries = updated);
    } finally {
      if (mounted) setState(() => _probing.remove(entry.id));
    }
  }

  Future<void> _injectToProfile(StaticIspEntry entry) async {
    final coreState = ref.read(coreManagerProvider);
    if (!coreState.activeCore.isMihomoFamily &&
        coreState.configMode == CoreConfigMode.native) {
      globalState.showNotifier(
        '当前 ${coreState.activeCore.displayName} 处于原生 JSON 模式，请切换至统一模式或 Mihomo/Smart 后再写入 YAML 落地节点。',
      );
      return;
    }
    final (path, yaml) = await _readCurrentProfileFile(ref);
    if (path == null || yaml == null) {
      globalState.showNotifier('请先导入并选中一份有效订阅配置后再导入落地节点。');
      return;
    }
    try {
      final updatedYaml = StaticIspStore.injectIntoYaml(
        yamlContent: yaml,
        entry: entry,
      );
      await _atomicWriteAndApplyProfile(path, updatedYaml);
      globalState.showNotifier('已将静态 ISP 落地「${entry.name}」写入当前订阅。');
    } catch (e) {
      globalState.showNotifier('导入落地节点失败：$e');
    }
  }

  Future<void> _showAddDialog() async {
    final store = _store;
    if (store == null) return;
    final nameCtrl = TextEditingController();
    final serverCtrl = TextEditingController();
    final portCtrl = TextEditingController(text: '1080');
    final userCtrl = TextEditingController();
    final secretCtrl = TextEditingController();
    final countryCtrl = TextEditingController(text: 'US');
    final asnCtrl = TextEditingController();
    var proto = 'socks5';
    var category = IspNodeCategory.residential;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('新增静态 ISP / 落地资源'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '节点名称（如 US-家宽-01）')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: proto,
                  decoration: const InputDecoration(labelText: '协议'),
                  items: const [
                    DropdownMenuItem(value: 'socks5', child: Text('SOCKS5')),
                    DropdownMenuItem(value: 'http', child: Text('HTTP')),
                    DropdownMenuItem(value: 'trojan', child: Text('Trojan')),
                    DropdownMenuItem(value: 'vless', child: Text('VLESS')),
                    DropdownMenuItem(value: 'vmess', child: Text('VMess')),
                    DropdownMenuItem(value: 'ss', child: Text('Shadowsocks')),
                  ],
                  onChanged: (v) => setLocal(() => proto = v ?? 'socks5'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<IspNodeCategory>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'IP 类型'),
                  items: [
                    for (final c in IspNodeCategory.values)
                      DropdownMenuItem(value: c, child: Text(c.label)),
                  ],
                  onChanged: (v) => setLocal(() => category = v ?? IspNodeCategory.residential),
                ),
                const SizedBox(height: 8),
                TextField(controller: serverCtrl, decoration: const InputDecoration(labelText: '服务器地址（IP 或域名）')),
                const SizedBox(height: 8),
                TextField(controller: portCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '端口')),
                const SizedBox(height: 8),
                TextField(controller: userCtrl, decoration: const InputDecoration(labelText: '用户名 / 加密方式（可选）')),
                const SizedBox(height: 8),
                TextField(controller: secretCtrl, obscureText: true, decoration: const InputDecoration(labelText: '密码 / UUID（本地存储，界面脱敏）')),
                const SizedBox(height: 8),
                TextField(controller: countryCtrl, decoration: const InputDecoration(labelText: '国家/地区')),
                const SizedBox(height: 8),
                TextField(controller: asnCtrl, decoration: const InputDecoration(labelText: 'ASN 编号（如 AS7922，可选）')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
          ],
        ),
      ),
    );
    if (saved == true) {
      try {
        final entry = StaticIspEntry(
          id: 'isp-${DateTime.now().microsecondsSinceEpoch}',
          name: nameCtrl.text.trim(),
          protocol: proto,
          server: serverCtrl.text.trim(),
          port: int.tryParse(portCtrl.text.trim()) ?? 0,
          username: userCtrl.text.trim(),
          secret: secretCtrl.text.trim(),
          country: countryCtrl.text.trim(),
          asn: asnCtrl.text.trim(),
          category: category,
        );
        final updated = await store.upsert(entry);
        if (mounted) setState(() => _entries = updated);
      } catch (e) {
        globalState.showNotifier('保存失败：$e');
      }
    }
    nameCtrl.dispose();
    serverCtrl.dispose();
    portCtrl.dispose();
    userCtrl.dispose();
    secretCtrl.dispose();
    countryCtrl.dispose();
    asnCtrl.dispose();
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
            title: '静态 ISP 与独享 IP 落地台账（${_entries.length}）',
            actions: [
              IconButton(
                tooltip: '新增静态 ISP 资源',
                onPressed: () => unawaited(_showAddDialog()),
                icon: const AppIcon(Icons.add_rounded, size: 20),
              ),
            ],
            items: _entries.isEmpty
                ? [
                    ListItem(
                      leading: const AppIcon(Icons.dns_outlined),
                      title: const Text('暂无静态 ISP 落地节点'),
                      subtitle: const Text('点击右上角 + 添加家宽/商宽/独享静态 IP，支持真实 TCP 测速与一键注入链式落地。'),
                      onTap: () => unawaited(_showAddDialog()),
                    ),
                  ]
                : [
                    for (final e in _entries)
                      ListItem(
                        leading: const AppIcon(Icons.public_rounded),
                        title: Text('${e.name} · ${e.category.label}'),
                        subtitle: Text(
                          '${e.protocol.toUpperCase()} · ${e.server}:${e.port}'
                          '${e.country.isNotEmpty ? ' · ${e.country}' : ''}'
                          '${e.asn.isNotEmpty ? ' (${e.asn})' : ''} · ${e.maskedSecret}'
                          '${e.lastLatencyMs != null ? (e.lastLatencyMs! < 0 ? ' · Timeout' : ' · ${e.lastLatencyMs}ms') : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'TCP 延迟探测',
                              onPressed: _probing.contains(e.id)
                                  ? null
                                  : () => unawaited(_probe(e)),
                              icon: const AppIcon(Icons.bolt_outlined, size: 18),
                            ),
                            IconButton(
                              tooltip: '导入为当前订阅落地节点',
                              onPressed: () => unawaited(_injectToProfile(e)),
                              icon: const AppIcon(Icons.download_done_rounded, size: 18),
                            ),
                            IconButton(
                              tooltip: '删除',
                              onPressed: () async {
                                final next = await _store!.remove(e.id);
                                if (mounted) setState(() => _entries = next);
                              },
                              icon: const AppIcon(Icons.delete_outline_rounded, size: 18),
                            ),
                          ],
                        ),
                      ),
                  ],
          ),
        ],
      ),
    );
  }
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
    final store = widget.storeForTest ?? SubAggregatorStore(await _phase5StorageDir());
    final list = await store.load();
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
      final res = await SubAggregatorEngine.aggregateAndFailover(_sources);
      await store.save(res.updatedSources);
      if (res.success && res.mergedYaml != null) {
        final home = await appPath.homeDirPath;
        final outFile = File(p.join(home, 'vynbox_aggregated.yaml'));
        await outFile.writeAsString(res.mergedYaml!, flush: true);
        final (currentPath, _) = await _readCurrentProfileFile(ref);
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
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '来源名称')),
                const SizedBox(height: 8),
                DropdownButtonFormField<SubSourceRole>(
                  initialValue: role,
                  decoration: const InputDecoration(labelText: '角色（主备故障切换）'),
                  items: [
                    for (final r in SubSourceRole.values)
                      DropdownMenuItem(value: r, child: Text(r.label)),
                  ],
                  onChanged: (v) => setLocal(() => role = v ?? SubSourceRole.primary),
                ),
                const SizedBox(height: 8),
                TextField(controller: uriCtrl, decoration: const InputDecoration(labelText: '订阅 URL 或本地文件路径')),
                const SizedBox(height: 8),
                TextField(controller: prefixCtrl, decoration: const InputDecoration(labelText: '节点前缀（防止重名冲突，如 Main）')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('添加')),
          ],
        ),
      ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty && uriCtrl.text.trim().isNotEmpty) {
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
                      subtitle: const Text('添加主订阅与备订阅后，主订阅拉取失败会自动切换至备订阅并完整保留 REJECT 规则。'),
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
                            final next = _sources.where((x) => x.id != s.id).toList();
                            await _store!.save(next);
                            if (mounted) setState(() => _sources = next);
                          },
                          icon: const AppIcon(Icons.delete_outline_rounded, size: 18),
                        ),
                      ),
                  ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: (_running || _sources.isEmpty) ? null : () => unawaited(_runAggregation()),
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

/// 4. Advanced Real Network Diagnostics Center (zero mock metrics).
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
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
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
                        icon: const AppIcon(Icons.troubleshoot_rounded, size: 18),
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
