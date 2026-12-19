part of 'workspace.dart';

class _Editor extends StatelessWidget {
  final TextEditingController title;
  final List<String> hops;
  final List<StaticIspEntry> entries;
  final VoidCallback changed, save, add;
  const _Editor({
    required this.title,
    required this.hops,
    required this.entries,
    required this.changed,
    required this.save,
    required this.add,
  });

  Future<void> select(BuildContext context, [int? replace]) async {
    final available = entries
        .where((e) => e.enabled && !e.isExpired && !hops.contains(e.id))
        .toList();
    final id = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('选择代理'),
        children: [
          for (final e in available)
            ListTile(
              title: Text(e.name),
              subtitle: Text(_description(e)),
              onTap: () => Navigator.pop(context, e.id),
            ),
          if (available.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('没有其他可用节点，请先添加代理。'),
            ),
        ],
      ),
    );
    if (id == null || !context.mounted) return;
    if (replace != null) {
      hops[replace] = id;
    } else {
      hops.add(id);
    }
    changed();
  }

  void reorder(int from, int to) {
    hops.insert(to, hops.removeAt(from));
    changed();
  }

  Widget hop(BuildContext context, int index) {
    final id = hops[index];
    final entry = entries.firstWhere((e) => e.id == id);
    final last = index == hops.length - 1;
    final role = last
        ? '最终出口'
        : index == 0
        ? '前置代理'
        : '中转代理';
    return Column(
      key: ValueKey(id),
      children: [
        Card(
          child: Column(
            children: [
              ListTile(
                leading: ReorderableDragStartListener(
                  index: index,
                  child: const Icon(Icons.drag_indicator),
                ),
                title: Text('$role · ${entry.name}'),
                subtitle: Text(_description(entry)),
                onTap: () => select(context, index),
              ),
              Wrap(
                children: [
                  IconButton(
                    onPressed: index == 0
                        ? null
                        : () => reorder(index, index - 1),
                    tooltip: '上移',
                    icon: const Icon(Icons.arrow_upward),
                  ),
                  IconButton(
                    onPressed: last ? null : () => reorder(index, index + 1),
                    tooltip: '下移',
                    icon: const Icon(Icons.arrow_downward),
                  ),
                  IconButton(
                    onPressed: () => select(context, index),
                    tooltip: '更换',
                    icon: const Icon(Icons.swap_horiz),
                  ),
                  IconButton(
                    onPressed: () {
                      hops.removeAt(index);
                      changed();
                    },
                    tooltip: '移除此环节',
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (!last) const Icon(Icons.south),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ReorderableListView.builder(
    buildDefaultDragHandles: false,
    padding: const EdgeInsets.all(16),
    header: Column(
      children: [
        TextField(
          controller: title,
          decoration: const InputDecoration(labelText: '代理链名称'),
          onChanged: (_) => changed(),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: hops.length < 16 ? () => select(context) : null,
              child: const Text('添加环节'),
            ),
            TextButton(onPressed: add, child: const Text('添加代理')),
            FilledButton(
              onPressed: hops.isEmpty ? null : save,
              child: const Text('保存草稿'),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    ),
    itemCount: hops.length,
    itemBuilder: hop,
    onReorderItem: reorder,
  );
}
