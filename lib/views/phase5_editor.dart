part of 'phase5_center.dart';

class _Editor extends ConsumerStatefulWidget {
  final StaticIspStore store;
  final List<StaticIspEntry> entries;
  final Map<String, dynamic> config;
  final String profile;
  final RoutePlan? plan;
  final StaticIspEntry? seed;
  final bool direct;
  const _Editor({
    required this.store,
    required this.entries,
    required this.config,
    required this.profile,
    required this.plan,
    required this.seed,
    required this.direct,
  });
  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late List<StaticIspEntry> entries = widget.entries;
  late List<String> hops = [
    ...?widget.plan?.hops,
    if (widget.seed != null) widget.seed!.id,
  ];
  late String name = widget.plan?.name ?? widget.seed?.name ?? '';
  late String? group = widget.plan?.group ?? groups.firstOrNull;
  List<String> get groups => [
    for (final m in membersOf(widget.config, 'proxy-groups'))
      if (m['type'] == 'select' && m['proxies'] is List) m['name'].toString(),
  ];
  Map<String, String> get choices => {
    for (final e in entries)
      if ((e.libraryVisible || hops.contains(e.id)) &&
          e.enabled &&
          !e.isExpired)
        e.id: '${e.name} · ${_description(e)}',
    for (final n in membersOf(widget.config, 'proxies'))
      if (n['dialer-proxy'] == null)
        'node:${n['name']}': '${n['name']} · ${n['type']} · 当前订阅',
    for (final g in groups) 'group:$g': '$g · 自由中转策略组',
  };
  String? error;
  bool busy = false;
  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } on FormatException catch (e) {
      error = e.source == null ? e.message : '输入格式有误。';
    } catch (_) {
      error = '操作失败，请检查配置和凭据存储。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pick([int? replace]) async {
    var filter = '';
    final options = choices;
    final key = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) => AlertDialog(
          title: const Text('选择环节'),
          content: SizedBox(
            width: 440,
            height: 430,
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    labelText: '搜索名称、协议、地区、订阅或标签',
                  ),
                  onChanged: (v) => refresh(() => filter = v.toLowerCase()),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final item in options.entries)
                        if (filter
                            .split(' ')
                            .every(item.value.toLowerCase().contains))
                          ListTile(
                            title: Text(item.value),
                            onTap: () => Navigator.pop(c, item.key),
                          ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, '+'),
              child: const Text('粘贴 / 手动添加 / 其他订阅'),
            ),
          ],
        ),
      ),
    );
    if (key == null || !mounted) return;
    if (key == '+') {
      await add(replace);
      return;
    }
    insert([key], replace);
  }

  void insert(List<String> ids, int? index) {
    if (index != null) {
      hops.replaceRange(index, index + 1, ids);
    } else if (widget.seed != null &&
        hops.isNotEmpty &&
        hops.last == widget.seed!.id) {
      hops.insertAll(hops.length - 1, ids);
    } else {
      hops.addAll(ids);
    }
  }

  Future<void> add([int? replace]) async {
    final batch = await _addResources(context, ref);
    if (batch.isEmpty || !mounted) return;
    final visible = await _choose(context, '保存方式', {
      true: '同步到静态 ISP 资源库',
      false: '仅在代理链中使用',
    });
    if (visible == null) return;
    entries = await widget.store.append([
      for (final e in batch) e.copyWith(libraryVisible: visible),
    ]);
    insert(batch.map((e) => e.id).toList(), replace);
  }

  Future<void> edit(StaticIspEntry e) async {
    final updated = await _editEntry(context, e);
    if (updated == null) return;
    final active = RouteBook(widget.store.storageDir)
        .load()
        .where((r) => r.enabled && r.hops.contains(e.id))
        .toList();
    if (active.isEmpty) {
      entries = await widget.store.upsert(updated);
      return;
    }
    if (!mounted) return;
    await _publish(context, ref, entries, active, active, () async {
      entries = await widget.store.upsert(updated);
    }, replacement: updated);
  }

  Future<void> probe(StaticIspEntry e) async {
    final ms = await widget.store.probeTcp(e);
    entries = await widget.store.upsert(e.copyWith(lastLatencyMs: ms));
  }

  void finish(bool apply) {
    final p = RoutePlan(
      id: widget.plan?.id ?? _id(),
      name: name.trim(),
      profile: widget.profile,
      hops: hops,
      group: group ?? '',
    );
    if (p.name.isEmpty ||
        hops.isEmpty ||
        hops.length > 16 ||
        hops.toSet().length != hops.length ||
        hops.skip(1).any((k) => k.startsWith('group:')) ||
        hops.last.startsWith('group:')) {
      setState(() => error = '请填写名称并选择 1–16 个不同环节。策略组仅能作为多跳入口。');
      return;
    }
    if (apply && group == null) {
      setState(() => error = '需要有手动选择组的当前订阅。');
      return;
    }
    Navigator.pop(context, (p, apply));
  }

  Widget hop(int i) {
    final id = hops[i];
    final entry = entries.where((e) => e.id == id).firstOrNull;
    final last = i == hops.length - 1;
    final role = last
        ? '最终出口'
        : i == 0
        ? '前置代理'
        : '中转代理';
    return Column(
      key: ValueKey((id, i)),
      children: [
        Card(
          child: Column(
            children: [
              ListTile(
                leading: ReorderableDragStartListener(
                  index: i,
                  child: const Icon(Icons.drag_handle),
                ),
                title: Text('$role · ${i + 1}'),
                subtitle: Text(choices[id] ?? '资源不可用，请更换'),
              ),
              Wrap(
                children: [
                  if (entry != null)
                    IconButton(
                      tooltip: '编辑资源',
                      onPressed: () => run(() => edit(entry)),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  if (entry != null)
                    IconButton(
                      tooltip: 'TCP 延迟',
                      onPressed: () => run(() => probe(entry)),
                      icon: const Icon(Icons.bolt),
                    ),
                  IconButton(
                    tooltip: '更换节点或协议',
                    onPressed: () => run(() => pick(i)),
                    icon: const Icon(Icons.swap_horiz),
                  ),
                  IconButton(
                    tooltip: '删除环节',
                    onPressed: () => setState(() => hops.removeAt(i)),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (!last) const Icon(Icons.arrow_downward),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.direct ? '直接使用' : '编辑代理链')),
    body: SafeArea(
      child: AbsorbPointer(
        absorbing: busy,
        child: ReorderableListView.builder(
          padding: const EdgeInsets.all(16),
          buildDefaultDragHandles: false,
          header: Column(
            children: [
              TextFormField(
                initialValue: name,
                decoration: const InputDecoration(labelText: '代理链 / 出口名称'),
                onChanged: (v) => name = v,
              ),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: groups.contains(group) ? group : null,
                hint: const Text('加入出口策略组'),
                items: [
                  for (final g in groups)
                    DropdownMenuItem(value: g, child: Text(g)),
                ],
                onChanged: (v) => group = v,
              ),
              if (!widget.direct)
                Wrap(
                  children: [
                    TextButton.icon(
                      onPressed: () => run(pick),
                      icon: const Icon(Icons.add),
                      label: const Text('添加环节'),
                    ),
                    TextButton.icon(
                      onPressed: () => run(add),
                      icon: const Icon(Icons.link),
                      label: const Text('添加代理'),
                    ),
                    if (Platform.isWindows)
                      OutlinedButton.icon(
                        onPressed: () => run(
                          () => _openCrossCore(
                            context,
                            hops,
                            widget.config,
                            entries,
                          ),
                        ),
                        icon: const Icon(Icons.hub_outlined),
                        label: const Text('跨内核组合 · 专家模式'),
                      ),
                  ],
                ),
              if (busy) const LinearProgressIndicator(),
            ],
          ),
          itemCount: hops.length,
          itemBuilder: (_, i) => hop(i),
          onReorderItem: (from, to) => setState(() {
            hops.insert(to, hops.removeAt(from));
          }),
          footer: Column(
            children: [
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Wrap(
                spacing: 10,
                children: [
                  if (widget.plan?.enabled != true)
                    TextButton(
                      onPressed: () => finish(false),
                      child: const Text('仅保存'),
                    ),
                  FilledButton(
                    onPressed: () => finish(true),
                    child: const Text('保存并应用'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
