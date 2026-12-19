import 'dart:convert';

import 'package:bett_box/models/local_nodes.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const node = ProxyNode(
    id: 'local',
    role: NodeRole.regular,
    proxy: {
      'name': 'front',
      'server': '127.0.0.1',
      'type': 'socks5',
      'port': 1080,
      'password': 'fixture-password',
    },
  );
  test(
    'local bootstrap never replaces a profile or persists credentials in YAML',
    () {
      expect(needsLocalProfile([], []), isFalse);
      expect(needsLocalProfile([], [node.copyWith(enable: false)]), isFalse);
      expect(
        needsLocalProfile([], [node.copyWith(managedEnable: false)]),
        isFalse,
      );
      expect(needsLocalProfile([], [node]), isTrue);
      final local = localNodesProfile();
      expect(local.isManaged, isTrue);
      expect(local.runsManagedScript, isFalse);
      expect(local.realAutoUpdate, isFalse);
      expect(needsLocalProfile([local], [node]), isFalse);
      expect(
        needsLocalProfile(
          [Profile.normal(url: 'https://example.invalid')],
          [node],
        ),
        isFalse,
      );
      expect(localNodesTemplate, isNot(contains('fixture-password')));
      expect((loadYaml(localNodesTemplate) as YamlMap)['proxies'], isEmpty);
    },
  );
  test(
    'stored bindings survive subscription removal and feed both local groups',
    () {
      final landing = ProxyNode.fromJson(
        jsonDecode(
          jsonEncode(
            node
                .copyWith(
                  id: 'end',
                  role: NodeRole.landing,
                  managed: const NodeBinding(front: 'front', all: true),
                  proxy: {...node.proxy, 'name': 'exit'},
                )
                .toJson(),
          ),
        ) as Map<String, Object?>,
      );
      final local = localNodesProfile();
      final patch = [node, landing].patchOf(local.id, managed: local.isManaged);
      expect(patch.last['dialer'], 'front');
      expect(patch.last['groups'], ['默认代理', '手动选择']);
      expect(patch.first['dialer'], '');
    },
  );
}
