import 'dart:convert';
import 'dart:io';

import 'package:bett_box/features/phase5/route_plan.dart';
import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Local nodes and preferences. Existing draft plans stay inert.
class AppleLibrary {
  final List<StaticIspEntry> entries;
  final List<RoutePlan> plans;
  final String? selected;
  final String themeId;
  const AppleLibrary({
    this.entries = const [],
    this.plans = const [],
    this.selected,
    this.themeId = 'vynbox-classic',
  });

  factory AppleLibrary.decode(Uint8List bytes) {
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (data['version'] != 1) throw const FormatException('资源库版本不兼容。');
    final library = AppleLibrary(
      selected: data['selected'] as String?,
      themeId: data['themeId'] as String? ?? 'vynbox-classic',
      entries: (data['entries'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(StaticIspEntry.fromJson)
          .toList(),
      plans: (data['plans'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(RoutePlan.fromJson)
          .toList(),
    );
    library.validate();
    return library;
  }

  Uint8List encode() {
    validate();
    return utf8.encode(
      jsonEncode({
        'version': 1,
        'entries': entries,
        'plans': plans,
        'selected': selected,
        'themeId': themeId,
      }),
    );
  }

  void validate() {
    final ids = <String>{};
    for (final e in entries) {
      e.validate();
      if (!ids.add(e.id)) throw const FormatException('资源编号重复。');
    }
    if (selected != null && !ids.contains(selected)) {
      throw const FormatException('选中的节点不存在。');
    }
    final names = <String>{};
    for (final plan in plans) {
      if (plan.id.isEmpty ||
          !ids.add(plan.id) ||
          plan.name.trim().isEmpty ||
          !names.add(plan.name.trim())) {
        throw const FormatException('代理链名称不能为空或重复。');
      }
      if (plan.enabled ||
          plan.hops.isEmpty ||
          plan.hops.length > 16 ||
          plan.hops.toSet().length != plan.hops.length ||
          !plan.hops.every((id) => entries.any((e) => e.id == id))) {
        throw const FormatException('草稿需包含 1–16 个不同的有效环节。');
      }
    }
  }

  AppleLibrary _update({
    List<StaticIspEntry>? items,
    List<RoutePlan>? drafts,
    String? selection,
    bool clearSelection = false,
    String? theme,
  }) => AppleLibrary(
    entries: items ?? entries,
    plans: drafts ?? plans,
    selected: clearSelection ? null : selection ?? selected,
    themeId: theme ?? themeId,
  );

  AppleLibrary select(String id) => _update(selection: id);
  AppleLibrary applyTheme(String id) => _update(theme: id);
  AppleLibrary add(List<StaticIspEntry> items) => _update(
    items: [...entries, ...items],
    selection: entries.isEmpty ? items.firstOrNull?.id : null,
  );
  AppleLibrary savePlan(RoutePlan plan) =>
      _update(drafts: [...plans.where((p) => p.id != plan.id), plan]);

  AppleLibrary replace(StaticIspEntry item) {
    if (!entries.any((e) => e.id == item.id)) {
      throw const FormatException('找不到要更新的节点。');
    }
    final updated = _update(
      items: [
        for (final e in entries)
          if (e.id == item.id) item else e,
      ],
    );
    updated.validate();
    // Revalidate dependent exits as well as the edited hop.
    final byId = {for (final e in updated.entries) e.id: e};
    for (final e in updated.entries) {
      updated._route(e.id, byId);
    }
    return updated;
  }

  AppleLibrary remove(String id) {
    if (plans.any((p) => p.hops.contains(id)) ||
        entries.any((e) => e.boundFrontNode == id)) {
      throw const FormatException('前置代理或旧版草稿仍在使用该节点。');
    }
    return _update(
      items: entries.where((e) => e.id != id).toList(),
      drafts: plans.where((p) => p.id != id).toList(),
      clearSelection: id == selected,
    );
  }

  List<StaticIspEntry> _route(String id, Map<String, StaticIspEntry> byId) {
    final visited = <String>{};
    final result = <StaticIspEntry>[];
    String? hop = id;
    while (hop != null) {
      final entry = byId[hop];
      if (entry == null) throw const FormatException('前置节点不存在，请重新选择。');
      if (!visited.add(hop)) throw const FormatException('前置代理不能形成循环。');
      if (visited.length > 8) throw const FormatException('每条路径最多使用 8 个节点。');
      result.add(entry);
      hop = entry.boundFrontNode;
    }
    return result.reversed.toList();
  }

  /// Send only the selected path. User labels may duplicate or be reserved.
  String connectionConfig() {
    validate();
    if (selected == null) throw const FormatException('请先选择节点。');
    final proxies = <Map<String, Object?>>[];
    String? previous;
    for (final e in _route(selected!, {for (final e in entries) e.id: e})) {
      if (!supported.contains(e.protocol)) {
        throw const FormatException('此路径包含当前 Apple 内核未支持的协议，无法连接。');
      }
      final name = 'node-${proxies.length + 1}';
      proxies.add({
        ...e.toClashProxyMap(dialerProxyOverride: previous ?? ''),
        'name': name,
      });
      previous = name;
    }
    return jsonEncode({'proxies': proxies, 'selected': previous});
  }

  static const supported = {
    'socks5',
    'http',
    'https',
    'ss',
    'ssr',
    'vmess',
    'vless',
    'trojan',
    'hysteria',
    'hysteria2',
    'tuic',
  };
}

/// Persist the library as one authenticated ciphertext. No plaintext fallback.
class AppleVault {
  static const _channel = MethodChannel('vynbox/resource-vault');
  final Directory? directory;
  const AppleVault({this.directory});

  Future<File> _file() async {
    final dir = directory ?? await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'apple-library.vault'));
  }

  Future<AppleLibrary> load() async {
    final file = await _file();
    if (!await file.exists()) return const AppleLibrary();
    final bytes = await _channel.invokeMethod<Uint8List>(
      'open',
      await file.readAsBytes(),
    );
    if (bytes == null) throw StateError('解密失败。');
    return AppleLibrary.decode(bytes);
  }

  Future<void> save(AppleLibrary library) async {
    final bytes = await _channel.invokeMethod<Uint8List>(
      'seal',
      library.encode(),
    );
    if (bytes == null || bytes.isEmpty) throw StateError('加密失败。');
    final file = await _file();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
  }
}
