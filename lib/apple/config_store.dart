import 'dart:convert';
import 'dart:io';

import 'package:bett_box/common/managed_script.dart';
import 'package:bett_box/common/vynbox_theme_preset.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/views/vynbox_theme_presets_section.dart';
import 'package:flutter/services.dart';

import 'library.dart';

/// Resolve legacy references by ID before converting to name-based bindings.
Config migrateAppleLibrary(AppleLibrary source) {
  source.validate();
  final names = <String, String>{};
  final used = {
    managedDefaultGroup,
    managedManualGroup,
    'DIRECT',
    'REJECT',
    'REJECT-DROP',
    'GLOBAL',
    'PASS',
    'COMPATIBLE',
  };
  for (final e in source.entries) {
    if (e.id.trim().isEmpty || e.name.trim().isEmpty) {
      throw const FormatException('Invalid Apple node identity');
    }
    final base = e.name.trim();
    var name = base;
    var n = 1;
    while (!used.add(name)) {
      name = '$base (${++n})';
    }
    names[e.id] = name;
  }
  final entries = {for (final e in source.entries) e.id: e};
  final nodes = <ProxyNode>[];
  for (final e in source.entries) {
    final visited = <String>{};
    String? id = e.id;
    var enabled = true;
    while (id != null) {
      final hop = entries[id];
      if (hop == null ||
          !visited.add(id) ||
          visited.length > 8 ||
          !AppleLibrary.supported.contains(hop.protocol)) {
        throw const FormatException('Invalid Apple route');
      }
      enabled = enabled && hop.enabled && !hop.isExpired;
      id = hop.boundFrontNode;
    }
    final proxy = e
        .copyWith(enabled: true, clearExpiresAt: true)
        .toClashProxyMap(dialerProxyOverride: '');
    final front = names[e.boundFrontNode];
    nodes.add(
      ProxyNode(
        id: e.id,
        enable: enabled,
        proxy: {...proxy, 'name': names[e.id]!},
        role: front == null ? NodeRole.regular : NodeRole.landing,
        managed: NodeBinding(front: front, all: true),
      ),
    );
  }
  return Config(
    themeProps: applyVynBoxThemeConfig(
      defaultThemeProps,
      VynBoxThemePresets.byId(source.themeId),
    ),
    nodes: nodes,
  );
}

/// Store only authenticated ciphertext on disk, including temporary files.
/// A failed read leaves persistence locked until a successful load.
class AppleConfigStore {
  static const _channel = MethodChannel('vynbox/resource-vault');
  bool _ready = false;
  String? _last;

  Future<Config> load(String path, AppleVault legacy) async {
    _ready = false;
    final file = File(path);
    final backup = File('$path.bak');
    if (!await file.exists() && !await backup.exists()) {
      final config = migrateAppleLibrary(await legacy.load());
      await _persist(path, jsonEncode(config));
      _ready = true;
      return config;
    }
    final current = await file.exists() ? file : backup;
    final bytes = await _channel.invokeMethod<Uint8List>(
      'open',
      await current.readAsBytes(),
    );
    if (bytes == null) throw StateError('Apple configuration unavailable');
    final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (envelope['format'] != 'vynbox-config-1') {
      throw const FormatException('Unknown Apple configuration');
    }
    final config = envelope['config'] as Map<String, dynamic>;
    if (config['nodes'] is! List ||
        config['profiles'] is! List ||
        config['appSetting'] is! Map ||
        config['themeProps'] is! Map) {
      throw const FormatException('Incomplete Apple configuration');
    }
    final result = Config.fromJson(config);
    if (current == backup) await _replace(file, await backup.readAsBytes());
    _last = jsonEncode(config);
    _ready = true;
    return result;
  }

  Future<void> _replace(File file, Uint8List data) async {
    final temp = File('${file.path}.vault.tmp');
    await temp.parent.create(recursive: true);
    await temp.writeAsBytes(data, flush: true);
    await temp.rename(file.path);
  }

  Future<void> _persist(String path, String content) async {
    final plain = utf8.encode('{"format":"vynbox-config-1","config":$content}');
    final encrypted = await _channel.invokeMethod<Uint8List>('seal', plain);
    if (encrypted == null || encrypted.isEmpty) {
      throw StateError('Apple vault unavailable');
    }
    await _replace(File('$path.bak'), encrypted);
    await _replace(File(path), encrypted);
    _last = content;
  }

  Future<bool> save(String path, Config config) async {
    if (!_ready) return false;
    final content = jsonEncode(config);
    if (_last != content) await _persist(path, content);
    return true;
  }
}
