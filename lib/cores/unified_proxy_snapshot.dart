part of 'core_proxy_adapter.dart';

NativeCoreProxySnapshot _parseUnifiedSnapshot(
  CoreKind core,
  String yaml,
  Map<String, String> selections,
) {
  late final String content;
  try {
    content = UnifiedConfigAdapter.withSelections(yaml, selections);
  } on FormatException catch (e) {
    return NativeCoreProxySnapshot(core: core, error: e.message);
  }
  final result = core == CoreKind.singBox
      ? UnifiedConfigAdapter.translateToSingBox(content)
      : UnifiedConfigAdapter.translateToXray(content);
  if (!result.success) {
    return NativeCoreProxySnapshot(core: core, error: result.errors.join('\n'));
  }
  final profile = UnifiedConfigAdapter.parseClashYaml(content).config!;
  final names = result.translatedNodes.toSet();
  final groups = <NativeCoreGroup>[];
  final visible = <String>{};
  for (final entry in profile.groups.entries) {
    final members = entry.value.where(names.contains).toList();
    if (members.isEmpty) continue;
    visible.addAll(members);
    final editable = profile.staticSelectors.contains(entry.key);
    groups.add(
      NativeCoreGroup(
        name: entry.key,
        type: editable ? '手选' : '只读',
        selected: members.contains(entry.value.first) ? entry.value.first : '',
        members: members,
        editable: editable,
      ),
    );
  }
  final remaining = names.difference(visible);
  if (remaining.isNotEmpty) {
    groups.add(
      NativeCoreGroup(
        name: '其他可转换节点',
        type: '只读',
        selected: '',
        members: remaining.toList(),
        editable: false,
      ),
    );
  }
  return NativeCoreProxySnapshot(
    core: core,
    groups: groups,
    outbounds: {
      for (final node in profile.nodes)
        if (names.contains(node.name))
          node.name: NativeCoreOutbound(
            tag: node.name,
            protocol: node.type == 'http' && node.raw['tls'] == true
                ? 'https'
                : node.type,
            server: node.server,
            port: node.port,
          ),
    },
  );
}
