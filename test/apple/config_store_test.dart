import 'dart:io';

import 'package:bett_box/apple/config_store.dart';
import 'package:bett_box/apple/library.dart';
import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:bett_box/models/node.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

StaticIspEntry node(String id, [String? front]) => StaticIspEntry(
  id: id,
  name: 'DIRECT',
  server: '192.0.2.1',
  port: 1234,
  protocol: 'socks5',
  username: 'example',
  secret: 'dummy-only',
  boundFrontNode: front,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = AppleLibrary(
    entries: [node('c', 'b'), node('b', 'a'), node('a')],
    selected: 'c',
  );
  test('legacy routes retain all hops and never auto-connect', () {
    final config = migrateAppleLibrary(library);
    final nodes = config.nodes;
    expect(nodes.map((n) => n.id), ['c', 'b', 'a']);
    expect(nodes.map((n) => n.name).toSet(), hasLength(3));
    expect(nodes.last.name, isNot('DIRECT'));
    expect(nodes[0].managed.front, nodes[1].name);
    expect(nodes[1].managed.front, nodes[2].name);
    expect(nodes[2].managed.front, isNull);
    expect(nodes.any((n) => n.autoConnect), isFalse);
    expect(config.appSetting.autoRun, isFalse);
    expect(config.appSetting.autoLaunch, isFalse);
  });
  test('broken front and cycles fail closed', () {
    for (final front in ['missing', 'a']) {
      expect(
        () => migrateAppleLibrary(AppleLibrary(entries: [node('a', front)])),
        throwsFormatException,
      );
    }
    final off = node('a').copyWith(enabled: false);
    final config = migrateAppleLibrary(
      AppleLibrary(entries: [node('b', 'a'), off]),
    );
    expect(config.nodes.every((n) => !n.enable), isTrue);
  });

  test('vault-only save, recovery and unreadable state protection', () async {
    const channel = MethodChannel('vynbox/resource-vault');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final dir = await Directory.systemTemp.createTemp('apple-settings-');
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await dir.delete(recursive: true);
    });
    // Opaque handles simulate the native storage boundary, not cryptography.
    final records = <Uint8List>[];
    var locked = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (locked) return null;
      final input = call.arguments as Uint8List;
      if (call.method == 'seal') {
        records.add(input);
        return Uint8List.fromList([records.length]);
      }
      if (call.method == 'open' && input.length == 1) {
        return records[input.single - 1];
      }
      return null;
    });
    final legacy = AppleVault(directory: dir);
    await legacy.save(library);
    final path = '${dir.path}/config.json';
    final file = File(path);
    final backup = File('$path.bak');
    final store = AppleConfigStore();
    final config = await store.load(path, legacy);
    expect(await file.readAsBytes(), [2]);
    expect(await backup.readAsBytes(), [2]);
    expect(
      await store.save(path, config.copyWith(nodeExcludeFilter: 'sample')),
      isTrue,
    );
    expect(await file.readAsBytes(), [3]);
    expect(await backup.readAsBytes(), [3]);
    await file.delete();
    final restored = await store.load(path, legacy);
    expect(restored.nodeExcludeFilter, 'sample');
    expect(restored.nodes.first.managed.front, config.nodes[1].name);
    expect(await file.readAsBytes(), [3]);
    locked = true;
    await expectLater(store.load(path, legacy), throwsStateError);
    expect(await store.save(path, config), isFalse);
    expect(await backup.readAsBytes(), [3]);
    locked = false;
    expect((await legacy.load()).selected, 'c');
    await file.writeAsString('{}');
    await expectLater(store.load(path, legacy), throwsStateError);
    expect(await store.save(path, config), isFalse);
    expect(await file.readAsString(), '{}');
  });
}
