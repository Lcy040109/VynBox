part of 'phase5_center.dart';

class ChainProxyView extends StatelessWidget {
  final String? initialYamlForTest;
  const ChainProxyView({super.key, this.initialYamlForTest});
  @override
  Widget build(BuildContext context) =>
      _Library(chains: true, yaml: initialYamlForTest);
}

class StaticIspView extends StatelessWidget {
  final StaticIspStore? storeForTest;
  const StaticIspView({super.key, this.storeForTest});
  @override
  Widget build(BuildContext context) =>
      _Library(chains: false, store: storeForTest);
}

class _Library extends ConsumerStatefulWidget {
  final bool chains;
  final String? yaml;
  final StaticIspStore? store;
  const _Library({required this.chains, this.yaml, this.store});
  @override
  ConsumerState<_Library> createState() => _LibraryState();
}

class _LibraryState extends ConsumerState<_Library> {
  late StaticIspStore store;
  RouteBook get book => RouteBook(store.storageDir);
  List<RoutePlan> plans = [];
  List<StaticIspEntry> entries = [];
  bool busy = false, loaded = false;
  String? error;
  @override
  void initState() {
    super.initState();
    if (widget.store != null || widget.yaml != null) {
      store = widget.store ?? const StaticIspStore('');
      entries = widget.store?.loadSync() ?? [];
      loaded = true;
    } else {
      unawaited(run(load));
    }
  }

  Future<void> load() async {
    store = widget.store ?? StaticIspStore(await _phase5StorageDir());
    entries = await store.load();
    plans = book.load();
    loaded = true;
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } on FormatException catch (e) {
      error = e.source == null ? e.message : '数据格式有误，未能继续。';
    } catch (_) {
      error = '操作失败，请检查文件、系统凭据存储和当前内核。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final batch = await _addResources(context, ref);
    if (batch.isEmpty) return;
    await store.append(batch);
    await load();
  }

  List<RoutePlan> linked(StaticIspEntry e) =>
      plans.where((r) => r.hops.contains(e.id)).toList();
  Future<void> resource(StaticIspEntry e, String action) async {
    plans = book.load();
    final links = linked(e);
    if (['front', 'relay', 'landing'].contains(action)) {
      final profile = ref.read(currentProfileIdProvider) ?? '';
      final choices = {
        for (final p in plans)
          if (p.profile == profile || p.profile.isEmpty) p: p.name,
      };
      if (choices.isEmpty) throw const FormatException('请先创建一条代理链。');
      final plan = await _choose(context, '选择要加入的代理链', choices);
      if (plan != null && mounted) {
        await editor(plan: plan, initial: plan.attach(e.id, action));
      }
      return;
    }
    if (action == 'chain' || action == 'direct') {
      await editor(seed: e, direct: action == 'direct');
      return;
    }
    if (action == 'test') {
      final ms = await store.probeTcp(e);
      entries = await store.upsert(e.copyWith(lastLatencyMs: ms));
      return;
    }
    if (action == 'copy') {
      entries = await store.upsert(e.copyWith(id: _id(), name: '${e.name} 副本'));
      return;
    }
    if (action == 'delete') {
      if (links.isNotEmpty) {
        throw FormatException('请先移除关联链：${links.map((r) => r.name).join('、')}');
      }
      if (await _confirm(context, '删除资源？', e.name)) {
        if (book.load().any((r) => r.hops.contains(e.id))) {
          throw const FormatException('该资源有新的代理链引用，取消删除。');
        }
        entries = await store.remove(e.id);
      }
      return;
    }
    final updated = action == 'toggle'
        ? e.copyWith(enabled: !e.enabled)
        : await _editEntry(context, e);
    if (updated == null || !mounted) return;
    final active = links.where((p) => p.enabled).toList();
    if (active.isEmpty) {
      entries = await store.upsert(updated);
      return;
    }
    if (!updated.enabled) throw const FormatException('请先停用关联链。');
    await _publish(context, ref, entries, active, active, () async {
      entries = await store.upsert(updated);
    }, replacement: updated);
  }

  Future<void> editor({
    RoutePlan? plan,
    RoutePlan? initial,
    StaticIspEntry? seed,
    bool direct = false,
  }) async {
    final profile = ref.read(currentProfileIdProvider) ?? '';
    if (plan != null && plan.profile.isNotEmpty && plan.profile != profile) {
      throw const FormatException('请先切回原订阅。');
    }
    final yaml = widget.yaml ?? (await _readCurrentProfileFile(ref)).$2;
    if (!mounted) return;
    final config = yaml == null ? <String, dynamic>{} : readConfig(yaml);
    final result = await Navigator.push<(RoutePlan, bool)>(
      context,
      MaterialPageRoute(
        builder: (_) => _Editor(
          store: store,
          entries: entries,
          profile: profile,
          config: config,
          plan: initial ?? plan,
          seed: seed,
          direct: direct,
        ),
      ),
    );
    await load();
    if (result == null || !mounted) return;
    final (next, apply) = result;
    if (plan != null &&
        jsonEncode(plans.where((p) => p.id == plan.id).singleOrNull) !=
            jsonEncode(plan)) {
      throw const FormatException('链已被其他页面修改，请重新打开。');
    }
    final list = [...plans.where((p) => p.id != next.id), next.toggle(apply)];
    if (!apply && plan?.enabled != true) {
      book.save(list);
      plans = list;
      return;
    }
    await _publish(
      context,
      ref,
      entries,
      [if (plan != null && plan.enabled) plan],
      [if (apply) next],
      () async {
        book.save(list);
        plans = list;
      },
    );
  }

