import 'dart:convert';
import 'dart:io';

import 'package:bett_box/features/phase5/route_plan.dart';
import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Only draft routes are stored on Apple mobile until a verified core exists.
class AppleLibrary {
  final List<StaticIspEntry> entries;
  final List<RoutePlan> plans;
  const AppleLibrary({this.entries = const [], this.plans = const []});

  factory AppleLibrary.decode(Uint8List bytes) {
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (data['version'] != 1) throw const FormatException('资源库版本不兼容。');
    final library = AppleLibrary(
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
      jsonEncode({'version': 1, 'entries': entries, 'plans': plans}),
    );
  }

  void validate() {
    final ids = <String>{};
    for (final e in entries) {
      e.validate();
      if (!ids.add(e.id)) throw const FormatException('资源编号重复。');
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

  AppleLibrary add(List<StaticIspEntry> items) =>
      AppleLibrary(entries: [...entries, ...items], plans: plans);
  AppleLibrary savePlan(RoutePlan plan) => AppleLibrary(
    entries: entries,
    plans: [...plans.where((p) => p.id != plan.id), plan],
  );

  AppleLibrary remove(String id) {
    if (plans.any((p) => p.hops.contains(id))) {
      throw const FormatException('请先移除代理链中的引用。');
    }
    return AppleLibrary(
      entries: entries.where((e) => e.id != id).toList(),
      plans: plans.where((p) => p.id != id).toList(),
    );
  }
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
