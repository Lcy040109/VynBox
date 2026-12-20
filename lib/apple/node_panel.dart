part of 'workspace.dart';

/// In a narrow split view the same list becomes the single-column navigator.
class _NodePanel extends StatelessWidget {
  final AppleLibrary data;
  final bool editable;
  final void Function([StaticIspEntry?]) onEdit;
  final ValueChanged<StaticIspEntry> onSelect, onRemove;
  const _NodePanel({
    required this.data,
    required this.editable,
    required this.onEdit,
    required this.onSelect,
    required this.onRemove,
  });

  Widget menu(StaticIspEntry entry) => PopupMenuButton<String>(
    enabled: editable,
    tooltip: '节点操作',
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'edit', child: Text('编辑节点')),
      PopupMenuItem(value: 'remove', child: Text('删除')),
    ],
    onSelected: (value) {
      if (value == 'edit') onEdit(entry);
      if (value == 'remove') onRemove(entry);
    },
  );

  Widget list(bool wide) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('添加节点'),
          onPressed: editable ? () => onEdit() : null,
        ),
      ),
      if (data.entries.isEmpty) const Text('粘贴链接，预览后保存'),
      Expanded(
        child: ListView.builder(
          key: const PageStorageKey<String>('apple-nodes'),
          itemCount: data.entries.length,
          itemBuilder: (_, i) {
            final entry = data.entries[i];
            final selected = entry.id == data.selected;
            final role = entry.boundFrontNode == null ? '常规节点' : '落地节点';
            return Card(
              child: ListTile(
                selected: selected,
                selectedTileColor: Colors.transparent,
                leading: Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                ),
                title: Text(
                  entry.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '$role · ${entry.protocol.toUpperCase()}\n${entry.server}:${entry.port}',
                ),
                trailing: wide ? null : menu(entry),
                onTap: editable ? () => onSelect(entry) : null,
              ),
            );
          },
        ),
      ),
    ],
  );

  Widget details(BuildContext context) {
    final entry = data.entries.where((e) => e.id == data.selected).firstOrNull;
    if (entry == null) return const Center(child: Text('在左侧选择本地节点'));
    final front = data.entries
        .where((e) => e.id == entry.boundFrontNode)
        .firstOrNull;
    final title = entry.boundFrontNode == null ? '常规节点' : '落地节点';
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('本地节点 · $title', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                title: Text('已选择 · ${entry.name}'),
                subtitle: Text(_description(entry)),
              ),
              if (entry.boundFrontNode != null)
                ListTile(
                  title: const Text('前置代理'),
                  subtitle: Text(front?.name ?? '前置已失效，请重新选择'),
                ),
              if (!AppleLibrary.supported.contains(entry.protocol))
                const ListTile(title: Text('当前 Apple 内核未支持此协议。')),
              const Divider(),
              Wrap(
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: editable ? () => onEdit(entry) : null,
                    label: const Text('编辑节点'),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: editable ? () => onRemove(entry) : null,
                    label: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < 760) return list(false);
      return Row(
        children: [
          SizedBox(
            width: (box.maxWidth * .4).clamp(330, 460),
            child: list(true),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: details(context)),
        ],
      );
    },
  );
}