  Future<void> route(RoutePlan r, String action) async {
    plans = book.load();
    if (jsonEncode(plans.where((p) => p.id == r.id).singleOrNull) !=
        jsonEncode(r)) {
      throw const FormatException('代理链已更改，已刷新列表。');
    }
    if (action == 'edit') {
      await editor(plan: r);
      return;
    }
    if (action == 'copy') {
      final copy = RoutePlan(
        id: _id(),
        profile: r.profile,
        group: r.group,
        hops: r.hops,
        name: '${r.name} 副本',
      );
      book.save([...plans, copy]);
      plans = book.load();
      return;
    }
    if (action == 'test') {
      if (ref.read(currentProfileIdProvider) != r.profile ||
          ref.read(coreManagerProvider).activeCore != CoreKind.mihomo) {
        throw const FormatException('请切回当前链的订阅和内置 Mihomo。');
      }
      final (_, yaml) = await _readCurrentProfileFile(ref);
      r.detach(yaml!, entries);
      final results = <String>[];
      for (final (i, key) in r.hops.indexed) {
        final node = key.startsWith('group:') ? key.substring(6) : r.alias(i);
        final clock = Stopwatch()..start();
        final ip = await _exit(node);
        results.add('第 ${i + 1} 段累计 ${clock.elapsedMilliseconds} ms · $ip');
      }
      if (mounted) {
        await _choose(context, '逐段出口 IP', {for (final v in results) v: v});
      }
      return;
    }
    final next = [
      ...plans.where((p) => p.id != r.id),
      if (action != 'delete') r.toggle(!r.enabled),
    ];
    if (action == 'delete' && !r.enabled) {
      if (await _confirm(context, '删除代理链？', r.name)) {
        book.save(next);
        plans = next;
      }
      return;
    }
    await _publish(
      context,
      ref,
      entries,
      [if (r.enabled) r],
      [if (!r.enabled) r],
      () async {
        book.save(next);
        plans = next;
      },
    );
  }

  Widget menu(
    Map<String, String> actions,
    Future<void> Function(String) callback,
  ) => PopupMenuButton<String>(
    tooltip: '管理',
    onSelected: (a) => run(() => callback(a)),
    itemBuilder: (_) => [
      for (final a in actions.entries)
        PopupMenuItem(value: a.key, child: Text(a.value)),
    ],
  );
  Widget entryCard(StaticIspEntry e) => Card(
    child: ListTile(
      leading: const AppIcon(Icons.public_rounded),
      title: Text('${e.name} · ${e.category.label}'),
      subtitle: Text(
        [
          _description(e),
          for (final r in linked(e)) '关联 · ${r.name}',
        ].join('\n'),
      ),
      onTap: () => run(() => resource(e, 'edit')),
      trailing: menu({
        'direct': '直接使用',
        'chain': '新建链 · 选择中转入口',
        'front': '加入已有链 · 前置代理',
        'relay': '加入已有链 · 中转代理',
        'landing': '加入已有链 · 落地代理',
        'test': 'TCP 连通性与延迟',
        'edit': '编辑',
        'copy': '复制',
        'toggle': e.enabled ? '停用' : '启用',
        'delete': '删除',
      }, (a) => resource(e, a)),
    ),
  );
  Widget planCard(RoutePlan r) => Card(
    child: ListTile(
      title: Text('${r.name} · ${r.enabled ? '已写入订阅' : '仅保存'}'),
      subtitle: Text(
        [
          for (final k in r.hops)
            entries.where((e) => e.id == k).firstOrNull?.name ??
                (k.contains(':') ? k.substring(k.indexOf(':') + 1) : '缺少资源'),
        ].join(' → '),
      ),
      onTap: () => run(() => editor(plan: r)),
      trailing: menu({
        'edit': '编辑',
        'copy': '复制',
        'toggle': r.enabled ? '停用' : '启用',
        if (r.enabled) 'test': '分段与最终出口检测',
        'delete': '删除',
      }, (a) => route(r, a)),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final chains = widget.chains;
    final core = chains
        ? ref.watch(coreManagerProvider.select((s) => s.activeCore))
        : null;
    final blocker = core == null
        ? null
        : ChainProxyEngine.coreSupportBlocker(core);
    return ScrollEdgeRise(
      builder: (context, rise) => AbsorbPointer(
        absorbing: busy,
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, 12 + rise, 16, 36),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              ListTile(
                title: Text(error!),
                trailing: IconButton(
                  onPressed: () => run(load),
                  icon: const Icon(Icons.refresh),
                ),
              ),
            if (loaded) ...[
              FilledButton.icon(
                onPressed: () => run(chains ? () => editor() : add),
                icon: const Icon(Icons.add),
                label: Text(chains ? '创建代理链' : '添加代理'),
              ),
              if (chains) ...[
                const ListTile(
                  title: Text('实时拓扑链路预览'),
                  subtitle: Text('按顺序添加环节，最后一跳为出口。跨内核组合未开放。'),
                ),
                if (blocker != null)
                  Text(
                    '${core!.displayName} 不直接读取 Clash dialer-proxy，统一模式由内核适配器转换。原生 JSON 不可写入。',
                  ),
                for (final r in plans) planCard(r),
              ] else ...[
                const ListTile(
                  title: Text('静态 ISP 与代理资源'),
                  subtitle: Text('仅保存不会改动订阅。TCP 耗时不代表出口可用。'),
                ),
                for (final e in entries)
                  if (e.libraryVisible) entryCard(e),
                if (entries.any((e) => !e.libraryVisible))
                  ExpansionTile(
                    title: const Text('仅链内资源'),
                    subtitle: const Text('可管理或移除未被引用的资源。'),
                    children: [
                      for (final e in entries)
                        if (!e.libraryVisible) entryCard(e),
                    ],
                  ),
                for (final r in plans.where(
                  (r) => entries.any((e) => r.hops.contains(e.id)),
                ))
                  planCard(r),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
